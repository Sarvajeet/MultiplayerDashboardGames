import 'dart:convert';

// ignore: deprecated_member_use
import 'package:flutter/material.dart';

import 'package:mobile_scanner/mobile_scanner.dart';

/// Validated fields carried by a QR invite issued by a Tabletop host.
final class TabletopInviteQrPayload {
  const TabletopInviteQrPayload({
    required this.hostUri,
    required this.certificateSha256,
    required this.ticketId,
    required this.secret,
  });

  final Uri hostUri;
  final String certificateSha256;
  final String ticketId;
  final String secret;

  factory TabletopInviteQrPayload.parse(String source) {
    final decoded = jsonDecode(source);
    if (decoded is! Map<String, dynamic>) {
      throw const FormatException('The QR code is not a Tabletop invite.');
    }
    final ticketId = decoded['ticketId'];
    final secret = decoded['secret'];
    final hostValue = decoded['hostUri'];
    final fingerprintValue = decoded['certificateSha256'];
    if (ticketId is! String ||
        ticketId.isEmpty ||
        secret is! String ||
        secret.isEmpty ||
        hostValue is! String ||
        fingerprintValue is! String) {
      throw const FormatException(
        'The invite must contain a host address, seat ticket and TLS pin.',
      );
    }

    final hostUri = Uri.tryParse(hostValue);
    if (hostUri == null ||
        hostUri.scheme != 'wss' ||
        hostUri.host.isEmpty) {
      throw const FormatException(
        'The invite host must use a secure wss:// address.',
      );
    }
    final fingerprint = fingerprintValue.replaceAll(':', '').toLowerCase();
    if (!RegExp(r'^[0-9a-f]{64}$').hasMatch(fingerprint)) {
      throw const FormatException(
        'The invite has an invalid TLS certificate fingerprint.',
      );
    }
    try {
      final secretBytes =
          base64Url.decode(base64Url.normalize(secret));
      if (secretBytes.length != 32) {
        throw const FormatException('The invite secret length is invalid.');
      }
    } on FormatException {
      throw const FormatException('The invite secret is not valid base64url.');
    }

    return TabletopInviteQrPayload(
      hostUri: hostUri,
      certificateSha256: fingerprint,
      ticketId: ticketId,
      secret: secret,
    );
  }
}

/// In-app QR scanner for secure Tabletop seat invites.
class InviteQrScannerScreen extends StatefulWidget {
  const InviteQrScannerScreen({super.key});

  @override
  State<InviteQrScannerScreen> createState() => _InviteQrScannerScreenState();
}

class _InviteQrScannerScreenState extends State<InviteQrScannerScreen> {
  bool _handled = false;
  String? _scanError;
  String? _lastValue;

  void _onDetect(BarcodeCapture capture) {
    if (_handled) return;
    for (final barcode in capture.barcodes) {
      final raw = barcode.rawValue;
      if (raw == null || raw == _lastValue) continue;
      _lastValue = raw;
      try {
        TabletopInviteQrPayload.parse(raw);
        _handled = true;
        Navigator.of(context).pop(raw);
        return;
      } on FormatException catch (error) {
        if (mounted) setState(() => _scanError = error.message);
      }
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(
          title: const Text('Scan seat invite'),
          backgroundColor: const Color(0xFF172E28),
          foregroundColor: Colors.white,
        ),
        body: Stack(
          fit: StackFit.expand,
          children: [
            MobileScanner(onDetect: _onDetect),
            IgnorePointer(
              child: Center(
                child: Container(
                  width: 270,
                  height: 270,
                  decoration: BoxDecoration(
                    border: Border.all(
                      color: const Color(0xFFB7D5C5),
                      width: 4,
                    ),
                    borderRadius: BorderRadius.circular(24),
                  ),
                ),
              ),
            ),
            Align(
              alignment: Alignment.bottomCenter,
              child: SafeArea(
                child: Container(
                  width: double.infinity,
                  margin: const EdgeInsets.all(18),
                  padding: const EdgeInsets.all(16),
                  decoration: BoxDecoration(
                    color: const Color(0xEE172E28),
                    borderRadius: BorderRadius.circular(16),
                  ),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Text(
                        'Point your camera at your seat QR',
                        style: TextStyle(
                          color: Colors.white,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                      if (_scanError != null) ...[
                        const SizedBox(height: 8),
                        Text(
                          _scanError!,
                          textAlign: TextAlign.center,
                          style: const TextStyle(
                            color: Color(0xFFFFD4CD),
                            fontSize: 12,
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
            ),
          ],
        ),
      );
}
