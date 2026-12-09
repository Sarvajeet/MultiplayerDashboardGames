import 'game_contract.dart';
import 'models.dart';
import 'rng.dart';
import 'table_session_snapshot.dart';

enum TableSessionStatus { lobby, playing, finished, closed }

enum PlayerConnectionStatus { connected, disconnected }

/// A player occupying one stable seat in a table session.
final class SessionSeat {
  const SessionSeat({
    required this.id,
    required this.playerId,
    required this.displayName,
    this.isReady = false,
    this.connectionStatus = PlayerConnectionStatus.connected,
  });

  final SeatId id;
  final String playerId;
  final String displayName;
  final bool isReady;
  final PlayerConnectionStatus connectionStatus;

  SessionSeat copyWith({
    String? displayName,
    bool? isReady,
    PlayerConnectionStatus? connectionStatus,
  }) =>
      SessionSeat(
        id: id,
        playerId: playerId,
        displayName: displayName ?? this.displayName,
        isReady: isReady ?? this.isReady,
        connectionStatus: connectionStatus ?? this.connectionStatus,
      );
}

/// Game-agnostic lobby and table metadata.
///
/// Time is always supplied by the caller. This keeps the engine deterministic
/// and lets a host/server own clock and timeout policy.
final class TableSession {
  TableSession({
    required this.id,
    required this.gameId,
    required this.hostPlayerId,
    required this.config,
    required Iterable<SessionSeat> seats,
    required this.createdAtEpochMs,
    required this.updatedAtEpochMs,
    this.version = 0,
    this.status = TableSessionStatus.lobby,
  }) : seats = List.unmodifiable(seats) {
    if (id.isEmpty || gameId.isEmpty || hostPlayerId.isEmpty) {
      throw ArgumentError('Session, game and host identifiers must be non-empty.');
    }
    if (version < 0 || createdAtEpochMs < 0 ||
        updatedAtEpochMs < createdAtEpochMs) {
      throw ArgumentError('Invalid session version or timestamps.');
    }
    final seatIds = <SeatId>{};
    final playerIds = <String>{};
    for (final seat in this.seats) {
      if (seat.id.isEmpty || seat.playerId.isEmpty ||
          seat.displayName.trim().isEmpty) {
        throw ArgumentError('Seat identifiers and display names must be non-empty.');
      }
      if (!seatIds.add(seat.id) || !playerIds.add(seat.playerId)) {
        throw ArgumentError('Seat ids and player ids must be unique.');
      }
    }
    if (this.seats.isNotEmpty &&
        !this.seats.any((seat) => seat.playerId == hostPlayerId)) {
      throw ArgumentError('The host must occupy a seat in a non-empty session.');
    }
  }

  final String id;
  final String gameId;
  final String hostPlayerId;
  final GameConfig config;
  final List<SessionSeat> seats;
  final int createdAtEpochMs;
  final int updatedAtEpochMs;
  final int version;
  final TableSessionStatus status;

  SessionSeat? seatForPlayer(String playerId) {
    for (final seat in seats) {
      if (seat.playerId == playerId) return seat;
    }
    return null;
  }

  TableSession join({
    required SessionSeat seat,
    required int maxPlayers,
    required int nowEpochMs,
  }) {
    _requireStatus(TableSessionStatus.lobby);
    _validateTime(nowEpochMs);
    if (maxPlayers < 1 || seats.length >= maxPlayers) {
      throw StateError('The table is full.');
    }
    if (seat.id.isEmpty || seat.playerId.isEmpty ||
        seat.displayName.trim().isEmpty) {
      throw ArgumentError('Seat identifiers and display names must be non-empty.');
    }
    if (seats.any((existing) =>
        existing.id == seat.id || existing.playerId == seat.playerId)) {
      throw StateError('Seat or player is already part of this session.');
    }
    if (seats.isEmpty && seat.playerId != hostPlayerId) {
      throw StateError('The host must join before other players.');
    }
    return _copy(
      seats: [...seats, seat],
      nowEpochMs: nowEpochMs,
    );
  }

  TableSession setReady({
    required String playerId,
    required bool isReady,
    required int nowEpochMs,
  }) {
    _requireStatus(TableSessionStatus.lobby);
    _validateTime(nowEpochMs);
    final index = seats.indexWhere((seat) => seat.playerId == playerId);
    if (index < 0) throw StateError('Player is not seated in this session.');
    if (seats[index].isReady == isReady) return this;
    final nextSeats = List<SessionSeat>.of(seats);
    nextSeats[index] = nextSeats[index].copyWith(isReady: isReady);
    return _copy(seats: nextSeats, nowEpochMs: nowEpochMs);
  }

