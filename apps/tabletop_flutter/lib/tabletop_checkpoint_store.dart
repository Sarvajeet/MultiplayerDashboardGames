import 'tabletop_checkpoint_protection.dart';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:path_provider/path_provider.dart';

/// Atomically stores encrypted, JSON-serialisable host checkpoints in a file.
///
/// The caller chooses an app-private directory and supplies the encryption
/// provider. This class never writes the plaintext checkpoint to disk.
final class FileTabletopCheckpointStore {
  FileTabletopCheckpointStore({
    required this.directory,
    required this.protector,
  });

  /// Creates a store using AES-256-GCM and the platform secure key store.
  factory FileTabletopCheckpointStore.secure({
    required Directory directory,
  }) =>
      FileTabletopCheckpointStore(
        directory: directory,
        protector: AesGcmCheckpointProtector(
          keyStore: FlutterSecureTabletopKeyStore(),
        ),
      );

  /// Creates a secure store under the app's private support directory.
  static Future<FileTabletopCheckpointStore>
      inApplicationSupportDirectory() async {
    final supportDirectory = await getApplicationSupportDirectory();
    final checkpointDirectory = Directory(
      '${supportDirectory.path}${Platform.pathSeparator}tabletop-checkpoints',
    );
    return FileTabletopCheckpointStore.secure(
      directory: checkpointDirectory,
    );
  }

  final Directory directory;
  final TabletopCheckpointProtector protector;

  Future<void> save(
    String tableId,
    Map<String, Object?> checkpoint,
  ) async {
    _validateTableId(tableId);
    _validateCheckpointTableId(tableId, checkpoint);
    final plaintext = Uint8List.fromList(utf8.encode(jsonEncode(checkpoint)));
    final ciphertext = await protector.seal(plaintext);
    if (ciphertext.isEmpty) {
      throw StateError('Checkpoint protector returned empty ciphertext.');
    }

    await directory.create(recursive: true);
    await _recoverInterruptedWrite(tableId);
    final target = _file(tableId);
    final pending = File('${target.path}.pending');
    final backup = File('${target.path}.backup');
    if (await pending.exists()) await pending.delete();
    await pending.writeAsBytes(ciphertext, flush: true);

    var movedOldFile = false;
    try {
      if (await backup.exists()) await backup.delete();
      if (await target.exists()) {
        await target.rename(backup.path);
        movedOldFile = true;
      }
      await pending.rename(target.path);
      if (movedOldFile && await backup.exists()) {
        await backup.delete();
      }
    } catch (_) {
      if (movedOldFile &&
          !await target.exists() &&
          await backup.exists()) {
        await backup.rename(target.path);
      }
      rethrow;
    } finally {
      if (await pending.exists()) await pending.delete();
    }
  }

  /// Returns null when no checkpoint exists for [tableId].
  Future<Map<String, Object?>?> load(String tableId) async {
    _validateTableId(tableId);
    await _recoverInterruptedWrite(tableId);
    final file = _file(tableId);
    if (!await file.exists()) return null;

    final ciphertext = await file.readAsBytes();
    final plaintext = await protector.open(Uint8List.fromList(ciphertext));
    final decoded = jsonDecode(utf8.decode(plaintext));
    if (decoded is! Map) {
      throw const FormatException('Decrypted checkpoint must be a JSON object.');
    }
    final checkpoint = Map<String, Object?>.from(decoded);
    _validateCheckpointTableId(tableId, checkpoint);
    return checkpoint;
  }

  /// Lists saved table ids, newest checkpoint first.
  Future<List<String>> listTableIds() async {
    if (!await directory.exists()) return const [];
    final candidateIds = <String>{};
    await for (final entity in directory.list(followLinks: false)) {
      if (entity is! File) continue;
      final name = entity.uri.pathSegments.isEmpty
          ? ''
          : entity.uri.pathSegments.last;
      const prefix = 'tabletop-';
      const suffix = '.checkpoint';
      const backupSuffix = '.checkpoint.backup';
      String? tableId;
      if (name.startsWith(prefix) && name.endsWith(backupSuffix)) {
        tableId = name.substring(
          prefix.length,
          name.length - backupSuffix.length,
        );
      } else if (name.startsWith(prefix) && name.endsWith(suffix)) {
        tableId = name.substring(prefix.length, name.length - suffix.length);
      }
      if (tableId == null) continue;
      try {
        _validateTableId(tableId);
      } on ArgumentError {
        continue;
      }
      candidateIds.add(tableId);
    }

    final entries = <MapEntry<DateTime, String>>[];
    for (final tableId in candidateIds) {
      await _recoverInterruptedWrite(tableId);
      final file = _file(tableId);
      if (await file.exists()) {
        final stat = await file.stat();
        entries.add(MapEntry(stat.modified, tableId));
      }
    }
    entries.sort((first, second) => second.key.compareTo(first.key));
    return entries.map((entry) => entry.value).toList(growable: false);
  }


  /// Updates the human-readable label without exposing checkpoint contents.
  Future<void> rename(String tableId, String displayName) async {
    final label = displayName.trim();
    if (label.isEmpty || label.length > 60) {
      throw ArgumentError.value(
        displayName,
        'displayName',
        'Name must contain 1 to 60 characters.',
      );
    }
    final checkpoint = await load(tableId);
    if (checkpoint == null) {
      throw StateError('Saved table $tableId no longer exists.');
    }
    final rawMetadata = checkpoint['metadata'];
    final metadata = rawMetadata is Map
        ? Map<String, Object?>.from(rawMetadata)
        : <String, Object?>{};
    metadata['displayName'] = label;
    checkpoint['metadata'] = metadata;
    await save(tableId, checkpoint);
  }

  Future<bool> delete(String tableId) async {
    _validateTableId(tableId);
    final target = _file(tableId);
    final files = [
      target,
      File('${target.path}.backup'),
      File('${target.path}.pending'),
    ];
    var deleted = false;
    for (final file in files) {
      if (await file.exists()) {
        await file.delete();
        deleted = true;
      }
    }
    return deleted;
  }

  /// Repairs the two rename windows used by [save] after a process crash.
  ///
  /// If the old checkpoint was moved aside but the new file was not installed,
  /// restore the old checkpoint. If the new file is already installed, keep it
  /// and discard the stale backup. An uncommitted pending file is discarded.
  Future<void> _recoverInterruptedWrite(String tableId) async {
    final target = _file(tableId);
    final pending = File('${target.path}.pending');
    final backup = File('${target.path}.backup');
    final targetExists = await target.exists();
    final backupExists = await backup.exists();

    if (!targetExists && backupExists) {
      await backup.rename(target.path);
    } else if (targetExists && backupExists) {
      await backup.delete();
    }
    if (await pending.exists()) await pending.delete();
  }

  File _file(String tableId) => File(
        '${directory.path}${Platform.pathSeparator}tabletop-$tableId.checkpoint',
      );

  static void _validateTableId(String tableId) {
    if (tableId.isEmpty ||
        tableId.length > 128 ||
        !RegExp(r'^[A-Za-z0-9_-]+$').hasMatch(tableId)) {
      throw ArgumentError.value(tableId, 'tableId', 'Invalid table identifier.');
    }
  }

  static void _validateCheckpointTableId(
    String expectedTableId,
    Map<String, Object?> checkpoint,
  ) {
    final rawTable = checkpoint['table'];
    if (rawTable is! Map || rawTable['id'] != expectedTableId) {
      throw ArgumentError('Checkpoint table id does not match its file key.');
    }
  }
}
