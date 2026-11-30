import 'dart:typed_data';

import 'package:tt_engine/tt_engine.dart';

import 'envelope.dart';

typedef ProtocolValueEncoder<T> = Uint8List Function(T value);

/// Encodes game-specific values without coupling the protocol to a game codec.
final class ProtocolViewEncoder<PV, IV, A> {
  const ProtocolViewEncoder({
    required this.publicView,
    required this.privateView,
    required this.legalAction,
    required this.stage,
    required this.event,
  });

  final ProtocolValueEncoder<PV> publicView;
  final ProtocolValueEncoder<IV> privateView;
  final ProtocolValueEncoder<A> legalAction;
  final ProtocolValueEncoder<Stage> stage;
  final ProtocolValueEncoder<GameEvent<Object?>> event;
}

/// Builds audience-safe protocol snapshots and event batches.
///
/// The projector never receives raw authoritative state. It uses only the
/// GameDefinition's public/private views and the engine's audience filters.
final class ProtocolSessionProjector<S, A, PV, IV> {
  const ProtocolSessionProjector({
    required this.session,
    required this.encoder,
  });

  final AuthoritativeGameSession<S, A, PV, IV> session;
  final ProtocolViewEncoder<PV, IV, A> encoder;

  /// Public board snapshot. No private view or player-specific legal actions
  /// are ever encoded for the shared screen.
  Snapshot snapshotForBoard() => Snapshot(
        stateVersion: session.stateVersion,
        publicView: encoder.publicView(session.publicView),
        stage: encoder.stage(session.currentStage),
      );

  /// Controller snapshot resolved from an authenticated player identity.
  Snapshot snapshotForPlayer(String playerId) {
    final seat = session.table.seatForPlayer(playerId);
    if (seat == null) {
      throw ArgumentError('Player is not seated in this session.');
    }
    return snapshotForSeat(seat.id);
  }

  /// Controller snapshot for a known seat. Only that seat's private view and
  /// legal actions are passed to the injected encoders.
  Snapshot snapshotForSeat(SeatId seatId) => Snapshot(
        stateVersion: session.stateVersion,
        publicView: encoder.publicView(session.publicView),
        privateView: encoder.privateView(session.privateViewFor(seatId)),
        legalActions: session
            .legalActionsForSeat(seatId)
            .map(encoder.legalAction)
            .toList(),
        stage: encoder.stage(session.currentStage),
      );

  /// Events visible to one controller. Board-only and other-seat events are
  /// discarded before the game-specific event encoder is invoked.
  EventBatch eventBatchForSeat({
    required SeatId seatId,
    required Iterable<GameEvent<Object?>> events,
  }) {
    final visibleEvents = eventsForSeat(events, seatId);
    return EventBatch(
      stateVersion: session.stateVersion,
      events: visibleEvents.map(encoder.event),
      legalActions: session
          .legalActionsForSeat(seatId)
          .map(encoder.legalAction),
      stage: encoder.stage(session.currentStage),
    );
  }

  /// Events visible to the shared board. Seat-private events are discarded
  /// before the game-specific event encoder is invoked.
  EventBatch eventBatchForBoard(
    Iterable<GameEvent<Object?>> events,
  ) {
    final visibleEvents = eventsForBoard(events);
    return EventBatch(
      stateVersion: session.stateVersion,
      events: visibleEvents.map(encoder.event),
      stage: encoder.stage(session.currentStage),
    );
  }
}
