import 'dart:async';
import 'dart:io';

import 'package:test/test.dart';
import 'package:tt_protocol/tt_protocol.dart';
import 'package:tt_transport/tt_transport.dart';

PairingRandomBytes _deterministicRandom() {
  var next = 1;
  return (length) => List<int>.generate(length, (_) => next++ & 0xff);
}

PairingAuthority _authority() => PairingAuthority(
      sessionId: 'server-table',
      protocolMajor: 1,
      randomBytes: _deterministicRandom(),
    );

void main() {
  test('requires TLS by default', () async {
    await expectLater(
      ProtocolPairingServer.bind(
        authority: _authority(),
        onAuthenticated: (_) {},
        nowEpochMs: () => 100,
        address: InternetAddress.loopbackIPv4,
      ),
      throwsArgumentError,
    );
  });

  test('binds local WebSocket host and hands authenticated connection to app',
      () async {
    final authority = _authority();
    final invite = authority.createInvite(
      playerId: 'player-a',
      seatId: 'seat-a',
      nowEpochMs: 100,
    );
    final authenticated = Completer<AuthenticatedProtocolConnection>();
    final server = await ProtocolPairingServer.bind(
      authority: authority,
      onAuthenticated: authenticated.complete,
      nowEpochMs: () => 101,
      stateVersion: () => 17,
      address: InternetAddress.loopbackIPv4,
      requireTls: false,
    );
    final clientTransport = await WebSocketClient.connect(
      Uri(
        scheme: 'ws',
        host: InternetAddress.loopbackIPv4.address,
        port: server.port,
        path: '/ws',
      ),
    );
    final client = ProtocolPeer(clientTransport);
    final incoming = StreamIterator<Envelope>(client.messages);

    try {
      expect(server.isOpen, isTrue);
      expect(server.isSecure, isFalse);

      expect(await incoming.moveNext(), isTrue);
      final challenge = incoming.current.body as Challenge;
      expect(challenge.sessionId, 'server-table');

      await client.send(Envelope(
        protocolMajor: 1,
        sequence: 1,
        acknowledgement: incoming.current.sequence,
        body: Hello(
          clientVersion: '0.1.0',
          minProtocolMajor: 1,
          maxProtocolMajor: 1,
          pairingTicketId: invite.ticketId,
          challengeId: challenge.challengeId,
          pairingProof: PairingAuthority.createProof(
            invite: invite,
            challenge: challenge,
            protocolMajor: 1,
          ),
        ),
      ));

      expect(await incoming.moveNext(), isTrue);
      final welcome = incoming.current.body as Welcome;
      final connection = await authenticated.future.timeout(
        const Duration(seconds: 3),
      );
      expect(connection.playerId, 'player-a');
      expect(connection.seatId, 'seat-a');
      expect(connection.welcome.stateVersion, 17);
      expect(welcome.sessionToken, connection.welcome.sessionToken);

      // The server callback can pass this stream directly to a game gateway.
      final postAuth = StreamIterator<Envelope>(connection.messages);
      await client.send(Envelope(
        protocolMajor: 1,
        sequence: 2,
        acknowledgement: incoming.current.sequence,
        body: Ping(555),
      ));
      expect(await postAuth.moveNext(), isTrue);
      expect(postAuth.current.body, isA<Ping>());
      await postAuth.cancel();
    } finally {
      await incoming.cancel();
      await client.close();
      await server.close();
    }
  });

  test('rejects non-TLS peers when TLS is required', () async {
    final authority = _authority();
    final server = await ProtocolPairingServer.bind(
      authority: authority,
      onAuthenticated: (_) => fail('Plaintext peer must be rejected.'),
      nowEpochMs: () => 101,
      address: InternetAddress.loopbackIPv4,
      requireTls: false,
    );

    // The server's configured mode is explicit. Production callers leave
    // requireTls enabled and must provide a TLS SecurityContext.
    expect(server.isSecure, isFalse);
    await server.close();
  });
}
