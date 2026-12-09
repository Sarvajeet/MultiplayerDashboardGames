import 'package:test/test.dart';
import 'package:tt_engine/tt_engine.dart';

enum _Action { increment }

class _TinyGame implements GameDefinition<int, _Action, int, String> {
  @override
  GameInfo get info => const GameInfo(
        id: 'tiny',
        name: 'Tiny Test Game',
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
  ) {
    if (seat != 'host-seat') return const Rejected(RejectReason.notYourTurn);
    return Applied(state + 1, [
      GameEvent<Object?>(
        type: 'public',
        payload: state + 1,
        audience: const PublicAudience(),
      ),
      GameEvent<Object?>(
        type: 'board',
        payload: 'board animation',
        audience: const BoardAudience(),
      ),
      GameEvent<Object?>(
        type: 'private',
        payload: 'private hint',
        audience: SeatsAudience(['host-seat']),
      ),
    ]);
  }

  @override
  int publicView(int state) => state;

  @override
  String privateView(int state, SeatId seat) => '$seat:$state';

  @override
  Outcome? outcome(int state) =>
      state >= 2 ? Outcome(winners: const ['host-seat']) : null;
}

class _OtherTinyGame extends _TinyGame {
  @override
  GameInfo get info => const GameInfo(
        id: 'other-tiny',
        name: 'Other Tiny Test Game',
        version: 1,
        minPlayers: 2,
        maxPlayers: 4,
      );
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
  group('TableSession lobby', () {
    test('joins seats and starts only when all players are ready', () {
      final lobby = _readyLobby();
      expect(lobby.seats, hasLength(2));
      expect(lobby.version, 3);

      final playing = lobby.start(
        playerId: 'player-host',
        minPlayers: 2,
        maxPlayers: 4,
        nowEpochMs: 104,
      );

      expect(playing.status, TableSessionStatus.playing);
      expect(playing.version, 4);
      expect(
        () => lobby.start(
          playerId: 'player-guest',
          minPlayers: 2,
          maxPlayers: 4,
          nowEpochMs: 104,
        ),
        throwsStateError,
      );
    });

    test('rejects non-host starts and disconnected or unready players', () {
      final lobby = _readyLobby().setConnectionStatus(
        playerId: 'player-guest',
        connectionStatus: PlayerConnectionStatus.disconnected,
        nowEpochMs: 104,
      );

      expect(
        () => lobby.start(
          playerId: 'player-host',
          minPlayers: 2,
          maxPlayers: 4,
          nowEpochMs: 105,
        ),
        throwsStateError,
      );
    });

    test('rejects duplicate players and out-of-order timestamps', () {
      final lobby = _readyLobby();

      expect(
        () => lobby.join(
          seat: const SessionSeat(
            id: 'another-seat',
            playerId: 'player-guest',
            displayName: 'Duplicate',
          ),
          maxPlayers: 4,
          nowEpochMs: 104,
        ),
        throwsStateError,
      );
      expect(
        () => lobby.setReady(
          playerId: 'player-host',
          isReady: false,
          nowEpochMs: 99,
        ),
        throwsArgumentError,
      );
    });
  });

