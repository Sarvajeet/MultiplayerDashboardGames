import 'dart:convert';

import 'package:test/test.dart';
import 'package:tt_protocol/tt_protocol.dart';

PairingRandomBytes _deterministicRandom() {
  var next = 1;
  return (length) => List<int>.generate(length, (_) => next++ & 0xff);
}

List<int> _decodeSecret(String value) => base64Url.decode(base64Url.normalize(value));

PairingAuthority _authority({
  int challengeLifetimeMs = 30000,
  int inviteLifetimeMs = 300000,
  int sessionTokenLifetimeMs = 86400000,
}) =>
    PairingAuthority(
      sessionId: 'table-1',
      protocolMajor: 1,
      challengeLifetimeMs: challengeLifetimeMs,
      inviteLifetimeMs: inviteLifetimeMs,
      sessionTokenLifetimeMs: sessionTokenLifetimeMs,
      randomBytes: _deterministicRandom(),
    );

Hello _pairingHello(PairingInvite invite, Challenge challenge) => Hello(
      clientVersion: '0.1.0',
      minProtocolMajor: 1,
      maxProtocolMajor: 2,
      pairingTicketId: invite.ticketId,
      challengeId: challenge.challengeId,
      pairingProof: PairingAuthority.createProof(
        invite: invite,
        challenge: challenge,
        protocolMajor: 1,
      ),
    );

