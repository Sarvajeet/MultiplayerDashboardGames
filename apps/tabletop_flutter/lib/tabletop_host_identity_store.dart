import 'dart:convert';

import 'tabletop_checkpoint_protection.dart';
import 'tabletop_host_security.dart';

/// TLS material required to recover a hosted table without changing its pin.
final class TabletopHostIdentity {
  const TabletopHostIdentity({
    required this.certificatePem,
    required this.privateKeyPem,
    required this.certificateSha256,
  });

  final String certificatePem;
  final String privateKeyPem;
  final String certificateSha256;
}

/// Stores the host certificate and private key as one value in platform
/// secure storage. The private key is never written to the checkpoint file.
final class TabletopHostIdentityStore {
  TabletopHostIdentityStore({
    required TabletopSecureKeyStore secureStore,
    this.storageKey = 'tabletop.host.tls-identity.v1',
  }) : _secureStore = secureStore {
    if (storageKey.isEmpty) {
      throw ArgumentError.value(storageKey, 'storageKey', 'Cannot be empty.');
    }
  }

  factory TabletopHostIdentityStore.secure() =>
      TabletopHostIdentityStore(
        secureStore: FlutterSecureTabletopKeyStore(),
      );

  static const _schema = 'tabletop.host-tls-identity';
  static const _version = 1;

  final TabletopSecureKeyStore _secureStore;
  final String storageKey;

  Future<void> save({
    required String certificatePem,
    required String privateKeyPem,
  }) async {
    final certificate = certificatePem.trim();
    final privateKey = privateKeyPem.trim();
    if (certificate.isEmpty || privateKey.isEmpty) {
      throw ArgumentError('A certificate and private key are both required.');
    }
    final fingerprint =
        TabletopHostSecurity.certificateFingerprint(certificate);
    // Validate that both PEM inputs can be consumed by the TLS stack before
    // replacing a previously working identity.
    TabletopHostSecurity.securityContextFromPem(
      certificatePem: certificate,
      privateKeyPem: privateKey,
    );
    final encoded = jsonEncode({
      'schema': _schema,
      'version': _version,
      'certificatePem': certificate,
      'privateKeyPem': privateKey,
      'certificateSha256': fingerprint,
    });
    await _secureStore.write(storageKey, base64Url.encode(utf8.encode(encoded)));
  }

  Future<TabletopHostIdentity?> load() async {
    final stored = await _secureStore.read(storageKey);
    if (stored == null || stored.isEmpty) return null;
    try {
      final decoded = jsonDecode(
        utf8.decode(base64Url.decode(base64Url.normalize(stored))),
      );
      if (decoded is! Map ||
          decoded['schema'] != _schema ||
          decoded['version'] != _version ||
          decoded['certificatePem'] is! String ||
          decoded['privateKeyPem'] is! String ||
          decoded['certificateSha256'] is! String) {
        throw const FormatException('Unsupported TLS host identity format.');
      }
      final certificatePem = decoded['certificatePem'] as String;
      final privateKeyPem = decoded['privateKeyPem'] as String;
      final fingerprint = TabletopHostSecurity.certificateFingerprint(
        certificatePem,
      );
      final savedFingerprint = TabletopHostSecurity.normalizeFingerprint(
        decoded['certificateSha256'] as String,
      );
      if (fingerprint != savedFingerprint) {
        throw const FormatException('Stored TLS identity fingerprint mismatch.');
      }
      TabletopHostSecurity.securityContextFromPem(
        certificatePem: certificatePem,
        privateKeyPem: privateKeyPem,
      );
      return TabletopHostIdentity(
        certificatePem: certificatePem,
        privateKeyPem: privateKeyPem,
        certificateSha256: fingerprint,
      );
    } on FormatException {
      rethrow;
    } on ArgumentError {
      rethrow;
    } catch (error) {
      throw FormatException('Stored TLS host identity is invalid: $error');
    }
  }

  /// Loads the saved identity only when it matches the pin stored in a
  /// table checkpoint. This prevents accidentally resuming with a different
  /// host identity before a socket is opened.
  Future<TabletopHostIdentity?> loadForFingerprint({
    required String expectedCertificateSha256,
  }) async {
    final expected = TabletopHostSecurity.normalizeFingerprint(
      expectedCertificateSha256,
    );
    final identity = await load();
    if (identity == null) return null;
    if (identity.certificateSha256 != expected) {
      throw StateError(
        'Saved TLS identity does not match this table\'s pinned certificate.',
      );
    }
    return identity;
  }

  Future<void> delete() => _secureStore.write(storageKey, '');
}
