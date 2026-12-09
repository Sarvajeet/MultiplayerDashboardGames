import 'dart:convert';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

/// Authenticated-encryption contract used by the checkpoint file store.
abstract interface class TabletopCheckpointProtector {
  Future<Uint8List> seal(Uint8List plaintext);
  Future<Uint8List> open(Uint8List ciphertext);
}

/// Minimal key-value boundary so encryption can be tested without a platform
/// channel. Production uses [FlutterSecureTabletopKeyStore].
abstract interface class TabletopSecureKeyStore {
  Future<String?> read(String key);
  Future<void> write(String key, String value);
}

/// Stores encryption keys with Android Keystore / Apple Keychain via the
/// maintained Flutter secure-storage plugin.
final class FlutterSecureTabletopKeyStore implements TabletopSecureKeyStore {
  FlutterSecureTabletopKeyStore({FlutterSecureStorage? storage})
      : _storage = storage ?? const FlutterSecureStorage();

  final FlutterSecureStorage _storage;

  @override
  Future<String?> read(String key) => _storage.read(key: key);

  @override
  Future<void> write(String key, String value) =>
      _storage.write(key: key, value: value);
}

/// AES-256-GCM protector with a randomly generated key held in platform
/// secure storage. Ciphertext includes a format marker, nonce and GCM tag.
final class AesGcmCheckpointProtector implements TabletopCheckpointProtector {
  AesGcmCheckpointProtector({
    required TabletopSecureKeyStore keyStore,
    this.keyName = 'tabletop.host.checkpoint.aes256gcm.v1',
  }) : _keyStore = keyStore {
    if (keyName.isEmpty) {
      throw ArgumentError.value(keyName, 'keyName', 'Cannot be empty.');
    }
  }

  static const _format = <int>[0x54, 0x54, 0x43, 0x50, 0x01]; // TTCP v1
  static const _aad = <int>[
    0x74, 0x61, 0x62, 0x6c, 0x65, 0x74, 0x6f, 0x70,
    0x2d, 0x68, 0x6f, 0x73, 0x74, 0x2d, 0x63, 0x68,
    0x65, 0x63, 0x6b, 0x70, 0x6f, 0x69, 0x6e, 0x74,
    0x2d, 0x76, 0x31,
  ];

  final TabletopSecureKeyStore _keyStore;
  final String keyName;
  final AesGcm _algorithm = AesGcm.with256bits();
  Future<SecretKey>? _secretKeyFuture;

  @override
  Future<Uint8List> seal(Uint8List plaintext) async {
    final box = await _algorithm.encrypt(
      plaintext,
      secretKey: await _secretKey(),
      aad: _aad,
    );
    return Uint8List.fromList([
      ..._format,
      ...box.concatenation(),
    ]);
  }

  @override
  Future<Uint8List> open(Uint8List ciphertext) async {
    if (ciphertext.length <
        _format.length + _algorithm.nonceLength + _algorithm.macAlgorithm.macLength) {
      throw const FormatException('Checkpoint ciphertext is truncated.');
    }
    for (var index = 0; index < _format.length; index++) {
      if (ciphertext[index] != _format[index]) {
        throw const FormatException('Unsupported checkpoint encryption format.');
      }
    }
    final box = SecretBox.fromConcatenation(
      ciphertext.sublist(_format.length),
      nonceLength: _algorithm.nonceLength,
      macLength: _algorithm.macAlgorithm.macLength,
      copy: false,
    );
    final plaintext = await _algorithm.decrypt(
      box,
      secretKey: await _secretKey(),
      aad: _aad,
    );
    return Uint8List.fromList(plaintext);
  }

  Future<SecretKey> _secretKey() => _secretKeyFuture ??= _readOrCreateKey();

  Future<SecretKey> _readOrCreateKey() async {
    final stored = await _keyStore.read(keyName);
    if (stored != null) {
      final bytes = base64Url.decode(base64Url.normalize(stored));
      if (bytes.length != 32) {
        throw const FormatException('Stored AES-256 checkpoint key is invalid.');
      }
      return SecretKey(bytes);
    }

    final generated = await _algorithm.newSecretKey();
    final bytes = await generated.extractBytes();
    if (bytes.length != 32) {
      throw StateError('AES-256 key generator returned an invalid key length.');
    }
    await _keyStore.write(keyName, base64Url.encode(bytes));
    return SecretKey(bytes);
  }
}
