import 'package:flutter_test/flutter_test.dart';
import 'package:tabletop_flutter/tabletop_controller_credentials.dart';
import 'package:tabletop_flutter/tabletop_controller_reconnect.dart';
import 'package:tabletop_flutter/tabletop_checkpoint_protection.dart';

final class _MemoryKeyStore implements TabletopSecureKeyStore {
  final Map<String, String> values = {};

  @override
  Future<String?> read(String key) async => values[key];

  @override
  Future<void> write(String key, String value) async {
    if (value.isEmpty) {
      values.remove(key);
    } else {
      values[key] = value;
    }
  }
}

void main() {
  group('TabletopControllerReconnectManager', () {
    late _MemoryKeyStore keyStore;
    late TabletopControllerCredentialStore store;
    late TabletopControllerCredential credential;

    setUp(() async {
      keyStore = _MemoryKeyStore();
      store = TabletopControllerCredentialStore(keyStore: keyStore);
      credential = TabletopControllerCredential(
        hostUri: Uri.parse('wss://table.local:4567/ws'),
        certificateSha256: List<String>.filled(64, 'a').join(),
        gameId: 'hearts',
        sessionId: 'session-1',
        seatId: 'seat-2',
        sessionToken: List<int>.filled(32, 9),
      );
      await store.save(credential);
    });

    test('retries transient network errors with capped exponential backoff',
        () async {
      var calls = 0;
      final waits = <Duration>[];
      final manager = TabletopControllerReconnectManager(
        credentialStore: store,
        maxAttempts: 3,
        initialDelay: const Duration(milliseconds: 300),
        maxDelay: const Duration(milliseconds: 500),
        connector: (_) async {
          calls++;
          throw Exception('temporary network outage');
        },
        delay: (duration) async { waits.add(duration); },
      );

      await expectLater(
        manager.reconnectSavedSeat(expectedGameId: 'hearts'),
        throwsA(isA<Exception>()),
      );
      expect(calls, 3);
      expect(waits, [
        const Duration(milliseconds: 300),
        const Duration(milliseconds: 500),
      ]);
      expect(await store.read(), isNotNull);
    });

    test('does not retry configuration or identity errors', () async {
      var calls = 0;
      var waits = 0;
      final manager = TabletopControllerReconnectManager(
        credentialStore: store,
        maxAttempts: 4,
        connector: (_) async {
          calls++;
          throw StateError('wrong host session');
        },
        delay: (_) async { waits++; },
      );

      await expectLater(
        manager.reconnect(credential),
        throwsA(isA<StateError>()),
      );
      expect(calls, 1);
      expect(waits, 0);
      expect(await store.read(), isNotNull);
    });

    test('rejects a saved credential for another game before networking',
        () async {
      var calls = 0;
      final manager = TabletopControllerReconnectManager(
        credentialStore: store,
        connector: (_) async {
          calls++;
          throw Exception('must not connect');
        },
      );

      await expectLater(
        manager.reconnectSavedSeat(expectedGameId: 'spades'),
        throwsA(isA<StateError>()),
      );
      expect(calls, 0);
    });
  });
}
