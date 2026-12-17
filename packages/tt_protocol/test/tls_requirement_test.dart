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
}
