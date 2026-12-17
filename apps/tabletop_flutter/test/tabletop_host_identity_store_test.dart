import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:tabletop_flutter/tabletop_checkpoint_protection.dart';
import 'package:tabletop_flutter/tabletop_host_identity_store.dart';
import 'package:tabletop_flutter/tabletop_host_security.dart';

final class _MemorySecureStore implements TabletopSecureKeyStore {
  final values = <String, String>{};

  @override
  Future<String?> read(String key) async => values[key];

  @override
  Future<void> write(String key, String value) async {
    values[key] = value;
  }
}

void main() {
  late String certificatePem;
  late String privateKeyPem;
  late _MemorySecureStore secureStore;

  setUpAll(() async {
    certificatePem = await File(
      '../../packages/tt_protocol/test/fixtures/localhost-cert.pem',
    ).readAsString();
    privateKeyPem = await File(
      '../../packages/tt_protocol/test/fixtures/localhost-key.pem',
    ).readAsString();
  });

  setUp(() {
    secureStore = _MemorySecureStore();
  });

  test('restores the same certificate and private key in a new store', () async {
    final firstStore = TabletopHostIdentityStore(secureStore: secureStore);
    await firstStore.save(
      certificatePem: certificatePem,
      privateKeyPem: privateKeyPem,
    );

    final restored = await TabletopHostIdentityStore(
      secureStore: secureStore,
    ).load();

    expect(restored, isNotNull);
    expect(restored!.certificatePem, certificatePem.trim());
    expect(restored.privateKeyPem, privateKeyPem.trim());
    expect(
      restored.certificateSha256,
      TabletopHostSecurity.certificateFingerprint(certificatePem),
    );
    expect(
      TabletopHostSecurity.securityContextFromPem(
        certificatePem: restored.certificatePem,
        privateKeyPem: restored.privateKeyPem,
      ),
      isA<SecurityContext>(),
    );
  });

  test('rejects a stored identity whose fingerprint was altered', () async {
    final fingerprint =
        TabletopHostSecurity.certificateFingerprint(certificatePem);
    secureStore.values['tabletop.host.tls-identity.v1'] = base64Url.encode(
      utf8.encode(jsonEncode({
        'schema': 'tabletop.host-tls-identity',
        'version': 1,
        'certificatePem': certificatePem,
        'privateKeyPem': privateKeyPem,
        'certificateSha256': '0' * 64 == fingerprint
            ? '1' * 64
            : '0' * 64,
      })),
    );

    await expectLater(
      TabletopHostIdentityStore(secureStore: secureStore).load(),
      throwsFormatException,
    );
  });

  test('loads identity only when its certificate matches the saved table pin', () async {
    final store = TabletopHostIdentityStore(secureStore: secureStore);
    await store.save(
      certificatePem: certificatePem,
      privateKeyPem: privateKeyPem,
    );
    final fingerprint =
        TabletopHostSecurity.certificateFingerprint(certificatePem);

    final restored = await store.loadForFingerprint(
      expectedCertificateSha256: fingerprint,
    );
    expect(restored?.certificateSha256, fingerprint);
  });

  test('rejects a saved identity that belongs to a different table pin', () async {
    final store = TabletopHostIdentityStore(secureStore: secureStore);
    await store.save(
      certificatePem: certificatePem,
      privateKeyPem: privateKeyPem,
    );

    await expectLater(
      store.loadForFingerprint(
        expectedCertificateSha256: '0' * 64,
      ),
      throwsStateError,
    );
  });

  test('delete clears the saved identity', () async {
    final store = TabletopHostIdentityStore(secureStore: secureStore);
    await store.save(
      certificatePem: certificatePem,
      privateKeyPem: privateKeyPem,
    );
    await store.delete();

    expect(await store.load(), isNull);
    expect(secureStore.values['tabletop.host.tls-identity.v1'], isEmpty);
  });

  test('returns null when no identity has been saved', () async {
    expect(
      await TabletopHostIdentityStore(secureStore: secureStore).load(),
      isNull,
    );
  });

  test('does not overwrite a valid identity with empty input', () async {
    final store = TabletopHostIdentityStore(secureStore: secureStore);
    await store.save(
      certificatePem: certificatePem,
      privateKeyPem: privateKeyPem,
    );
    final original = secureStore.values['tabletop.host.tls-identity.v1'];

    await expectLater(
      store.save(certificatePem: '', privateKeyPem: ''),
      throwsArgumentError,
    );
    expect(secureStore.values['tabletop.host.tls-identity.v1'], original);
  });
}
