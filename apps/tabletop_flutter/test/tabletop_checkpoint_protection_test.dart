import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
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
  group('AesGcmCheckpointProtector', () {
    test('generates one secure key and round-trips plaintext', () async {
      final keyStore = _MemoryKeyStore();
      final protector = AesGcmCheckpointProtector(keyStore: keyStore);
      final plaintext = Uint8List.fromList(utf8.encode('private-table-state'));

      final ciphertext = await protector.seal(plaintext);
      final restored = await protector.open(ciphertext);

      expect(utf8.decode(restored), 'private-table-state');
      expect(keyStore.values, hasLength(1));
      expect(base64Url.decode(keyStore.values.values.single), hasLength(32));
      expect(ciphertext, isNot(plaintext));
    });

    test('uses a fresh nonce and authenticates ciphertext tampering', () async {
      final protector = AesGcmCheckpointProtector(
        keyStore: _MemoryKeyStore(),
      );
      final plaintext = Uint8List.fromList([1, 2, 3, 4]);

      final first = await protector.seal(plaintext);
      final second = await protector.seal(plaintext);
      expect(first, isNot(second));

      final tampered = Uint8List.fromList(first);
      tampered[tampered.length - 1] ^= 0x01;
      await expectLater(protector.open(tampered), throwsA(anything));
    });

    test('does not decrypt with a different secure-storage key', () async {
      final firstKeyStore = _MemoryKeyStore();
      final firstProtector =
          AesGcmCheckpointProtector(keyStore: firstKeyStore);
      final ciphertext = await firstProtector.seal(
        Uint8List.fromList([42, 43, 44]),
      );

      final wrongKeyStore = _MemoryKeyStore()
        ..values['tabletop.host.checkpoint.aes256gcm.v1'] =
            base64Url.encode(List<int>.filled(32, 7));
      final wrongProtector =
          AesGcmCheckpointProtector(keyStore: wrongKeyStore);

      await expectLater(wrongProtector.open(ciphertext), throwsA(anything));
    });

    test('rejects an unknown encrypted file format', () async {
      final protector = AesGcmCheckpointProtector(
        keyStore: _MemoryKeyStore(),
      );
      await expectLater(
        protector.open(Uint8List.fromList([1, 2, 3, 4, 5, 6])),
        throwsFormatException,
      );
    });
  });
}
