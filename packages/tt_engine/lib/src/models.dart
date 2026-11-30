/// Stable identifier for a seat in a table.
typedef SeatId = String;

/// Stable identifier for an action, event, or game instance.
typedef StableId = String;

/// Public metadata used by the game catalogue and lobby.
class GameInfo {
  const GameInfo({
    required this.id,
    required this.name,
    required this.version,
    required this.minPlayers,
    required this.maxPlayers,
    this.tags = const <String>{},
  })  : assert(minPlayers > 0),
        assert(maxPlayers >= minPlayers);

  final String id;
  final String name;
  final int version;
  final int minPlayers;
  final int maxPlayers;
  final Set<String> tags;
}

/// Validated, serialisable options selected in the lobby.
class GameConfig {
  GameConfig([Map<String, Object?> values = const {}])
      : values = Map.unmodifiable(values);

  final Map<String, Object?> values;

  T value<T>(String key, {required T fallback}) {
    final candidate = values[key];
    return candidate is T ? candidate : fallback;
  }
}

/// A stage describes who may act and whether actions are concurrent.
sealed class Stage {
  const Stage();
}

/// Exactly one seat may act.
final class SequentialStage extends Stage {
  const SequentialStage(this.seat, {this.deadlineEpochMs});

  final SeatId seat;
  final int? deadlineEpochMs;
}

/// Each listed seat may submit one action before the stage resolves.
final class SimultaneousStage extends Stage {
  SimultaneousStage(Iterable<SeatId> seats, {this.deadlineEpochMs})
      : seats = Set.unmodifiable(seats);

  final Set<SeatId> seats;
  final int? deadlineEpochMs;
}

/// A time-bounded race. The host arbitrates the first valid reaction.
final class ReactionWindowStage extends Stage {
  ReactionWindowStage({
    required Iterable<SeatId> eligibleSeats,
    required this.opensAtEpochMs,
    required this.closesAtEpochMs,
  }) : eligibleSeats = Set.unmodifiable(eligibleSeats) {
    if (closesAtEpochMs < opensAtEpochMs) {
      throw ArgumentError('Reaction window closes before it opens.');
    }
  }

  final Set<SeatId> eligibleSeats;
  final int opensAtEpochMs;
  final int closesAtEpochMs;
}

/// Event visibility is decided by the engine, never by a client UI.
sealed class Audience {
  const Audience();
}

final class PublicAudience extends Audience {
  const PublicAudience();
}

final class BoardAudience extends Audience {
  const BoardAudience();
}

final class SeatsAudience extends Audience {
  SeatsAudience(Iterable<SeatId> seats) : seats = Set.unmodifiable(seats);
  final Set<SeatId> seats;
}

/// A typed game event plus the recipients allowed to see its payload.
class GameEvent<T> {
  const GameEvent({
    required this.type,
    required this.payload,
    required this.audience,
  });

  final String type;
  final T payload;
  final Audience audience;
}

/// A successful state transition and the events it produced.
final class Applied<S> extends Transition<S> {
  Applied(this.next, [Iterable<GameEvent<Object?>> events = const []])
      : events = List.unmodifiable(events);

  final S next;
  final List<GameEvent<Object?>> events;
}

/// A rejected action. Rejections must not mutate game state.
final class Rejected<S> extends Transition<S> {
  const Rejected(this.reason, {this.message});

  final RejectReason reason;
  final String? message;
}

sealed class Transition<S> {
  const Transition();
}

enum RejectReason {
  notYourTurn,
  illegalAction,
  staleVersion,
  stageClosed,
  invalidSeat,
  invalidConfiguration,
}

/// Result once a game has ended.
class Outcome {
  Outcome({
    required Iterable<SeatId> winners,
    this.reason,
    Map<SeatId, num> scores = const {},
  })  : winners = Set.unmodifiable(winners),
        scores = Map.unmodifiable(scores);

  final Set<SeatId> winners;
  final String? reason;
  final Map<SeatId, num> scores;
}
