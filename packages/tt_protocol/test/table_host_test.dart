import 'dart:async';
import 'package:crypto/crypto.dart';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:test/test.dart';
import 'package:tt_engine/tt_engine.dart';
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

enum _Action { increment }

class _Game implements GameDefinition<int, _Action, int, String> {
  @override
  GameInfo get info => const GameInfo(
        id: 'integrated-table',
        name: 'Integrated Table Test',
        version: 1,
        minPlayers: 2,
        maxPlayers: 4,
      );

  @override
  int setup(GameConfig config, List<SeatId> seats, GameRng rng) => 0;

  @override
  Stage stage(int state) => const SequentialStage('seat-a');

  @override
  List<_Action> legalActions(int state, SeatId seat) =>
      seat == 'seat-a' ? const [_Action.increment] : const [];

  @override
  Transition<int> apply(
    int state,
    SeatId seat,
    _Action action,
    GameRng rng,
  ) =>
      Applied(state + 1, [
        GameEvent<Object?>(
          type: 'score',
          payload: state + 1,
          audience: const PublicAudience(),
        ),
        const GameEvent<Object?>(
          type: 'board-animation',
          payload: 'deal',
          audience: BoardAudience(),
        ),
        GameEvent<Object?>(
          type: 'private',
          payload: 'secret-$seat',
          audience: SeatsAudience([seat]),
        ),
      ]);

  @override
  int publicView(int state) => state;

  @override
  String privateView(int state, SeatId seat) => 'hand-$seat-$state';

  @override
  Outcome? outcome(int state) => null;
}

TableSession _lobby() {
  var lobby = TableSession(
    id: 'integrated-room',
    gameId: 'integrated-table',
    hostPlayerId: 'player-a',
    config: GameConfig(),
    seats: const [
      SessionSeat(id: 'seat-a', playerId: 'player-a', displayName: 'A'),
      SessionSeat(id: 'seat-b', playerId: 'player-b', displayName: 'B'),
    ],
    createdAtEpochMs: 100,
    updatedAtEpochMs: 100,
  );
  lobby = lobby.setReady(playerId: 'player-a', isReady: true, nowEpochMs: 101);
  lobby = lobby.setReady(playerId: 'player-b', isReady: true, nowEpochMs: 102);
  return lobby;
}

AuthoritativeGameSession<int, _Action, int, String> _game() =>
    AuthoritativeGameSession<int, _Action, int, String>.start(
      lobby: _lobby(),
      definition: _Game(),
      seed: 5,
      nowEpochMs: 103,
    );

ProtocolViewEncoder<int, String, _Action> _encoder() =>
    ProtocolViewEncoder<int, String, _Action>(
      publicView: (value) => Uint8List.fromList(utf8.encode('public:$value')),
      privateView: (value) => Uint8List.fromList(utf8.encode(value)),
      legalAction: (value) => Uint8List.fromList(utf8.encode(value.name)),
      stage: (value) => Uint8List.fromList(utf8.encode(value.runtimeType.toString())),
      event: (value) => Uint8List.fromList(
        utf8.encode(value.type + ':' + value.payload.toString()),
      ),
    );

PairingRandomBytes _deterministicRandom() {
  var next = 1;
  return (length) => List<int>.generate(length, (_) => next++ & 0xff);
}

