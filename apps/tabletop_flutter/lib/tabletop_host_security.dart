import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';

/// Small game-family-neutral host security helpers shared by table runtimes.
abstract final class TabletopHostSecurity {
  static SecurityContext securityContextFromPem({
    required String certificatePem,
    required String privateKeyPem,
  }) {
    if (!certificatePem.contains('BEGIN CERTIFICATE') ||
        !privateKeyPem.contains('BEGIN')) {
      throw const FormatException(
        'Provide a PEM certificate and its matching private key.',
      );
    }
    return SecurityContext()
      ..useCertificateChainBytes(
        Uint8List.fromList(utf8.encode(certificatePem)),
      )
      ..usePrivateKeyBytes(
        Uint8List.fromList(utf8.encode(privateKeyPem)),
      );
  }

  static String certificateFingerprint(String certificatePem) {
    final match = RegExp(
      r'-----BEGIN CERTIFICATE-----([\s\S]+?)-----END CERTIFICATE-----',
    ).firstMatch(certificatePem);
    if (match == null) {
      throw const FormatException('Certificate PEM block was not found.');
    }
    final encoded = match.group(1)!.replaceAll(RegExp(r'\s'), '');
    final der = base64.decode(base64.normalize(encoded));
    return sha256.convert(der).toString();
  }

  static String normalizeFingerprint(String fingerprint) {
    final value = fingerprint.replaceAll(':', '').toLowerCase();
    if (!RegExp(r'^[0-9a-f]{64}$').hasMatch(value)) {
      throw ArgumentError.value(
        fingerprint,
        'certificateSha256',
        'Expected a SHA-256 certificate fingerprint.',
      );
    }
    return value;
  }

  static String createSessionId() {
    final random = Random.secure();
    final bytes = List<int>.generate(18, (_) => random.nextInt(256));
    return base64Url.encode(bytes).replaceAll('=', '');
  }
}