void main() {
  group('PairingAuthority', () {
    test('creates the same pairing proof from QR payload credentials', () {
      final authority = _authority();
      final invite = authority.createInvite(
        playerId: 'player-a',
        seatId: 'seat-a',
        nowEpochMs: 100,
      );
      final challenge = authority.issueChallenge(nowEpochMs: 101);
      final qr = invite.qrPayload;
      final fromQr = PairingAuthority.createProofFromQrPayload(
        ticketId: qr['ticketId']!,
        secret: _decodeSecret(qr['secret']!),
        challenge: challenge,
        protocolMajor: 1,
      );
      expect(
        fromQr,
        PairingAuthority.createProof(
          invite: invite,
          challenge: challenge,
          protocolMajor: 1,
        ),
      );
    });

    test('authenticates a one-time ticket with a nonce-bound HMAC proof', () {
      final authority = _authority();
      final invite = authority.createInvite(
        playerId: 'player-a',
        seatId: 'seat-a',
        nowEpochMs: 100,
      );
      final challenge = authority.issueChallenge(nowEpochMs: 101);
      final hello = _pairingHello(invite, challenge);

      final authenticated = authority.authenticateHello(
        hello: hello,
        nowEpochMs: 102,
        stateVersion: 7,
      );

      expect(authenticated.playerId, 'player-a');
      expect(authenticated.seatId, 'seat-a');
      expect(authenticated.welcome.sessionId, 'table-1');
      expect(authenticated.welcome.seatId, 'seat-a');
      expect(authenticated.welcome.stateVersion, 7);
      expect(authenticated.welcome.sessionToken, hasLength(32));
      expect(authority.outstandingTickets, 0);
      expect(authority.outstandingChallenges, 0);
      expect(authority.activeSessionTokens, 1);
    });

    test('rejects replay of a successful pairing challenge', () {
      final authority = _authority();
      final invite = authority.createInvite(
        playerId: 'player-a',
        seatId: 'seat-a',
        nowEpochMs: 100,
      );
      final challenge = authority.issueChallenge(nowEpochMs: 101);
      final hello = _pairingHello(invite, challenge);

      authority.authenticateHello(hello: hello, nowEpochMs: 102);
      expect(
        () => authority.authenticateHello(hello: hello, nowEpochMs: 103),
        throwsA(
          isA<PairingException>().having(
            (error) => error.failure,
            'failure',
            PairingFailure.invalidChallenge,
          ),
        ),
      );
    });

    test('rejects a bad proof and consumes only its challenge', () {
      final authority = _authority();
      final invite = authority.createInvite(
        playerId: 'player-a',
        seatId: 'seat-a',
        nowEpochMs: 100,
      );
      final challenge = authority.issueChallenge(nowEpochMs: 101);
      final badHello = Hello(
        clientVersion: '0.1.0',
        minProtocolMajor: 1,
        maxProtocolMajor: 1,
        pairingTicketId: invite.ticketId,
        challengeId: challenge.challengeId,
        pairingProof: List<int>.filled(32, 0),
      );

      expect(
        () => authority.authenticateHello(hello: badHello, nowEpochMs: 102),
        throwsA(
          isA<PairingException>().having(
            (error) => error.failure,
            'failure',
            PairingFailure.invalidProof,
          ),
        ),
      );
      expect(authority.outstandingTickets, 1);
      expect(authority.outstandingChallenges, 0);

      final freshChallenge = authority.issueChallenge(nowEpochMs: 103);
      final success = authority.authenticateHello(
        hello: _pairingHello(invite, freshChallenge),
        nowEpochMs: 104,
      );
      expect(success.playerId, 'player-a');
    });

    test('rejects expired challenges, tickets and unsupported protocol ranges', () {
      final challengeAuthority = _authority(
        challengeLifetimeMs: 20,
        inviteLifetimeMs: 200,
      );
      final invite = challengeAuthority.createInvite(
        playerId: 'player-a',
        seatId: 'seat-a',
        nowEpochMs: 100,
      );
      final challenge = challengeAuthority.issueChallenge(nowEpochMs: 101);
      expect(
        () => challengeAuthority.authenticateHello(
          hello: _pairingHello(invite, challenge),
          nowEpochMs: 121,
        ),
        throwsA(
          isA<PairingException>().having(
            (error) => error.failure,
            'failure',
            PairingFailure.challengeExpired,
          ),
        ),
      );

      final ticketAuthority = _authority(
        challengeLifetimeMs: 100,
        inviteLifetimeMs: 20,
      );
      final shortInvite = ticketAuthority.createInvite(
        playerId: 'player-b',
        seatId: 'seat-b',
        nowEpochMs: 200,
      );
      final validChallenge = ticketAuthority.issueChallenge(nowEpochMs: 201);
      expect(
        () => ticketAuthority.authenticateHello(
          hello: _pairingHello(shortInvite, validChallenge),
          nowEpochMs: 220,
        ),
        throwsA(
          isA<PairingException>().having(
            (error) => error.failure,
            'failure',
            PairingFailure.ticketExpired,
          ),
        ),
      );

      final versionAuthority = _authority();
      final versionInvite = versionAuthority.createInvite(
        playerId: 'player-c',
        seatId: 'seat-c',
        nowEpochMs: 300,
      );
      final versionChallenge = versionAuthority.issueChallenge(nowEpochMs: 301);
      expect(
        () => versionAuthority.authenticateHello(
          hello: Hello(
            clientVersion: '0.1.0',
            minProtocolMajor: 2,
            maxProtocolMajor: 3,
            pairingTicketId: versionInvite.ticketId,
            challengeId: versionChallenge.challengeId,
            pairingProof: [1],
          ),
          nowEpochMs: 302,
        ),
        throwsA(
          isA<PairingException>().having(
            (error) => error.failure,
            'failure',
            PairingFailure.protocolMismatch,
          ),
        ),
      );
    });

    test('rotates resume tokens and rejects their reuse', () {
      final authority = _authority();
      final invite = authority.createInvite(
        playerId: 'player-a',
        seatId: 'seat-a',
        nowEpochMs: 100,
      );
      final challenge = authority.issueChallenge(nowEpochMs: 101);
      final first = authority.authenticateHello(
        hello: _pairingHello(invite, challenge),
        nowEpochMs: 102,
      );

      final resumed = authority.authenticateHello(
        hello: Hello(
          clientVersion: '0.1.0',
          minProtocolMajor: 1,
          maxProtocolMajor: 1,
          sessionToken: first.welcome.sessionToken,
        ),
        nowEpochMs: 103,
        stateVersion: 44,
      );

      expect(resumed.playerId, first.playerId);
      expect(resumed.seatId, first.seatId);
      expect(resumed.welcome.stateVersion, 44);
      expect(resumed.welcome.sessionToken, isNot(first.welcome.sessionToken));
      expect(authority.activeSessionTokens, 1);

      expect(
        () => authority.authenticateHello(
          hello: Hello(
            clientVersion: '0.1.0',
            minProtocolMajor: 1,
            maxProtocolMajor: 1,
            sessionToken: first.welcome.sessionToken,
          ),
          nowEpochMs: 104,
        ),
        throwsA(
          isA<PairingException>().having(
            (error) => error.failure,
            'failure',
            PairingFailure.invalidSessionToken,
          ),
        ),
      );
    });

    test('rejects invalid identity and mixed pairing/resume credentials', () {
      final authority = _authority();
      expect(
        () => authority.createInvite(
          playerId: '',
          seatId: 'seat-a',
          nowEpochMs: 1,
        ),
        throwsA(isA<PairingException>()),
      );
      expect(
        () => Hello(
          clientVersion: '0.1.0',
          minProtocolMajor: 1,
          maxProtocolMajor: 1,
          pairingTicketId: 'ticket',
          sessionToken: [1, 2, 3],
        ),
        throwsArgumentError,
      );
    });

    test('restores tickets and hashed resume records but drops challenges', () {
      final authority = _authority();
      final firstInvite = authority.createInvite(
        playerId: 'player-a',
        seatId: 'seat-a',
        nowEpochMs: 100,
      );
      final firstChallenge = authority.issueChallenge(nowEpochMs: 101);
      final authenticated = authority.authenticateHello(
        hello: _pairingHello(firstInvite, firstChallenge),
        nowEpochMs: 102,
      );
      final pendingInvite = authority.createInvite(
        playerId: 'player-b',
        seatId: 'seat-b',
        nowEpochMs: 103,
      );
      final pendingChallenge = authority.issueChallenge(nowEpochMs: 103);
      final snapshot = authority.exportSnapshot();

      final encodedSnapshot = jsonEncode(snapshot);
      expect(
        encodedSnapshot,
        isNot(contains(base64Url.encode(authenticated.welcome.sessionToken))),
      );

      var nextByte = 101;
      final restored = PairingAuthority.restoreSnapshot(
        snapshot: snapshot,
        nowEpochMs: 104,
        randomBytes: (length) =>
            List<int>.generate(length, (_) => nextByte++ & 0xff),
      );
      expect(restored.revision, authority.revision);
      expect(restored.activeSessionTokens, 1);
      expect(restored.outstandingTickets, 1);
      expect(restored.outstandingChallenges, 0);

      final resumed = restored.authenticateHello(
        hello: Hello(
          clientVersion: '0.1.0',
          minProtocolMajor: 1,
          maxProtocolMajor: 1,
          sessionToken: authenticated.welcome.sessionToken,
        ),
        nowEpochMs: 105,
        stateVersion: 19,
      );
      expect(resumed.playerId, 'player-a');
      expect(resumed.seatId, 'seat-a');
      expect(resumed.welcome.stateVersion, 19);
      expect(restored.revision, greaterThan(authority.revision));

      expect(
        () => restored.authenticateHello(
          hello: _pairingHello(pendingInvite, pendingChallenge),
          nowEpochMs: 106,
        ),
        throwsA(
          isA<PairingException>().having(
            (error) => error.failure,
            'failure',
            PairingFailure.invalidChallenge,
          ),
        ),
      );

      final freshChallenge = restored.issueChallenge(nowEpochMs: 107);
      final paired = restored.authenticateHello(
        hello: _pairingHello(pendingInvite, freshChallenge),
        nowEpochMs: 108,
      );
      expect(paired.playerId, 'player-b');
      expect(paired.seatId, 'seat-b');
    });
  });
}
