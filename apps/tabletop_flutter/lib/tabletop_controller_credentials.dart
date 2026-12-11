import 'dart:convert';
import 'dart:typed_data';

import 'package:tt_protocol/tt_protocol.dart';

import 'tabletop_checkpoint_protection.dart';

/// Per-phone credential for resuming one previously paired seat.
final class TabletopControllerCredential {
  TabletopControllerCredential({
    required this.hostUri,
    required this.certificateSha256,
    required this.gameId,
    required this.sessionId,
    required this.seatId,
    required List<int> sessionToken,
  }) : sessionToken = Uint8List.fromList(sessionToken) {
    if (hostUri.scheme != 'wss' ||
        hostUri.host.isEmpty ||
        gameId.isEmpty ||
        sessionId.isEmpty ||
        seatId.isEmpty ||
        !RegExp(r'^[0-9a-f]{64}$').hasMatch(certificateSha256) ||
        this.sessionToken.length != 32) {
      throw ArgumentError('Invalid controller resume credential.');
    }
  }

  final Uri hostUri;
  final String certificateSha256;
  final String gameId;
  final String sessionId;
  final String seatId;
  final Uint8List sessionToken;

  factory TabletopControllerCredential.fromWelcome({
    required Uri hostUri,
    required String certificateSha256,
    required String gameId,
    required Welcome welcome,
  }) =>
      TabletopControllerCredential(
        hostUri: hostUri,
        certificateSha256: certificateSha256.replaceAll(':', '').toLowerCase(),
        gameId: gameId,
        sessionId: welcome.sessionId,
        seatId: welcome.seatId,
        sessionToken: welcome.sessionToken,
      );

  Map<String, Object?> toJson() => {
        'version': 1,
        'hostUri': hostUri.toString(),
        'certificateSha256': certificateSha256,
        'gameId': gameId,
        'sessionId': sessionId,
        'seatId': seatId,
        'sessionToken':
            base64Url.encode(sessionToken).replaceAll('=', ''),
      };

  factory TabletopControllerCredential.fromJson(
    Map<String, Object?> json,
  ) {
    if (json['version'] != 1) {
      throw const FormatException('Unsupported controller credential version.');
    }
    final host = json['hostUri'];
    final fingerprint = json['certificateSha256'];
    final game = json['gameId'];
    final session = json['sessionId'];
    final seat = json['seatId'];
    final token = json['sessionToken'];
    if (host is! String ||
        fingerprint is! String ||
        game is! String ||
        session is! String ||
        seat is! String ||
        token is! String) {
      throw const FormatException('Controller credential fields are invalid.');
    }
    final bytes = base64Url.decode(base64Url.normalize(token));
    try {
      return TabletopControllerCredential(
        hostUri: Uri.parse(host),
        certificateSha256: fingerprint,
        gameId: game,
        sessionId: session,
        seatId: seat,
        sessionToken: bytes,
      );
    } on ArgumentError {
      throw const FormatException('Controller credential values are invalid.');
    }
  }
}

/// Stores the phone's rotating resume token in platform secure storage.
final class TabletopControllerCredentialStore {
  TabletopControllerCredentialStore({
    required TabletopSecureKeyStore keyStore,
    this.storageKey = 'tabletop.controller.resume.v1',
  }) : _keyStore = keyStore {
    if (storageKey.isEmpty) {
      throw ArgumentError.value(storageKey, 'storageKey', 'Cannot be empty.');
    }
  }

  final TabletopSecureKeyStore _keyStore;
  final String storageKey;

  Future<void> save(TabletopControllerCredential credential) =>
      _keyStore.write(storageKey, jsonEncode(credential.toJson()));

  Future<TabletopControllerCredential?> read() async {
    final value = await _keyStore.read(storageKey);
    if (value == null || value.isEmpty) return null;
    final decoded = jsonDecode(value);
    if (decoded is! Map) {
      throw const FormatException('Stored controller credential is invalid.');
    }
    return TabletopControllerCredential.fromJson(
      Map<String, Object?>.from(decoded),
    );
  }

  Future<void> clear() => _keyStore.write(storageKey, '');
}
