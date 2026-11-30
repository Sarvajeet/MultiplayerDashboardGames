import 'dart:async';
import 'dart:typed_data';

import 'package:test/test.dart';
import 'package:tt_protocol/tt_protocol.dart';
import 'package:tt_transport/tt_transport.dart';

class _MemoryTransport implements TransportConnection {
  _MemoryTransport._();

  static (_MemoryTransport, _MemoryTransport) pair() {
    final first = _MemoryTransport._();
    final second = _MemoryTransport._();
    first._other = second;
    second._other = first;
    return (first, second);
  }

  late final _MemoryTransport _other;
  final StreamController<Uint8List> _messages = StreamController<Uint8List>();
  bool _open = true;

  @override
  Stream<Uint8List> get messages => _messages.stream;
  @override
  bool get isOpen => _open;
  @override
  bool get isSecure => false;

  @override
  Future<void> send(Uint8List message) async {
    if (!_open || !_other._open) throw StateError('Transport closed.');
    _other._messages.add(Uint8List.fromList(message));
  }

  @override
  Future<void> close({int? code, String? reason}) async {
    if (!_open) return;
    _open = false;
    unawaited(_messages.close());
  }
}

PairingRandomBytes _deterministicRandom() {
  var next = 1;
  return (length) => List<int>.generate(length, (_) => next++ & 0xff);
}

PairingAuthority _authority() => PairingAuthority(
      sessionId: 'table-1',
      protocolMajor: 1,
      randomBytes: _deterministicRandom(),
    );

