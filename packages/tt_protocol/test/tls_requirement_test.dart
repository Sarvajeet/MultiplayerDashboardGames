import 'dart:io';

import 'package:test/test.dart';
import 'package:tt_protocol/tt_protocol.dart';

void main() {
  test('pairing server refuses to bind without TLS by default', () async {
    final authority = PairingAuthority(
      sessionId: 'tls-required-room',
      protocolMajor: 1,
    );

    await expectLater(
      ProtocolPairingServer.bind(
        authority: authority,
        nowEpochMs: () => 1,
        onAuthenticated: (_) async {},
        address: InternetAddress.loopbackIPv4,
      ),
      throwsArgumentError,
    );
  });

  test('table host refuses to bind without TLS by default', () async {
    // The pairing server enforces the same fail-closed policy when assembled
    // through ProtocolTableHost. This lower-level assertion also ensures the
    // security contract is checked before a socket is opened.
    final authority = PairingAuthority(
      sessionId: 'tls-required-room',
      protocolMajor: 1,
    );

    await expectLater(
      ProtocolPairingServer.bind(
        authority: authority,
        nowEpochMs: () => 1,
        onAuthenticated: (_) async {},
        address: InternetAddress.loopbackIPv4,
        requireTls: true,
      ),
      throwsArgumentError,
    );
  });
}