  group('AuthoritativeGameSession', () {
    test('authenticates players and rejects stale action versions', () {
      final game = AuthoritativeGameSession<int, _Action, int, String>.start(
        lobby: _readyLobby(),
        definition: _TinyGame(),
        seed: 77,
        nowEpochMs: 104,
      );
      final initialVersion = game.stateVersion;

      final unknownPlayer = game.submitAction(
        playerId: 'stranger',
        expectedVersion: initialVersion,
        action: _Action.increment,
        nowEpochMs: 105,
      );
      expect(unknownPlayer.accepted, isFalse);
      expect(unknownPlayer.reason, RejectReason.invalidSeat);
      expect(game.stateVersion, initialVersion);

      final wrongTurn = game.submitAction(
        playerId: 'player-guest',
        expectedVersion: initialVersion,
        action: _Action.increment,
        nowEpochMs: 105,
      );
      expect(wrongTurn.accepted, isFalse);
      expect(wrongTurn.reason, RejectReason.notYourTurn);
      expect(game.stateVersion, initialVersion);

      final accepted = game.submitAction(
        playerId: 'player-host',
        expectedVersion: initialVersion,
        action: _Action.increment,
        nowEpochMs: 105,
      );
      expect(accepted.accepted, isTrue);
      expect(accepted.stateVersion, initialVersion + 1);
      expect(game.state, 1);

      final stale = game.submitAction(
        playerId: 'player-host',
        expectedVersion: initialVersion,
        action: _Action.increment,
        nowEpochMs: 106,
      );
      expect(stale.accepted, isFalse);
      expect(stale.reason, RejectReason.staleVersion);
      expect(game.state, 1);
    });

    test('moves a completed game to finished status', () {
      final game = AuthoritativeGameSession<int, _Action, int, String>.start(
        lobby: _readyLobby(),
        definition: _TinyGame(),
        seed: 8,
        nowEpochMs: 104,
      );

      for (var i = 0; i < 2; i++) {
        final receipt = game.submitAction(
          playerId: 'player-host',
          expectedVersion: game.stateVersion,
          action: _Action.increment,
          nowEpochMs: 105 + i,
        );
        expect(receipt.accepted, isTrue);
      }

      expect(game.status, TableSessionStatus.finished);
      final closed = game.submitAction(
        playerId: 'player-host',
        expectedVersion: game.stateVersion,
        action: _Action.increment,
        nowEpochMs: 107,
      );
      expect(closed.accepted, isFalse);
      expect(closed.reason, RejectReason.stageClosed);
    });


    test('blocks actions from disconnected seats until they reconnect', () {
      final game = AuthoritativeGameSession<int, _Action, int, String>.start(
        lobby: _readyLobby(),
        definition: _TinyGame(),
        seed: 9,
        nowEpochMs: 104,
      );
      game.table = game.table.setConnectionStatus(
        playerId: 'player-host',
        connectionStatus: PlayerConnectionStatus.disconnected,
        nowEpochMs: 105,
      );
      final disconnectedVersion = game.stateVersion;

      final blocked = game.submitAction(
        playerId: 'player-host',
        expectedVersion: disconnectedVersion,
        action: _Action.increment,
        nowEpochMs: 105,
      );
      expect(blocked.accepted, isFalse);
      expect(blocked.reason, RejectReason.invalidSeat);
      expect(game.stateVersion, disconnectedVersion);

      game.table = game.table.setConnectionStatus(
        playerId: 'player-host',
        connectionStatus: PlayerConnectionStatus.connected,
        nowEpochMs: 106,
      );
      final resumed = game.submitAction(
        playerId: 'player-host',
        expectedVersion: game.stateVersion,
        action: _Action.increment,
        nowEpochMs: 107,
      );
      expect(resumed.accepted, isTrue);
    });

    test('routes public, board and seat-private events separately', () {
      final events = <GameEvent<Object?>>[
        const GameEvent<Object?>(
          type: 'public',
          payload: null,
          audience: PublicAudience(),
        ),
        const GameEvent<Object?>(
          type: 'board',
          payload: null,
          audience: BoardAudience(),
        ),
        GameEvent<Object?>(
          type: 'seat-a',
          payload: null,
          audience: SeatsAudience(['a']),
        ),
        GameEvent<Object?>(
          type: 'seat-b',
          payload: null,
          audience: SeatsAudience(['b']),
        ),
      ];

      expect(
        eventsForSeat(events, 'a').map((event) => event.type),
        ['public', 'seat-a'],
      );
      expect(
        eventsForSeat(events, 'b').map((event) => event.type),
        ['public', 'seat-b'],
      );
      expect(
        eventsForBoard(events).map((event) => event.type),
        ['public', 'board'],
      );
    });

    test('exposes a private view only for a seated identity', () {
      final game = AuthoritativeGameSession<int, _Action, int, String>.start(
        lobby: _readyLobby(),
        definition: _TinyGame(),
        seed: 8,
        nowEpochMs: 104,
      );

      expect(game.privateViewFor('host-seat'), 'host-seat:0');
      expect(() => game.privateViewFor('unknown'), throwsArgumentError);
    });

    test('starts a fresh round in the same table with a higher state version', () {
      final game = AuthoritativeGameSession<int, _Action, int, String>.start(
        lobby: _readyLobby(),
        definition: _TinyGame(),
        seed: 81,
        nowEpochMs: 104,
      );

      for (var i = 0; i < 2; i++) {
        final receipt = game.submitAction(
          playerId: 'player-host',
          expectedVersion: game.stateVersion,
          action: _Action.increment,
          nowEpochMs: 105 + i,
        );
        expect(receipt.accepted, isTrue);
      }
      expect(game.status, TableSessionStatus.finished);
      final finishedVersion = game.stateVersion;
      final tableId = game.table.id;

      game.startNextRound(
        playerId: 'player-host',
        nextDefinition: _TinyGame(),
        nowEpochMs: 107,
      );

      expect(game.table.id, tableId);
      expect(game.status, TableSessionStatus.playing);
      expect(game.state, 0);
      expect(game.stateVersion, finishedVersion + 1);
      expect(game.privateViewFor('guest-seat'), 'guest-seat:0');
      final nextAction = game.submitAction(
        playerId: 'player-host',
        expectedVersion: game.stateVersion,
        action: _Action.increment,
        nowEpochMs: 108,
      );
      expect(nextAction.accepted, isTrue);
    });

    test('only the ready connected host can restart a round', () {
      final game = AuthoritativeGameSession<int, _Action, int, String>.start(
        lobby: _readyLobby(),
        definition: _TinyGame(),
        seed: 82,
        nowEpochMs: 104,
      );
      for (var i = 0; i < 2; i++) {
        game.submitAction(
          playerId: 'player-host',
          expectedVersion: game.stateVersion,
          action: _Action.increment,
          nowEpochMs: 105 + i,
        );
      }

      expect(
        () => game.startNextRound(
          playerId: 'player-guest',
          nextDefinition: _TinyGame(),
          nowEpochMs: 107,
        ),
        throwsStateError,
      );
      expect(
        () => game.startNextRound(
          playerId: 'player-host',
          nextDefinition: _OtherTinyGame(),
          nowEpochMs: 107,
        ),
        throwsArgumentError,
      );
    });

    test('checkpoints and restores state, table metadata and RNG position', () {
      final game = AuthoritativeGameSession<int, _Action, int, String>.start(
        lobby: _readyLobby(),
        definition: _TinyGame(),
        seed: 991,
        nowEpochMs: 104,
      );
      final first = game.submitAction(
        playerId: 'player-host',
        expectedVersion: game.stateVersion,
        action: _Action.increment,
        nowEpochMs: 105,
      );
      expect(first.accepted, isTrue);

      final snapshot = game.createSnapshot(
        encodeState: (state) => {'counter': state},
        metadata: {'matchRoundsPlayed': 2},
      );
      final restored = AuthoritativeGameSession<int, _Action, int, String>
          .restoreFromSnapshot(
        snapshot: snapshot,
        definition: _TinyGame(),
        decodeState: (state) => state['counter']! as int,
      );

      expect(restored.table.id, game.table.id);
      expect(restored.table.version, game.table.version);
      expect(restored.table.seats.map((seat) => seat.playerId),
          game.table.seats.map((seat) => seat.playerId));
      expect(restored.state, game.state);
      expect(restored.status, game.status);
      expect(snapshot['metadata'], {'matchRoundsPlayed': 2});

      final originalNext = game.submitAction(
        playerId: 'player-host',
        expectedVersion: game.stateVersion,
        action: _Action.increment,
        nowEpochMs: 106,
      );
      final restoredNext = restored.submitAction(
        playerId: 'player-host',
        expectedVersion: restored.stateVersion,
        action: _Action.increment,
        nowEpochMs: 106,
      );
      expect(restoredNext.accepted, isTrue);
      expect(originalNext.stateVersion, restoredNext.stateVersion);
      expect(restored.state, game.state);
      expect(
        restored.createSnapshot(encodeState: (state) => {'counter': state})['rng'],
        game.createSnapshot(encodeState: (state) => {'counter': state})['rng'],
      );
    });

    test('rejects snapshots from a different game version', () {
      final game = AuthoritativeGameSession<int, _Action, int, String>.start(
        lobby: _readyLobby(),
        definition: _TinyGame(),
        seed: 992,
        nowEpochMs: 104,
      );
      final snapshot = game.createSnapshot(
        encodeState: (state) => {'counter': state},
      );
      expect(
        () => AuthoritativeGameSession<int, _Action, int, String>
            .restoreFromSnapshot(
          snapshot: snapshot,
          definition: _OtherTinyGame(),
          decodeState: (state) => state['counter']! as int,
        ),
        throwsArgumentError,
      );
    });
  });
}
