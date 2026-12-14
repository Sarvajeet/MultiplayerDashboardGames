import 'dart:async';

import 'package:tt_engine/tt_engine.dart';

import 'action_endpoint.dart';
import 'envelope.dart';
import 'session_projector.dart';

typedef ProtocolActionAppliedHandler<S, A, PV, IV> = Future<void> Function(
  ProtocolSessionGateway<S, A, PV, IV> sender,
  ProtocolActionOutcome outcome,
  int requestSequence,
);

/// Routes protocol messages for one connected board or controller.
///
/// A controller connection must be constructed with a player identity that
/// was authenticated by the pairing/session layer. A board connection omits
/// [playerId] and can only receive public/board events and public snapshots.
final class ProtocolSessionGateway<S, A, PV, IV> {
  ProtocolSessionGateway({
    required this.peer,
    required this.session,
    required ProtocolViewEncoder<PV, IV, A> encoder,
    this.incomingMessages,
    this.playerId,
    ProtocolActionDecoder<A>? decodeAction,
    required this.nowEpochMs,
    int Function()? nowMicros,
    this.protocolMajor = 1,
    this.onActionApplied,
    this.onActionProcessed,
    ActionRequestDeduplicator? deduplicator,
  })  : projector = ProtocolSessionProjector(
          session: session,
          encoder: encoder,
        ),
        _actionEndpoint = playerId == null
            ? null
            : AuthoritativeActionEndpoint<S, A, PV, IV>(
                peer: peer,
                session: session,
                playerId: playerId,
                decodeAction: decodeAction ??
                    ((_) => throw ArgumentError(
                          'A controller connection requires an action decoder.',
                        )),
                deduplicator: deduplicator ?? ActionRequestDeduplicator(),
                nowEpochMs: nowEpochMs,
                protocolMajor: protocolMajor,
              ),
        nowMicros = nowMicros ?? _defaultNowMicros {
    if (protocolMajor < 1) {
      throw ArgumentError.value(protocolMajor, 'protocolMajor');
    }
    if ((playerId == null) != (decodeAction == null)) {
      throw ArgumentError(
        'Provide both playerId and decodeAction for a controller, or neither for a board.',
      );
    }
    if (playerId != null && playerId!.isEmpty) {
      throw ArgumentError('playerId cannot be empty.');
    }
  }

  final ProtocolPeer peer;
  final Stream<Envelope>? incomingMessages;
  final AuthoritativeGameSession<S, A, PV, IV> session;
  final ProtocolSessionProjector<S, A, PV, IV> projector;
  final String? playerId;
  final int Function() nowEpochMs;
  final int Function() nowMicros;
  final int protocolMajor;
  final ProtocolActionAppliedHandler<S, A, PV, IV>? onActionApplied;
  final Future<void> Function()? onActionProcessed;
  final AuthoritativeActionEndpoint<S, A, PV, IV>? _actionEndpoint;

  final StreamController<Object> _errors = StreamController<Object>();
  final Set<Future<void>> _inFlight = {};
  StreamSubscription<Envelope>? _subscription;
  bool _closed = false;

  bool get isBoardConnection => playerId == null;
  bool get isStarted => _subscription != null;
  bool get isClosed => _closed;
  Stream<Object> get errors => _errors.stream;

  /// Starts reading messages and immediately sends the appropriate snapshot.
  Future<void> start() async {
    if (_closed) throw StateError('Gateway is closed.');
    if (_subscription != null) throw StateError('Gateway already started.');
    if (playerId != null) {
      session.table.seatForPlayer(playerId!) ??
          (throw ArgumentError('Player is not seated in this session.'));
    }
    _subscription = (incomingMessages ?? peer.messages).listen(
      _onEnvelope,
      onError: (Object error, StackTrace stackTrace) {
        if (!_errors.isClosed) _errors.add(error);
      },
    );
    await sendSnapshot();
  }

  /// Sends a public board snapshot or public+private player snapshot.
  Future<void> sendSnapshot({int acknowledgement = 0}) async {
    final snapshot = playerId == null
        ? projector.snapshotForBoard()
        : projector.snapshotForPlayer(playerId!);
    await _sendBody(snapshot, acknowledgement: acknowledgement);
  }

  /// Sends only events visible to this connection's audience.
  Future<void> publishEvents(
    Iterable<GameEvent<Object?>> events, {
    int acknowledgement = 0,
  }) async {
    final batch = playerId == null
        ? projector.eventBatchForBoard(events)
        : projector.eventBatchForSeat(
            seatId: session.table.seatForPlayer(playerId!)!.id,
            events: events,
          );
    if (batch.events.isEmpty) return;
    await _sendBody(batch, acknowledgement: acknowledgement);
  }

  void _onEnvelope(Envelope envelope) {
    final task = _handle(envelope);
    _inFlight.add(task);
    task.then<void>(
      (_) => _inFlight.remove(task),
      onError: (Object error, StackTrace stackTrace) {
        _inFlight.remove(task);
        if (!_errors.isClosed) _errors.add(error);
      },
    );
  }

  Future<void> _handle(Envelope envelope) async {
    if (_closed) return;
    final body = envelope.body;
    if (body is RequestSnapshot) {
      await sendSnapshot(acknowledgement: envelope.sequence);
      return;
    }
    if (body is Ping) {
      await _sendBody(
        Pong(
          clientTimestampMicros: body.timestampMicros,
          hostTimestampMicros: nowMicros(),
        ),
        acknowledgement: envelope.sequence,
      );
      return;
    }
    if (body is! ActionRequest) return;

    if (_actionEndpoint == null) {
      await _sendBody(
        ActionResult(
          clientActionId: body.clientActionId,
          stateVersion: session.stateVersion,
          accepted: false,
          reasonCode: RejectReason.invalidSeat.name,
          message: 'The shared board cannot submit player actions.',
        ),
        acknowledgement: envelope.sequence,
      );
      return;
    }

    final outcome = _actionEndpoint.processDetailedActionRequest(body);

    // The authoritative state and deduplication receipt must be durable before
    // the client receives an acknowledgement. A failed checkpoint closes this
    // connection without acknowledging; a retry can safely persist the same
    // receipt and then receive the original result.
    try {
      await onActionProcessed?.call();
    } catch (error, stackTrace) {
      if (!_errors.isClosed) _errors.add(error);
      await peer.close(
        code: 1011,
        reason: 'Could not persist the authoritative action checkpoint',
      );
      return;
    }

    await _sendBody(
      outcome.result,
      acknowledgement: envelope.sequence,
    );

    if (outcome.isDuplicate) {
      await sendSnapshot(acknowledgement: envelope.sequence);
      return;
    }

    if (outcome.result.accepted && onActionApplied != null) {
      await onActionApplied!(this, outcome, envelope.sequence);
      return;
    }

    if (outcome.result.accepted && outcome.events.isNotEmpty) {
      await publishEvents(
        outcome.events,
        acknowledgement: envelope.sequence,
      );
    }
    await sendSnapshot(acknowledgement: envelope.sequence);
  }

  Future<void> _sendBody(
    ProtocolBody body, {
    required int acknowledgement,
  }) =>
      peer.sendNext(
        protocolMajor: protocolMajor,
        acknowledgement: acknowledgement,
        body: body,
      );

  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    await _subscription?.cancel();
    await Future.wait(_inFlight.toList());
    await peer.close();
    if (!_errors.isClosed) unawaited(_errors.close());
  }
}

int _defaultNowMicros() => DateTime.now().microsecondsSinceEpoch;