  TableSession setConnectionStatus({
    required String playerId,
    required PlayerConnectionStatus connectionStatus,
    required int nowEpochMs,
  }) {
    if (status == TableSessionStatus.closed) {
      throw StateError('The session is closed.');
    }
    _validateTime(nowEpochMs);
    final index = seats.indexWhere((seat) => seat.playerId == playerId);
    if (index < 0) throw StateError('Player is not seated in this session.');
    if (seats[index].connectionStatus == connectionStatus) return this;
    final nextSeats = List<SessionSeat>.of(seats);
    nextSeats[index] =
        nextSeats[index].copyWith(connectionStatus: connectionStatus);
    return _copy(seats: nextSeats, nowEpochMs: nowEpochMs);
  }

  TableSession leave({
    required String playerId,
    required int nowEpochMs,
  }) {
    _requireStatus(TableSessionStatus.lobby);
    _validateTime(nowEpochMs);
    if (playerId == hostPlayerId) {
      throw StateError('The host must close or hand off the session.');
    }
    final nextSeats = seats.where((seat) => seat.playerId != playerId).toList();
    if (nextSeats.length == seats.length) {
      throw StateError('Player is not seated in this session.');
    }
    return _copy(seats: nextSeats, nowEpochMs: nowEpochMs);
  }

  TableSession start({
    required String playerId,
    required int minPlayers,
    required int maxPlayers,
    required int nowEpochMs,
  }) {
    _requireStatus(TableSessionStatus.lobby);
    _validateTime(nowEpochMs);
    if (playerId != hostPlayerId) {
      throw StateError('Only the host can start the game.');
    }
    if (seats.length < minPlayers || seats.length > maxPlayers) {
      throw StateError('The player count is outside this game’s limits.');
    }
    if (seats.any((seat) =>
        !seat.isReady ||
        seat.connectionStatus != PlayerConnectionStatus.connected)) {
      throw StateError('Every player must be connected and ready.');
    }
    return _copy(
      status: TableSessionStatus.playing,
      nowEpochMs: nowEpochMs,
    );
  }

  /// Starts another round in the same table after a completed game round.
  ///
  /// The table identity and seats remain stable so authenticated controllers
  /// and the protocol session hub do not need to reconnect.
  TableSession restartGame({
    required String playerId,
    required int minPlayers,
    required int maxPlayers,
    required int nowEpochMs,
  }) {
    if (status != TableSessionStatus.finished) {
      throw StateError('Only a finished table round can be restarted.');
    }
    _validateTime(nowEpochMs);
    if (playerId != hostPlayerId) {
      throw StateError('Only the host can start the next round.');
    }
    if (seats.length < minPlayers || seats.length > maxPlayers) {
      throw StateError('The player count is outside this game’s limits.');
    }
    if (seats.any((seat) =>
        !seat.isReady ||
        seat.connectionStatus != PlayerConnectionStatus.connected)) {
      throw StateError('Every player must be connected and ready for the next round.');
    }
    return _copy(
      status: TableSessionStatus.playing,
      nowEpochMs: nowEpochMs,
    );
  }

  TableSession close({
    required String playerId,
    required int nowEpochMs,
  }) {
    _validateTime(nowEpochMs);
    if (playerId != hostPlayerId) {
      throw StateError('Only the host can close the session.');
    }
    if (status == TableSessionStatus.closed) return this;
    return _copy(
      status: TableSessionStatus.closed,
      nowEpochMs: nowEpochMs,
    );
  }

  /// Advances the authoritative game version after an accepted game action.
  /// Called by the trusted in-process game-session coordinator.
  TableSession recordGameAction({
    required int nowEpochMs,
    required bool finished,
  }) {
    _requireStatus(TableSessionStatus.playing);
    _validateTime(nowEpochMs);
    return _copy(
      status: finished ? TableSessionStatus.finished : status,
      nowEpochMs: nowEpochMs,
    );
  }

  TableSession _copy({
    Iterable<SessionSeat>? seats,
    TableSessionStatus? status,
    required int nowEpochMs,
  }) =>
      TableSession(
        id: id,
        gameId: gameId,
        hostPlayerId: hostPlayerId,
        config: config,
        seats: seats ?? this.seats,
        createdAtEpochMs: createdAtEpochMs,
        updatedAtEpochMs: nowEpochMs,
        version: version + 1,
        status: status ?? this.status,
      );

