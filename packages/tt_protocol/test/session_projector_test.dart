import 'dart:convert';
import 'dart:typed_data';

import 'package:test/test.dart';
import 'package:tt_engine/tt_engine.dart';
import 'package:tt_protocol/tt_protocol.dart';

enum _Action { increment }

class _ProjectionGame
    implements GameDefinition<int, _Action, Map<String, int>, String> {
  @override
  GameInfo get info => const GameInfo(
        id: 'projection',
        name: 'Projection Test',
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
          payload: 'cards-fall',
          audience: BoardAudience(),
        ),
        GameEvent<Object?>(
          type: 'private-a',
          payload: 'secret-a',
          audience: SeatsAudience(['seat-a']),
        ),
        GameEvent<Object?>(
          type: 'private-b',
          payload: 'secret-b',
          audience: SeatsAudience(['seat-b']),
        ),
      ]);

  @override
  Map<String, int> publicView(int state) => {'score': state};

  @override
  String privateView(int state, SeatId seat) => 'hand-$seat-$state';

  @override
  Outcome? outcome(int state) => null;
}

TableSession _readyLobby() {
  var lobby = TableSession(
    id: 'projection-table',
    gameId: 'projection',
    hostPlayerId: 'player-a',
    config: GameConfig(),
    seats: const [
      SessionSeat(
        id: 'seat-a',
        playerId: 'player-a',
        displayName: 'Player A',
      ),
    ],
    createdAtEpochMs: 100,
    updatedAtEpochMs: 100,
  );
  lobby = lobby.join(
    seat: const SessionSeat(
      id: 'seat-b',
      playerId: 'player-b',
      displayName: 'Player B',
    ),
    maxPlayers: 4,
    nowEpochMs: 101,
  );
  lobby = lobby.setReady(
    playerId: 'player-a',
    isReady: true,
    nowEpochMs: 102,
  );
  lobby = lobby.setReady(
    playerId: 'player-b',
    isReady: true,
    nowEpochMs: 103,
  );
  return lobby;
}

AuthoritativeGameSession<int, _Action, intMap, String> _unused() =>
    throw StateError('unused');

typedef intMap = Map<String, int>;

AuthoritativeGameSession<int, _Action, Map<String, int>, String> _game() =>
    AuthoritativeGameSession<int, _Action, Map<String, int>, String>.start(
      lobby: _readyLobby(),
      definition: _ProjectionGame(),
      seed: 1,
      nowEpochMs: 104,
    );

ProtocolSessionProjector<int, _Action, Map<String, int>, String>
    _projector(AuthoritativeGameSession<int, _Action, Map<String, int>, String> game) {
  return ProtocolSessionProjector(
    session: game,
    encoder: ProtocolViewEncoder(
      publicView: (value) => Uint8List.fromList(
        utf8.encode('score=\${value['score']}'),
      ),
      privateView: (value) => Uint8List.fromList(utf8.encode(value)),
      legalAction: (value) => Uint8List.fromList(utf8.encode(value.name)),
      stage: (value) {
        if (value is SequentialStage) {
          return Uint8List.fromList(utf8.encode('sequential:\${value.seat}'));
        }
        return Uint8List.fromList(utf8.encode('other-stage'));
      },
      event: (value) => Uint8List.fromList(
        utf8.encode('\${value.type}:\${value.payload}'),
      ),
    ),
  );
}

void main() {
  test('board snapshot contains only public view, stage and no private actions', () {
    final game = _game();
    final snapshot = _projector(game).snapshotForBoard();

    expect(utf8.decode(snapshot.publicView), 'score=0');
    expect(snapshot.privateView, isEmpty);
    expect(snapshot.legalActions, isEmpty);
    expect(utf8.decode(snapshot.stage), 'sequential:seat-a');
    expect(snapshot.stateVersion, game.stateVersion);
  });

  test('player snapshot includes only that seat private view and legal actions', () {
    final game = _game();
    final projector = _projector(game);
    final playerA = projector.snapshotForPlayer('player-a');
    final playerB = projector.snapshotForPlayer('player-b');

    expect(utf8.decode(playerA.privateView), 'hand-seat-a-0');
    expect(playerA.legalActions.map(utf8.decode), ['increment']);
    expect(utf8.decode(playerB.privateView), 'hand-seat-b-0');
    expect(playerB.legalActions, isEmpty);
    expect(playerA.publicView, playerB.publicView);
    expect(
      () => projector.snapshotForPlayer('stranger'),
      throwsArgumentError,
    );
  });

  test('controller and board event batches filter audiences before encoding', () {
    final game = _game();
    final projector = _projector(game);
    final events = (_ProjectionGame().apply(
      0,
      'seat-a',
      _Action.increment,
      SeededRng(3),
    ) as Applied<int>).events;

    final controllerEvents = projector.eventBatchForSeat(
      seatId: 'seat-a',
      events: events,
    );
    final otherControllerEvents = projector.eventBatchForSeat(
      seatId: 'seat-b',
      events: events,
    );
    final boardEvents = projector.eventBatchForBoard(events);

    expect(
      controllerEvents.events.map(utf8.decode),
      ['score:1', 'private-a:secret-a'],
    );
    expect(
      otherControllerEvents.events.map(utf8.decode),
      ['score:1', 'private-b:secret-b'],
    );
    expect(
      boardEvents.events.map(utf8.decode),
      ['score:1', 'board-animation:cards-fall'],
    );
    expect(controllerEvents.stateVersion, game.stateVersion);
    expect(boardEvents.stateVersion, game.stateVersion);
  });
}