void main() {
  test('host binds pairing, attaches board and routes controller actions',
      () async {
    final connected = Completer<void>();
    final host = await ProtocolTableHost.bind<int, _Action, int, String>(
      session: _game(),
      encoder: _encoder(),
      decodeAction: (bytes) {
        if (bytes.length != 1 || bytes.single != 1) {
          throw const FormatException('Invalid action bytes.');
        }
        return _Action.increment;
      },
      nowEpochMs: () => 105,
      nowMicros: () => 106,
      randomBytes: _deterministicRandom(),
      address: InternetAddress.loopbackIPv4,
      requireTls: false,
      onControllerConnected: (_, __) => connected.complete(),
    );

    final boardPair = _MemoryTransport.pair();
    final boardClient = ProtocolPeer(boardPair.$1);
    final boardGateway = await host.attachBoard(
      peer: ProtocolPeer(boardPair.$2),
    );
    final boardIncoming = StreamIterator<Envelope>(boardClient.messages);

    final clientTransport = await WebSocketClient.connect(
      Uri(
        scheme: 'ws',
        host: InternetAddress.loopbackIPv4.address,
        port: host.port,
        path: '/ws',
      ),
    );
    final controller = ProtocolPeer(clientTransport);
    final controllerIncoming = StreamIterator<Envelope>(controller.messages);

    try {
      expect(host.isOpen, isTrue);
      expect(host.isSecure, isFalse);

      expect(await boardIncoming.moveNext(), isTrue);
      expect(utf8.decode(
        (boardIncoming.current.body as Snapshot).publicView,
      ), 'public:0');

      final invite = host.invitePlayer(
        playerId: 'player-a',
        nowEpochMs: 105,
      );
      expect(invite.seatId, 'seat-a');

      expect(await controllerIncoming.moveNext(), isTrue);
      final challenge = controllerIncoming.current.body as Challenge;
      expect(controllerIncoming.current.sequence, 1);
      await controller.send(Envelope(
        protocolMajor: 1,
        sequence: 1,
        acknowledgement: controllerIncoming.current.sequence,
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

      expect(await controllerIncoming.moveNext(), isTrue);
      expect(controllerIncoming.current.body, isA<Welcome>());
      expect(controllerIncoming.current.sequence, 2);
      await connected.future.timeout(const Duration(seconds: 3));
      expect(host.activeConnections, 2);

      expect(await controllerIncoming.moveNext(), isTrue);
      final initial = controllerIncoming.current.body as Snapshot;
      expect(controllerIncoming.current.sequence, 3);
      expect(utf8.decode(initial.privateView), 'hand-seat-a-0');

      await controller.send(Envelope(
        protocolMajor: 1,
        sequence: 2,
        acknowledgement: controllerIncoming.current.sequence,
        body: ActionRequest(
          clientActionId: 'move-1',
          baseVersion: initial.stateVersion,
          action: [1],
        ),
      ));

      expect(await controllerIncoming.moveNext(), isTrue);
      expect((controllerIncoming.current.body as ActionResult).accepted, isTrue);
      expect(controllerIncoming.current.sequence, 4);
      expect(await controllerIncoming.moveNext(), isTrue);
      expect(controllerIncoming.current.sequence, 5);
      expect(
        (controllerIncoming.current.body as EventBatch).events.map(utf8.decode),
        ['score:1', 'private:secret-seat-a'],
      );
      expect(await controllerIncoming.moveNext(), isTrue);
      final updatedController = controllerIncoming.current.body as Snapshot;
      expect(controllerIncoming.current.sequence, 6);
      expect(utf8.decode(updatedController.privateView), 'hand-seat-a-1');

      expect(await boardIncoming.moveNext(), isTrue);
      final boardEvents = boardIncoming.current.body as EventBatch;
      expect(boardEvents.events.map(utf8.decode), [
        'score:1',
        'board-animation:deal',
      ]);
      expect(await boardIncoming.moveNext(), isTrue);
      final updatedBoard = boardIncoming.current.body as Snapshot;
      expect(utf8.decode(updatedBoard.publicView), 'public:1');
      expect(updatedBoard.privateView, isEmpty);
      expect(updatedBoard.legalActions, isEmpty);
    } finally {
      await controllerIncoming.cancel();
      await boardIncoming.cancel();
      await controller.close();
      await boardClient.close();
      await host.close();
      await boardGateway.close();
    }
  });

  test('table host can resume with a restored pairing registry', () async {
    final authority = PairingAuthority(
      sessionId: 'integrated-room',
      protocolMajor: 1,
      randomBytes: _deterministicRandom(),
    );
    final host = await ProtocolTableHost.bind<int, _Action, int, String>(
      session: _game(),
      encoder: _encoder(),
      decodeAction: (_) => _Action.increment,
      nowEpochMs: () => 105,
      address: InternetAddress.loopbackIPv4,
      requireTls: false,
      restoredPairingAuthority: authority,
    );

    final invite = host.invitePlayer(playerId: 'player-a', nowEpochMs: 105);
    final challenge = authority.issueChallenge(nowEpochMs: 106);
    final authenticated = authority.authenticateHello(
      hello: Hello(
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
      nowEpochMs: 107,
      stateVersion: host.session.stateVersion,
    );
    final pairingSnapshot = authority.exportSnapshot();
    await host.close();

    final restoredAuthority = PairingAuthority.restoreSnapshot(
      snapshot: pairingSnapshot,
      nowEpochMs: 108,
      randomBytes: _deterministicRandom(),
    );
    final restoredHost =
        await ProtocolTableHost.bind<int, _Action, int, String>(
      session: _game(),
      encoder: _encoder(),
      decodeAction: (_) => _Action.increment,
      nowEpochMs: () => 109,
      address: InternetAddress.loopbackIPv4,
      requireTls: false,
      restoredPairingAuthority: restoredAuthority,
    );

    try {
      expect(identical(restoredHost.pairingAuthority, restoredAuthority), isTrue);
      final resumed = restoredHost.pairingAuthority.authenticateHello(
        hello: Hello(
          clientVersion: '0.1.0',
          minProtocolMajor: 1,
          maxProtocolMajor: 1,
          sessionToken: authenticated.welcome.sessionToken,
        ),
        nowEpochMs: 109,
        stateVersion: restoredHost.session.stateVersion,
      );
      expect(resumed.playerId, 'player-a');
      expect(resumed.seatId, 'seat-a');
      expect(resumed.welcome.stateVersion, restoredHost.session.stateVersion);
    } finally {
      await restoredHost.close();
    }
  });


  test('resumed phone replay is deduplicated after a complete host restart',
      () async {
    final firstHost = await ProtocolTableHost.bind<int, _Action, int, String>(
      session: _game(),
      encoder: _encoder(),
      decodeAction: (bytes) {
        if (bytes.length != 1 || bytes.single != 1) {
          throw const FormatException('Invalid action bytes.');
        }
        return _Action.increment;
      },
      nowEpochMs: () => 105,
      randomBytes: _deterministicRandom(),
      address: InternetAddress.loopbackIPv4,
      requireTls: false,
    );

    final firstInvite = firstHost.invitePlayer(
      playerId: 'player-a',
      nowEpochMs: 105,
    );
    final firstTransport = await WebSocketClient.connect(
      Uri(
        scheme: 'ws',
        host: InternetAddress.loopbackIPv4.address,
        port: firstHost.port,
        path: '/ws',
      ),
    );
    final firstPeer = ProtocolPeer(firstTransport);
    final firstIncoming = StreamIterator<Envelope>(firstPeer.messages);

    ProtocolTableHost<int, _Action, int, String>? restoredHost;
    ProtocolPeer? resumedPeer;
    StreamIterator<Envelope>? resumedIncoming;
    try {
      expect(await firstIncoming.moveNext(), isTrue);
      final challenge = firstIncoming.current.body as Challenge;
      await firstPeer.send(Envelope(
        protocolMajor: 1,
        sequence: 1,
        acknowledgement: firstIncoming.current.sequence,
        body: Hello(
          clientVersion: '0.1.0',
          minProtocolMajor: 1,
          maxProtocolMajor: 1,
          pairingTicketId: firstInvite.ticketId,
          challengeId: challenge.challengeId,
          pairingProof: PairingAuthority.createProof(
            invite: firstInvite,
            challenge: challenge,
            protocolMajor: 1,
          ),
        ),
      ));

      expect(await firstIncoming.moveNext(), isTrue);
      final firstWelcome = firstIncoming.current.body as Welcome;
      expect(await firstIncoming.moveNext(), isTrue);
      final beforeMove = firstIncoming.current.body as Snapshot;
      final request = ActionRequest(
        clientActionId: 'survive-full-host-restart',
        baseVersion: beforeMove.stateVersion,
        action: [1],
      );
      await firstPeer.send(Envelope(
        protocolMajor: 1,
        sequence: 2,
        acknowledgement: firstIncoming.current.sequence,
        body: request,
      ));

      expect(await firstIncoming.moveNext(), isTrue);
      final firstReceipt = firstIncoming.current.body as ActionResult;
      expect(firstReceipt.accepted, isTrue);
      expect(await firstIncoming.moveNext(), isTrue);
      expect(firstIncoming.current.body, isA<EventBatch>());
      expect(await firstIncoming.moveNext(), isTrue);
      expect(
        utf8.decode((firstIncoming.current.body as Snapshot).publicView),
        'public:1',
      );
      expect(firstHost.session.state, 1);

      // These are the three pieces written together by the encrypted host
      // checkpoint: authoritative game state, pairing registry and receipts.
      final gameSnapshot = firstHost.session.createSnapshot(
        encodeState: (state) => {'value': state},
      );
      final pairingSnapshot = firstHost.pairingAuthority.exportSnapshot();
      final receiptSnapshot =
          firstHost.hub.exportActionDeduplicationSnapshot();
      await firstIncoming.cancel();
      await firstPeer.close();
      await firstHost.close();

      final restoredGame =
          AuthoritativeGameSession<int, _Action, int, String>.restoreFromSnapshot(
        snapshot: gameSnapshot,
        definition: _Game(),
        decodeState: (state) => state['value']! as int,
      );
      final restoredAuthority = PairingAuthority.restoreSnapshot(
        snapshot: pairingSnapshot,
        nowEpochMs: 108,
        randomBytes: _deterministicRandom(),
      );
      restoredHost =
          await ProtocolTableHost.bind<int, _Action, int, String>(
        session: restoredGame,
        encoder: _encoder(),
        decodeAction: (bytes) {
          if (bytes.length != 1 || bytes.single != 1) {
            throw const FormatException('Invalid action bytes.');
          }
          return _Action.increment;
        },
        nowEpochMs: () => 109,
        randomBytes: _deterministicRandom(),
        restoredPairingAuthority: restoredAuthority,
        restoredActionDeduplicationSnapshot: receiptSnapshot,
        address: InternetAddress.loopbackIPv4,
        requireTls: false,
      );

      final resumedTransport = await WebSocketClient.connect(
        Uri(
          scheme: 'ws',
          host: InternetAddress.loopbackIPv4.address,
          port: restoredHost.port,
          path: '/ws',
        ),
      );
      resumedPeer = ProtocolPeer(resumedTransport);
      resumedIncoming = StreamIterator<Envelope>(resumedPeer.messages);
      expect(await resumedIncoming.moveNext(), isTrue);
      expect(resumedIncoming.current.body, isA<Challenge>());
      await resumedPeer.send(Envelope(
        protocolMajor: 1,
        sequence: 1,
        acknowledgement: resumedIncoming.current.sequence,
        body: Hello(
          clientVersion: '0.1.0',
          minProtocolMajor: 1,
          maxProtocolMajor: 1,
          sessionToken: firstWelcome.sessionToken,
        ),
      ));

      expect(await resumedIncoming.moveNext(), isTrue);
      final resumedWelcome = resumedIncoming.current.body as Welcome;
      expect(resumedWelcome.sessionId, firstWelcome.sessionId);
      expect(resumedWelcome.seatId, firstWelcome.seatId);
      expect(
        resumedWelcome.sessionToken,
        isNot(equals(firstWelcome.sessionToken)),
      );
      expect(await resumedIncoming.moveNext(), isTrue);
      final recoveredSnapshot = resumedIncoming.current.body as Snapshot;
      expect(
        utf8.decode(recoveredSnapshot.publicView),
        'public:1',
      );

      await resumedPeer.send(Envelope(
        protocolMajor: 1,
        sequence: 2,
        acknowledgement: resumedIncoming.current.sequence,
        body: request,
      ));
      expect(await resumedIncoming.moveNext(), isTrue);
      final replayReceipt = resumedIncoming.current.body as ActionResult;
      expect(replayReceipt.accepted, isTrue);
      expect(replayReceipt.clientActionId, firstReceipt.clientActionId);
      expect(replayReceipt.stateVersion, firstReceipt.stateVersion);
      expect(await resumedIncoming.moveNext(), isTrue);
      expect(
        utf8.decode((resumedIncoming.current.body as Snapshot).publicView),
        'public:1',
      );
      expect(restoredGame.state, 1);
      expect(restoredGame.stateVersion, firstReceipt.stateVersion);
    } finally {
      await firstIncoming.cancel();
      await resumedIncoming?.cancel();
      await firstPeer.close();
      await resumedPeer?.close();
      await firstHost.close();
      await restoredHost?.close();
    }
  });

  test('TLS host restart preserves pinned identity and phone resume', () async {
    final certificate = await File('test/fixtures/localhost-cert.pem').readAsBytes();
    final privateKey = await File('test/fixtures/localhost-key.pem').readAsBytes();
    final certificatePem = utf8.decode(certificate);
    final fingerprint = sha256.convert(
      base64.decode(
        base64.normalize(
          RegExp(r'-----BEGIN CERTIFICATE-----([\\s\\S]+?)-----END CERTIFICATE-----')
              .firstMatch(certificatePem)!
              .group(1)!
              .replaceAll(RegExp(r'\\s'), ''),
        ),
      ),
    ).toString();
    final serverContext = SecurityContext()
      ..useCertificateChainBytes(certificate)
      ..usePrivateKeyBytes(privateKey);
    final session = _game();
    final firstHost = await ProtocolTableHost.bind<int, _Action, int, String>(
      session: session,
      encoder: _encoder(),
      decodeAction: (_) => _Action.increment,
      nowEpochMs: () => 105,
      randomBytes: _deterministicRandom(),
      address: InternetAddress.loopbackIPv4,
      securityContext: serverContext,
    );
    final invite = firstHost.invitePlayer(
      playerId: 'player-a',
      nowEpochMs: 105,
    );
    final uri = Uri(
      scheme: 'wss',
      host: 'localhost',
      port: firstHost.port,
      path: '/ws',
    );
    CertificateValidator pin(String expected) => (certificate) =>
        sha256.convert(certificate.der).toString() == expected;

    final firstTransport = await WebSocketClient.connect(
      uri,
      certificateValidator: pin(fingerprint),
    );
    final firstPeer = ProtocolPeer(firstTransport);
    final firstIncoming = StreamIterator<Envelope>(firstPeer.messages);
    ProtocolTableHost<int, _Action, int, String>? restoredHost;
    ProtocolPeer? resumedPeer;
    StreamIterator<Envelope>? resumedIncoming;
    try {
      expect(firstTransport.isSecure, isTrue);
      expect(await firstIncoming.moveNext(), isTrue);
      final challenge = firstIncoming.current.body as Challenge;
      await firstPeer.send(Envelope(
        protocolMajor: 1,
        sequence: 1,
        acknowledgement: firstIncoming.current.sequence,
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
      expect(await firstIncoming.moveNext(), isTrue);
      final firstWelcome = firstIncoming.current.body as Welcome;
      final pairingSnapshot = firstHost.pairingAuthority.exportSnapshot();
      await firstIncoming.cancel();
      await firstPeer.close();
      await firstHost.close();

      final restoredAuthority = PairingAuthority.restoreSnapshot(
        snapshot: pairingSnapshot,
        nowEpochMs: 108,
        randomBytes: _deterministicRandom(),
      );
      restoredHost = await ProtocolTableHost.bind<int, _Action, int, String>(
        session: session,
        encoder: _encoder(),
        decodeAction: (_) => _Action.increment,
        nowEpochMs: () => 109,
        randomBytes: _deterministicRandom(),
        restoredPairingAuthority: restoredAuthority,
        address: InternetAddress.loopbackIPv4,
        securityContext: SecurityContext()
          ..useCertificateChainBytes(certificate)
          ..usePrivateKeyBytes(privateKey),
      );
      expect(restoredHost.isSecure, isTrue);

      final resumedTransport = await WebSocketClient.connect(
        Uri(
          scheme: 'wss',
          host: 'localhost',
          port: restoredHost.port,
          path: '/ws',
        ),
        certificateValidator: pin(fingerprint),
      );
      resumedPeer = ProtocolPeer(resumedTransport);
      resumedIncoming = StreamIterator<Envelope>(resumedPeer.messages);
      expect(await resumedIncoming.moveNext(), isTrue);
      await resumedPeer.send(Envelope(
        protocolMajor: 1,
        sequence: 1,
        acknowledgement: resumedIncoming.current.sequence,
        body: Hello(
          clientVersion: '0.1.0',
          minProtocolMajor: 1,
          maxProtocolMajor: 1,
          sessionToken: firstWelcome.sessionToken,
        ),
      ));
      expect(await resumedIncoming.moveNext(), isTrue);
      final resumedWelcome = resumedIncoming.current.body as Welcome;
      expect(resumedWelcome.sessionId, firstWelcome.sessionId);
      expect(resumedWelcome.seatId, firstWelcome.seatId);
      expect(resumedWelcome.sessionToken, isNot(firstWelcome.sessionToken));

      await expectLater(
        WebSocketClient.connect(
          Uri(
            scheme: 'wss',
            host: 'localhost',
            port: restoredHost.port,
            path: '/ws',
          ),
          certificateValidator: pin('0' * 64),
        ),
        throwsA(anything),
      );
    } finally {
      await firstIncoming.cancel();
      await resumedIncoming?.cancel();
      await firstPeer.close();
      await resumedPeer?.close();
      await firstHost.close();
      await restoredHost?.close();
    }
  });

  test('host requires TLS unless development mode is explicitly enabled',
      () async {
    await expectLater(
      ProtocolTableHost.bind<int, _Action, int, String>(
        session: _game(),
        encoder: _encoder(),
        decodeAction: (_) => _Action.increment,
        nowEpochMs: () => 105,
        address: InternetAddress.loopbackIPv4,
      ),
      throwsArgumentError,
    );
  });
}