  void _requireStatus(TableSessionStatus expected) {
    if (status != expected) {
      throw StateError('Session must be $expected, was $status.');
    }
  }

  void _validateTime(int nowEpochMs) {
    if (nowEpochMs < updatedAtEpochMs) {
      throw ArgumentError('Session timestamps cannot move backwards.');
    }
  }
}

/// Result of an authenticated action command. Rejections never advance state.
final class GameActionReceipt {
  const GameActionReceipt({
    required this.accepted,
    required this.stateVersion,
    this.reason,
    this.message,
    this.events = const [],
  });

  final bool accepted;
  final int stateVersion;
  final RejectReason? reason;
  final String? message;
  final List<GameEvent<Object?>> events;
}

/// Authoritative, versioned game runtime shared by every game family.
///
/// Clients submit player identity, expected version and an action. The host
/// validates identity and version before delegating legality to the game.
final class AuthoritativeGameSession<S, A, PV, IV> {
  AuthoritativeGameSession._({
    required this.table,
    required this.definition,
    required this.state,
    required GameRng rng,
  }) : _rng = rng;

  factory AuthoritativeGameSession.start({
    required TableSession lobby,
    required GameDefinition<S, A, PV, IV> definition,
    required int seed,
    required int nowEpochMs,
  }) {
    if (lobby.gameId != definition.info.id) {
      throw ArgumentError('Session game id does not match the game definition.');
    }
    final playingTable = lobby.start(
      playerId: lobby.hostPlayerId,
      minPlayers: definition.info.minPlayers,
      maxPlayers: definition.info.maxPlayers,
      nowEpochMs: nowEpochMs,
    );
    final rng = SeededRng(seed);
    final initialState = definition.setup(
      playingTable.config,
      playingTable.seats.map((seat) => seat.id).toList(),
      rng.split(),
    );
    return AuthoritativeGameSession<S, A, PV, IV>._(
      table: playingTable,
      definition: definition,
      state: initialState,
      rng: rng,
    );
  }

  TableSession table;
  GameDefinition<S, A, PV, IV> definition;
  S state;
  final GameRng _rng;

  /// Restores a session from a versioned checkpoint and a game-specific
  /// state decoder. The game id and definition version must match exactly.
  factory AuthoritativeGameSession.restoreFromSnapshot({
    required Map<String, Object?> snapshot,
    required GameDefinition<S, A, PV, IV> definition,
    required S Function(Map<String, Object?> state) decodeState,
  }) {
    if (snapshot['schemaVersion'] != 1) {
      throw const FormatException('Unsupported game-session snapshot version.');
    }
    final rawTable = snapshot['table'];
    final rawGame = snapshot['game'];
    final rawRng = snapshot['rng'];
    final rawState = snapshot['state'];
    if (rawTable is! Map || rawGame is! Map ||
        rawRng is! Map || rawState is! Map) {
      throw const FormatException('Game-session snapshot is incomplete.');
    }
    final tableSnapshot = Map<String, Object?>.from(rawTable);
    final gameSnapshot = Map<String, Object?>.from(rawGame);
    final rngSnapshot = Map<String, Object?>.from(rawRng);
    final stateSnapshot = Map<String, Object?>.from(rawState);
    if (gameSnapshot['id'] != definition.info.id ||
        gameSnapshot['version'] != definition.info.version) {
      throw ArgumentError('Snapshot game definition does not match this build.');
    }
    final table = tableSessionFromSnapshot(tableSnapshot);
    if (table.gameId != definition.info.id ||
        (table.status != TableSessionStatus.playing &&
            table.status != TableSessionStatus.finished)) {
      throw StateError('Only an active or finished game can be restored.');
    }
    return AuthoritativeGameSession<S, A, PV, IV>._(
      table: table,
      definition: definition,
      state: decodeState(stateSnapshot),
      rng: SeededRng.fromSnapshot(rngSnapshot),
    );
  }

  /// Captures table metadata, game-specific state and the exact RNG position.
  ///
  /// [metadata] is an optional host-owned JSON object for match-level data
  /// such as cumulative scores. Callers must encrypt checkpoints at rest
  /// because the encoded game state can contain private hands.
  Map<String, Object?> createSnapshot({
    required Map<String, Object?> Function(S state) encodeState,
    Map<String, Object?> metadata = const {},
  }) {
    final rng = _rng;
    if (rng is! SeededRng) {
      throw UnsupportedError(
        'This random source does not support restorable checkpoints.',
      );
    }
    return {
      'schemaVersion': 1,
      'table': table.toSnapshot(),
      'game': {
        'id': definition.info.id,
        'version': definition.info.version,
      },
      'rng': rng.toSnapshot(),
      'state': encodeState(state),
      'metadata': metadata,
    };
  }

