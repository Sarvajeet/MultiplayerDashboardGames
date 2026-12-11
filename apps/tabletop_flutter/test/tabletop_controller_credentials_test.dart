import 'package:flutter_test/flutter_test.dart';
import 'package:tt_protocol/tt_protocol.dart';
import 'package:tabletop_flutter/tabletop_controller_credentials.dart';

import 'package:tabletop_flutter/tabletop_checkpoint_protection.dart';

final class _MemoryKeyStore implements TabletopSecureKeyStore {
  final values = <String, String>{};

  @override
  Future<String?> read(String key) async => values[key];

  @override
  Future<void> write(String key, String value) async {
    values[key] = value;
  }
}

void main() {
  group('TabletopControllerCredentialStore', () {
    late _MemoryKeyStore keyStore;
    late TabletopControllerCredentialStore store;

    setUp(() {
      keyStore = _MemoryKeyStore();
      store = TabletopControllerCredentialStore(keyStore: keyStore);
    });

    test('stores and restores the pinned host and seat resume token', () async {
      final welcome = Welcome(
        sessionId: 'table-123',
        seatId: 'seat-2',
        sessionToken: List<int>.filled(32, 9),
        stateVersion: 17,
      );
      final credential = TabletopControllerCredential.fromWelcome(
        hostUri: Uri.parse('wss://192.168.1.20:4567/ws'),
        certificateSha256: List<String>.filled(64, 'A').join(),
        gameId: 'hearts',
        welcome: welcome,
      );

      await store.save(credential);
      final restored = await store.read();

      expect(restored, isNotNull);
      expect(restored!.hostUri, credential.hostUri);
      expect(restored.certificateSha256, List<String>.filled(64, 'a').join());
      expect(restored.sessionId, 'table-123');
      expect(restored.seatId, 'seat-2');
      expect(restored.sessionToken, welcome.sessionToken);
    });

    test('replaces the credential after a token rotation', () async {
      final first = TabletopControllerCredential(
        hostUri: Uri.parse('wss://table.local:4567/ws'),
        certificateSha256: List<String>.filled(64, 'b').join(),
        gameId: 'spades',
        sessionId: 'table-123',
        seatId: 'seat-1',
        sessionToken: List<int>.filled(32, 1),
      );
      final rotated = TabletopControllerCredential(
        hostUri: first.hostUri,
        certificateSha256: first.certificateSha256,
        gameId: first.gameId,
        sessionId: first.sessionId,
        seatId: first.seatId,
        sessionToken: List<int>.filled(32, 2),
      );

      await store.save(first);
      await store.save(rotated);

      expect((await store.read())!.sessionToken, rotated.sessionToken);
    });

    test('returns null after the saved seat is forgotten', () async {
      final credential = TabletopControllerCredential(
        hostUri: Uri.parse('wss://table.local:4567/ws'),
        certificateSha256: List<String>.filled(64, 'c').join(),
        gameId: 'call-break',
        sessionId: 'table-123',
        seatId: 'seat-1',
        sessionToken: List<int>.filled(32, 3),
      );

      await store.save(credential);
      await store.clear();

      expect(await store.read(), isNull);
    });

    test('rejects malformed saved credentials', () async {
      keyStore.values['tabletop.controller.resume.v1'] =
          '{"version":1,"hostUri":"ws://insecure.example","certificateSha256":"bad","sessionId":"x","seatId":"y","sessionToken":"AQ"}';

      await expectLater(store.read(), throwsFormatException);
    });
  });
}
