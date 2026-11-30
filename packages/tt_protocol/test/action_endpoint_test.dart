import 'dart:async';
import 'dart:typed_data';

import 'package:test/test.dart';
import 'package:tt_engine/tt_engine.dart';
import 'package:tt_protocol/tt_protocol.dart';
import 'package:tt_transport/tt_transport.dart';

class _MemoryTransport implements TransportConnection {
  _MemoryTransport._();

  static ({
    _MemoryTransport client,
    _MemoryTransport server,
  }) pair() {
    final client = _MemoryTransport._();
    final server = _MemoryTransport._();
    client._other = server;
    server._other = client;
    return (client: client, server: server);
  }

  late final _MemoryTransport _other;
  final StreamController<Uint8List> _messages =
      StreamController<Uint8List>();
  bool _open = true;

  @override
  Stream<Uint8List> get messages => _messages.stream;

  @override
  bool get isOpen => _open;

  @override
  bool get isSecure => false;

  @override
  Future<void> send(Uint8List message) async {
    if (!_open || !_other._open) {
      throw StateError('Transport pair is closed.');
    }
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

class _TinyGame implements GameDefinition<int, _Action, int, String> {
  @override
  GameInfo get info => const GameInfo(
        id: 'tiny',
        name: 'Tiny Game',
        version: 1,
        minPlayers: 2,
        maxPlayers: 4,
      );

  @override
  int setup(GameConfig config, List<SeatId> seats, GameRng rng) => 0;

  @override
  Stage stage(int state) => const SequentialStage('host-seat');

  @override
  List<_Action> legalActions(int state, SeatId seat) =>
      seat == 'host-seat' ? const [_Action.increment] : const [];

  @override
  Transition<int> apply(
    int state,
    SeatId seat,
    _Action action,
    GameRng rng,
  ) =>
      Applied(state + 1);

  @override
  int publicView(int state) => state;

  @override
  String privateView(int state, SeatId seat) => '$seat:$state';

  @override
  Outcome? outcome(int state) => null;
}

TableSession _readyLobby() {
  var lobby = TableSession(
    id: 'table-1',
    gameId: 'tiny',
    hostPlayerId: 'player-host',
    config: GameConfig(),
    seats: const [
      SessionSeat(
        id: 'host-seat',
        playerId: 'player-host',
        displayName: 'Host',
      ),
    ],
    createdAtEpochMs: 100,
    updatedAtEpochMs: 100,
  );
  lobby = lobby.join(
    seat: const SessionSeat(
      id: 'guest-seat',
      playerId: 'player-guest',
      displayName: 'Guest',
    ),
    maxPlayers: 4,
    nowEpochMs: 101,
  );
  lobby = lobby.setReady(
    playerId: 'player-host',
    isReady: true,
    nowEpochMs: 102,
  );
  lobby = lobby.setReady(
    playerId: 'player-guest',
    isReady: true,
    nowEpochMs: 103,
  );
  return lobby;
}

void main() {
  test('routes actions through the authoritative session and returns receipts',
      () async {
    final game = AuthoritativeGameSession<int, _Action, int, String>.start(
      lobby: _readyLobby(),
      definition: _TinyGame(),
      seed: 7,
      nowEpochMs: 104,
    );
    final transports = _MemoryTransport.pair();
    final client = ProtocolPeer(transports.client);
    final server = ProtocolPeer(transports.server);
    final endpoint = AuthoritativeActionEndpoint<int, _Action, int, String>(
      peer: server,
      session: game,
      playerId: 'player-host',
      decodeAction: (bytes) {
        if (bytes.length != 1 || bytes.single != 1) {
          throw const FormatException('Unknown action payload.');
        }
        return _Action.increment;
      },
      nowEpochMs: () => 105,
    )..start();

    StreamSubscription<Envelope>? replySubscription;
    try {
      final initialVersion = game.stateVersion;
      final acceptedReply = Completer<ActionResult>();
      final staleReply = Completer<ActionResult>();
      replySubscription = client.messages.listen((message) {
        final body = message.body;
        if (body is ActionResult) {
          if (!acceptedReply.isCompleted) {
            acceptedReply.complete(body);
          } else if (!staleReply.isCompleted) {
            staleReply.complete(body);
          }
        }
      });
      await client.send(Envelope(
        protocolMajor: 1,
        sequence: 1,
        acknowledgement: 0,
        body: ActionRequest(
          clientActionId: 'increment-1',
          baseVersion: initialVersion,
          action: Uint8List.fromList([1]),
        ),
      ));

      final success = await acceptedReply.future.timeout(
        const Duration(seconds: 3),
      );
      expect(success.clientActionId, 'increment-1');
      expect(success.accepted, isTrue);
      expect(success.stateVersion, initialVersion + 1);
      expect(game.state, 1);

      await client.send(Envelope(
        protocolMajor: 1,
        sequence: 2,
        acknowledgement: 1,
        body: ActionRequest(
          clientActionId: 'increment-stale',
          baseVersion: initialVersion,
          action: Uint8List.fromList([1]),
        ),
      ));

      final rejected = await staleReply.future.timeout(
        const Duration(seconds: 3),
      );
      expect(rejected.accepted, isFalse);
      expect(rejected.reasonCode, RejectReason.staleVersion.name);
      expect(game.state, 1);
    } finally {
      await endpoint.close();
      await replySubscription?.cancel();
      await client.close();
      await server.close();
    }
  });

  test('converts malformed game action bytes into a protocol rejection',
      () async {
    final game = AuthoritativeGameSession<int, _Action, int, String>.start(
      lobby: _readyLobby(),
      definition: _TinyGame(),
      seed: 7,
      nowEpochMs: 104,
    );
    final transports = _MemoryTransport.pair();
    final client = ProtocolPeer(transports.client);
    final server = ProtocolPeer(transports.server);
    final endpoint = AuthoritativeActionEndpoint<int, _Action, int, String>(
      peer: server,
      session: game,
      playerId: 'player-host',
      decodeAction: (_) => throw const FormatException('bad bytes'),
      nowEpochMs: () => 105,
    )..start();

    try {
      final reply = client.messages
          .where((message) => message.body is ActionResult)
          .map((message) => message.body as ActionResult)
          .first;
      await client.send(Envelope(
        protocolMajor: 1,
        sequence: 1,
        acknowledgement: 0,
        body: ActionRequest(
          clientActionId: 'bad-action',
          baseVersion: game.stateVersion,
          action: [255],
        ),
      ));
      final result = await reply.timeout(const Duration(seconds: 3));

      expect(result.accepted, isFalse);
      expect(result.reasonCode, 'invalidActionPayload');
      expect(game.state, 0);
      expect(game.stateVersion, 4);
    } finally {
      await endpoint.close();
      await client.close();
      await server.close();
    }
  });
}
