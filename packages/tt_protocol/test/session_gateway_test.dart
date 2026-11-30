import 'dart:async';
import 'dart:convert';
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
        id: 'gateway',
        name: 'Gateway Test',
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
        GameEvent<Object?>(
          type: 'secret',
          payload: 'private-$seat',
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
    id: 'table',
    gameId: 'gateway',
    hostPlayerId: 'player-a',
    config: GameConfig(),
    seats: const [
      SessionSeat(id: 'seat-a', playerId: 'player-a', displayName: 'A'),
    ],
    createdAtEpochMs: 100,
    updatedAtEpochMs: 100,
  );
  lobby = lobby.join(
    seat: const SessionSeat(id: 'seat-b', playerId: 'player-b', displayName: 'B'),
    maxPlayers: 4,
    nowEpochMs: 101,
  );
  lobby = lobby.setReady(playerId: 'player-a', isReady: true, nowEpochMs: 102);
  lobby = lobby.setReady(playerId: 'player-b', isReady: true, nowEpochMs: 103);
  return lobby;
}

AuthoritativeGameSession<int, _Action, int, String> _game() =>
    AuthoritativeGameSession<int, _Action, int, String>.start(
      lobby: _lobby(),
      definition: _Game(),
      seed: 1,
      nowEpochMs: 104,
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

void main() {
  test('controller gateway returns receipt, filtered events and new snapshot',
      () async {
    final game = _game();
    final pair = _MemoryTransport.pair();
    final client = ProtocolPeer(pair.$1);
    final hostPeer = ProtocolPeer(pair.$2);
    final gateway = ProtocolSessionGateway<int, _Action, int, String>(
      peer: hostPeer,
      session: game,
      encoder: _encoder(),
      playerId: 'player-a',
      decodeAction: (bytes) {
        if (bytes.length != 1 || bytes.single != 1) {
          throw const FormatException('bad action');
        }
        return _Action.increment;
      },
      nowEpochMs: () => 105,
      nowMicros: () => 1234,
    );
    final incoming = StreamIterator<Envelope>(client.messages);

    try {
      await gateway.start();
      expect(await incoming.moveNext(), isTrue);
      final initial = incoming.current.body as Snapshot;
      expect(utf8.decode(initial.publicView), 'public:0');
      expect(utf8.decode(initial.privateView), 'hand-seat-a-0');

      await client.send(Envelope(
        protocolMajor: 1,
        sequence: 1,
        acknowledgement: 0,
        body: ActionRequest(
          clientActionId: 'move-1',
          baseVersion: game.stateVersion,
          action: [1],
        ),
      ));

      expect(await incoming.moveNext(), isTrue);
      final result = incoming.current.body as ActionResult;
      expect(result.accepted, isTrue);
      expect(result.stateVersion, 5);

      expect(await incoming.moveNext(), isTrue);
      final events = incoming.current.body as EventBatch;
      expect(events.events.map(utf8.decode), ['score:1', 'secret:private-seat-a']);

      expect(await incoming.moveNext(), isTrue);
      final updated = incoming.current.body as Snapshot;
      expect(utf8.decode(updated.publicView), 'public:1');
      expect(utf8.decode(updated.privateView), 'hand-seat-a-1');
      expect(game.state, 1);
    } finally {
      await incoming.cancel();
      await gateway.close();
      await client.close();
    }
  });

  test('board gateway never sends private hand data or accepts player actions',
      () async {
    final game = _game();
    final pair = _MemoryTransport.pair();
    final client = ProtocolPeer(pair.$1);
    final boardPeer = ProtocolPeer(pair.$2);
    final gateway = ProtocolSessionGateway<int, _Action, int, String>(
      peer: boardPeer,
      session: game,
      encoder: _encoder(),
      nowEpochMs: () => 105,
    );
    final incoming = StreamIterator<Envelope>(client.messages);

    try {
      await gateway.start();
      expect(await incoming.moveNext(), isTrue);
      final snapshot = incoming.current.body as Snapshot;
      expect(utf8.decode(snapshot.publicView), 'public:0');
      expect(snapshot.privateView, isEmpty);
      expect(snapshot.legalActions, isEmpty);

      await client.send(Envelope(
        protocolMajor: 1,
        sequence: 1,
        acknowledgement: 0,
        body: ActionRequest(
          clientActionId: 'not-allowed',
          baseVersion: game.stateVersion,
          action: [1],
        ),
      ));
      expect(await incoming.moveNext(), isTrue);
      final rejected = incoming.current.body as ActionResult;
      expect(rejected.accepted, isFalse);
      expect(rejected.reasonCode, RejectReason.invalidSeat.name);
      expect(game.state, 0);
    } finally {
      await incoming.cancel();
      await gateway.close();
      await client.close();
    }
  });

  test('controller gateway answers heartbeat requests', () async {
    final game = _game();
    final pair = _MemoryTransport.pair();
    final client = ProtocolPeer(pair.$1);
    final hostPeer = ProtocolPeer(pair.$2);
    final gateway = ProtocolSessionGateway<int, _Action, int, String>(
      peer: hostPeer,
      session: game,
      encoder: _encoder(),
      nowEpochMs: () => 105,
      nowMicros: () => 999,
    );
    final incoming = StreamIterator<Envelope>(client.messages);

    try {
      await gateway.start();
      expect(await incoming.moveNext(), isTrue);
      await client.send(Envelope(
        protocolMajor: 1,
        sequence: 9,
        acknowledgement: 0,
        body: Ping(500),
      ));

      expect(await incoming.moveNext(), isTrue);
      final pong = incoming.current.body as Pong;
      expect(pong.clientTimestampMicros, 500);
      expect(pong.hostTimestampMicros, 999);
      expect(incoming.current.acknowledgement, 9);
    } finally {
      await incoming.cancel();
      await gateway.close();
      await client.close();
    }
  });
}