void main() {
  test('performs Challenge/Hello/Welcome and hands authenticated identity off',
      () async {
    final authority = _authority();
    final invite = authority.createInvite(
      playerId: 'player-a',
      seatId: 'seat-a',
      nowEpochMs: 100,
    );
    final pair = _MemoryTransport.pair();
    final client = ProtocolPeer(pair.$1);
    final host = ProtocolPeer(pair.$2);
    final authenticated = Completer<AuthenticatedSession>();
    final handshake = ProtocolPairingHandshake(
      peer: host,
      authority: authority,
      nowEpochMs: () => 101,
      onAuthenticated: authenticated.complete,
    );
    final incoming = StreamIterator<Envelope>(client.messages);

    try {
      await handshake.start();
      expect(await incoming.moveNext(), isTrue);
      final challenge = incoming.current.body as Challenge;
      expect(challenge.sessionId, 'table-1');

      final proof = PairingAuthority.createProof(
        invite: invite,
        challenge: challenge,
        protocolMajor: 1,
      );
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
          pairingProof: proof,
        ),
      ));

      expect(await incoming.moveNext(), isTrue);
      final welcome = incoming.current.body as Welcome;
      final session = await authenticated.future.timeout(
        const Duration(seconds: 3),
      );
      expect(handshake.isAuthenticated, isTrue);
      expect(session.playerId, 'player-a');
      expect(session.seatId, 'seat-a');
      expect(welcome.sessionToken, session.welcome.sessionToken);

      // The first post-Welcome frame must survive the listener handoff.
      await client.send(Envelope(
        protocolMajor: 1,
        sequence: 2,
        acknowledgement: incoming.current.sequence,
        body: Ping(222),
      ));
      final postAuthMessages = StreamIterator<Envelope>(
        handshake.authenticatedMessages,
      );
      expect(await postAuthMessages.moveNext(), isTrue);
      expect(postAuthMessages.current.body, isA<Ping>());
      await postAuthMessages.cancel();
    } finally {
      await incoming.cancel();
      await handshake.close();
      await client.close();
      await host.close();
    }
  });


  test('closes an unauthenticated peer when its challenge expires', () async {
    final authority = PairingAuthority(
      sessionId: 'table-1',
      protocolMajor: 1,
      challengeLifetimeMs: 20,
      randomBytes: _deterministicRandom(),
    );
    final pair = _MemoryTransport.pair();
    final client = ProtocolPeer(pair.$1);
    final host = ProtocolPeer(pair.$2);
    final handshake = ProtocolPairingHandshake(
      peer: host,
      authority: authority,
      nowEpochMs: () => 101,
      onAuthenticated: (_) => fail('An idle peer must not authenticate.'),
    );
    final incoming = StreamIterator<Envelope>(client.messages);

    try {
      await handshake.start();
      expect(await incoming.moveNext(), isTrue);
      expect(incoming.current.body, isA<Challenge>());
      expect(await incoming.moveNext().timeout(
        const Duration(seconds: 2),
      ), isTrue);
      final notice = incoming.current.body as Notice;
      expect(notice.kind, 'pairing-rejected');
      expect(notice.arguments, [PairingFailure.challengeExpired.name]);
      expect(handshake.isAuthenticated, isFalse);
    } finally {
      await incoming.cancel();
      await handshake.close();
      await client.close();
      await host.close();
    }
  });

  test('accepts a rotated resume token on a new connection', () async {
    final authority = _authority();
    final invite = authority.createInvite(
      playerId: 'player-a',
      seatId: 'seat-a',
      nowEpochMs: 100,
    );
    final firstPair = _MemoryTransport.pair();
    final firstClient = ProtocolPeer(firstPair.$1);
    final firstHost = ProtocolPeer(firstPair.$2);
    final firstAuth = Completer<AuthenticatedSession>();
    final firstHandshake = ProtocolPairingHandshake(
      peer: firstHost,
      authority: authority,
      nowEpochMs: () => 101,
      onAuthenticated: firstAuth.complete,
    );
    final firstIncoming = StreamIterator<Envelope>(firstClient.messages);

    await firstHandshake.start();
    expect(await firstIncoming.moveNext(), isTrue);
    final firstChallenge = firstIncoming.current.body as Challenge;
    await firstClient.send(Envelope(
      protocolMajor: 1,
      sequence: 1,
      acknowledgement: firstIncoming.current.sequence,
      body: Hello(
        clientVersion: '0.1.0',
        minProtocolMajor: 1,
        maxProtocolMajor: 1,
        pairingTicketId: invite.ticketId,
        challengeId: firstChallenge.challengeId,
        pairingProof: PairingAuthority.createProof(
          invite: invite,
          challenge: firstChallenge,
          protocolMajor: 1,
        ),
      ),
    ));
    expect(await firstIncoming.moveNext(), isTrue);
    final firstWelcome = firstIncoming.current.body as Welcome;
    final firstSession = await firstAuth.future.timeout(
      const Duration(seconds: 3),
    );
    await firstIncoming.cancel();
    await firstHandshake.close();
    await firstClient.close();
    await firstHost.close();

    final secondPair = _MemoryTransport.pair();
    final secondClient = ProtocolPeer(secondPair.$1);
    final secondHost = ProtocolPeer(secondPair.$2);
    final resumedAuth = Completer<AuthenticatedSession>();
    final secondHandshake = ProtocolPairingHandshake(
      peer: secondHost,
      authority: authority,
      nowEpochMs: () => 200,
      onAuthenticated: resumedAuth.complete,
    );
    final secondIncoming = StreamIterator<Envelope>(secondClient.messages);

    try {
      await secondHandshake.start();
      expect(await secondIncoming.moveNext(), isTrue);
      expect(secondIncoming.current.body, isA<Challenge>());
      await secondClient.send(Envelope(
        protocolMajor: 1,
        sequence: 1,
        acknowledgement: secondIncoming.current.sequence,
        body: Hello(
          clientVersion: '0.1.0',
          minProtocolMajor: 1,
          maxProtocolMajor: 1,
          sessionToken: firstWelcome.sessionToken,
        ),
      ));
      expect(await secondIncoming.moveNext(), isTrue);
      final welcome = secondIncoming.current.body as Welcome;
      final resumed = await resumedAuth.future.timeout(
        const Duration(seconds: 3),
      );

      expect(resumed.playerId, firstSession.playerId);
      expect(resumed.seatId, firstSession.seatId);
      expect(welcome.sessionToken, isNot(firstWelcome.sessionToken));
    } finally {
      await secondIncoming.cancel();
      await secondHandshake.close();
      await secondClient.close();
      await secondHost.close();
    }
  });

  test('rejects invalid pairing proof and emits a generic rejection notice',
      () async {
    final authority = _authority();
    final invite = authority.createInvite(
      playerId: 'player-a',
      seatId: 'seat-a',
      nowEpochMs: 100,
    );
    final pair = _MemoryTransport.pair();
    final client = ProtocolPeer(pair.$1);
    final host = ProtocolPeer(pair.$2);
    final handshake = ProtocolPairingHandshake(
      peer: host,
      authority: authority,
      nowEpochMs: () => 101,
      onAuthenticated: (_) => fail('Invalid proof must not authenticate.'),
    );
    final incoming = StreamIterator<Envelope>(client.messages);

    try {
      await handshake.start();
      expect(await incoming.moveNext(), isTrue);
      final challenge = incoming.current.body as Challenge;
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
          pairingProof: List<int>.filled(32, 0),
        ),
      ));
      expect(await incoming.moveNext(), isTrue);
      final notice = incoming.current.body as Notice;
      expect(notice.kind, 'pairing-rejected');
      expect(notice.localizationKey, 'pairing.rejected');
      expect(notice.arguments, [PairingFailure.invalidProof.name]);
    } finally {
      await incoming.cancel();
      await handshake.close();
      await client.close();
      await host.close();
    }
  });
}
