import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:tabletop_flutter/tabletop_checkpoint_protection.dart';
import 'package:tabletop_flutter/tabletop_checkpoint_store.dart';

final class _TestProtector implements TabletopCheckpointProtector {
  static const _header = [0x54, 0x54, 0x43, 0x50];

  @override
  Future<Uint8List> seal(Uint8List plaintext) async => Uint8List.fromList([
        ..._header,
        for (final byte in plaintext) byte ^ 0xa5,
      ]);

  @override
  Future<Uint8List> open(Uint8List ciphertext) async {
    if (ciphertext.length < _header.length ||
        !_header.asMap().entries.every(
          (entry) => ciphertext[entry.key] == entry.value,
        )) {
      throw const FormatException('Invalid test ciphertext.');
    }
    return Uint8List.fromList([
      for (final byte in ciphertext.skip(_header.length)) byte ^ 0xa5,
    ]);
  }
}

void main() {
  group('FileTabletopCheckpointStore', () {
    late Directory directory;
    late FileTabletopCheckpointStore store;

    setUp(() async {
      directory = await Directory.systemTemp.createTemp('tabletop-checkpoint-');
      store = FileTabletopCheckpointStore(
        directory: directory,
        protector: _TestProtector(),
      );
    });

    tearDown(() async {
      if (await directory.exists()) await directory.delete(recursive: true);
    });

    test('stores protected bytes and restores the checkpoint', () async {
      const tableId = 'local_table-1';
      final checkpoint = <String, Object?>{
        'schemaVersion': 1,
        'table': {'id': tableId, 'gameId': 'hearts'},
        'state': {'privateHand': ['hearts-ace']},
      };

      await store.save(tableId, checkpoint);
      final file = File('${directory.path}/tabletop-$tableId.checkpoint');
      final bytes = await file.readAsBytes();
      expect(bytes, isNot(orderedEquals(utf8.encode(jsonEncode(checkpoint)))));
      expect(await store.load(tableId), checkpoint);
    });

    test('rejects a checkpoint saved under a different table id', () async {
      await expectLater(
        store.save('table-a', {
          'table': {'id': 'table-b'},
        }),
        throwsArgumentError,
      );
      expect(await store.load('table-a'), isNull);
    });

    test('lists table ids newest first and ignores unrelated files', () async {
      await store.save('table-old', {
        'table': {'id': 'table-old'},
      });
      await Future<void>.delayed(const Duration(milliseconds: 20));
      await store.save('table-new', {
        'table': {'id': 'table-new'},
      });
      await File('${directory.path}/notes.txt').writeAsString('not a save');

      expect(await store.listTableIds(), ['table-new', 'table-old']);
    });

    test('recovers the previous checkpoint after an interrupted rename',
        () async {
      const tableId = 'table-recovery';
      final checkpoint = <String, Object?>{
        'table': {'id': tableId, 'gameId': 'spades'},
        'state': {'counter': 7},
      };
      await store.save(tableId, checkpoint);

      final target = File('${directory.path}/tabletop-$tableId.checkpoint');
      final backup = File('${target.path}.backup');
      final pending = File('${target.path}.pending');
      await target.rename(backup.path);
      await pending.writeAsString('partial new checkpoint');

      expect(await store.listTableIds(), [tableId]);
      expect(await target.exists(), isTrue);
      expect(await backup.exists(), isFalse);
      expect(await pending.exists(), isFalse);
      expect(await store.load(tableId), checkpoint);
    });

    test('returns null for missing saves and deletes existing saves', () async {
      expect(await store.load('missing-table'), isNull);
      await store.save('table-a', {
        'table': {'id': 'table-a'},
      });
      expect(await store.delete('table-a'), isTrue);
      expect(await store.delete('table-a'), isFalse);
      expect(await store.load('table-a'), isNull);
    });

    test('delete removes checkpoint, backup and pending recovery files',
        () async {
      const tableId = 'table-delete';
      await store.save(tableId, {
        'table': {'id': tableId},
      });
      final target = File('${directory.path}/tabletop-$tableId.checkpoint');
      final backup = File('${target.path}.backup');
      final pending = File('${target.path}.pending');
      await target.rename(backup.path);
      await pending.writeAsString('pending');

      expect(await store.delete(tableId), isTrue);
      expect(await store.listTableIds(), isEmpty);
      expect(await backup.exists(), isFalse);
      expect(await pending.exists(), isFalse);
      expect(await store.delete(tableId), isFalse);
    });

    test('rejects path traversal table identifiers', () async {
      await expectLater(store.load('../escape'), throwsArgumentError);
      await expectLater(store.delete('bad/id'), throwsArgumentError);
    });

    test('rejects ciphertext that the protector cannot open', () async {
      await store.save('table-a', {
        'table': {'id': 'table-a'},
      });
      final file = File('${directory.path}/tabletop-table-a.checkpoint');
      await file.writeAsBytes([1, 2, 3], flush: true);
      await expectLater(store.load('table-a'), throwsFormatException);
    });
  });
}