  int get stateVersion => table.version;
  TableSessionStatus get status => table.status;
  PV get publicView => definition.publicView(state);

  /// Current turn/phase description for a board or controller projection.
  Stage get currentStage => definition.stage(state);

  /// Legal actions for a specific seated player, already filtered by the game.
  List<A> legalActionsForSeat(SeatId seatId) {
    if (!table.seats.any((seat) => seat.id == seatId)) {
      throw ArgumentError('Unknown seat: $seatId');
    }
    return List.unmodifiable(definition.legalActions(state, seatId));
  }

  IV privateViewFor(SeatId seatId) {
    if (!table.seats.any((seat) => seat.id == seatId)) {
      throw ArgumentError('Unknown seat: $seatId');
    }
    return definition.privateView(state, seatId);
  }

  /// Restarts a finished round without replacing the session object.
  ///
  /// The protocol hub and authenticated peers retain their references to this
  /// session. The state version increments and all future snapshots use the
  /// new definition and freshly dealt state.
  void startNextRound({
    required String playerId,
    required GameDefinition<S, A, PV, IV> nextDefinition,
    required int nowEpochMs,
  }) {
    if (nextDefinition.info.id != table.gameId) {
      throw ArgumentError('The next round must use the same game title.');
    }
    final nextTable = table.restartGame(
      playerId: playerId,
      minPlayers: nextDefinition.info.minPlayers,
      maxPlayers: nextDefinition.info.maxPlayers,
      nowEpochMs: nowEpochMs,
    );
    final nextState = nextDefinition.setup(
      nextTable.config,
      nextTable.seats.map((seat) => seat.id).toList(growable: false),
      _rng.split(),
    );
    table = nextTable;
    definition = nextDefinition;
    state = nextState;
  }

  GameActionReceipt submitAction({
    required String playerId,
    required int expectedVersion,
    required A action,
    required int nowEpochMs,
  }) {
    if (table.status != TableSessionStatus.playing) {
      return GameActionReceipt(
        accepted: false,
        stateVersion: stateVersion,
        reason: RejectReason.stageClosed,
        message: 'The game is not accepting actions.',
      );
    }
    if (expectedVersion != stateVersion) {
      return GameActionReceipt(
        accepted: false,
        stateVersion: stateVersion,
        reason: RejectReason.staleVersion,
        message: 'Refresh the game state before submitting another action.',
      );
    }
    final seat = table.seatForPlayer(playerId);
    if (seat == null ||
        seat.connectionStatus != PlayerConnectionStatus.connected) {
      return GameActionReceipt(
        accepted: false,
        stateVersion: stateVersion,
        reason: RejectReason.invalidSeat,
      );
    }

    final transition = definition.apply(
      state,
      seat.id,
      action,
      _rng.split(),
    );
    if (transition is Rejected<S>) {
      return GameActionReceipt(
        accepted: false,
        stateVersion: stateVersion,
        reason: transition.reason,
        message: transition.message,
      );
    }
    final applied = transition as Applied<S>;
    final nextState = applied.next;
    final finished = definition.outcome(nextState) != null;
    table = table.recordGameAction(
      nowEpochMs: nowEpochMs,
      finished: finished,
    );
    state = nextState;
    return GameActionReceipt(
      accepted: true,
      stateVersion: stateVersion,
      events: List.unmodifiable(applied.events),
    );
  }
}

/// Public and seat-private events are routed to the correct mobile controller.
List<GameEvent<Object?>> eventsForSeat(
  Iterable<GameEvent<Object?>> events,
  SeatId seatId,
) =>
    List.unmodifiable(events.where((event) {
      if (event.audience is PublicAudience) return true;
      if (event.audience is SeatsAudience) {
        return (event.audience as SeatsAudience).seats.contains(seatId);
      }
      return false;
    }));

/// Board screens receive public and board-only events, never seat-private data.
List<GameEvent<Object?>> eventsForBoard(
  Iterable<GameEvent<Object?>> events,
) =>
    List.unmodifiable(events.where((event) =>
        event.audience is PublicAudience || event.audience is BoardAudience));
