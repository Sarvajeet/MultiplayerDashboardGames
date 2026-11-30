import 'dart:async';
import 'dart:typed_data';

import 'package:tt_engine/tt_engine.dart';

import 'envelope.dart';

typedef ProtocolActionDecoder<A> = A Function(Uint8List payload);

/// Result of an action request plus only the events authorized by the engine.
final class ProtocolActionOutcome {
  ProtocolActionOutcome({
    required this.result,
    Iterable<GameEvent<Object?>> events = const [],
  }) : events = List.unmodifiable(events);

  final ActionResult result;
  final List<GameEvent<Object?>> events;
}

/// Bridges authenticated protocol peers to the shared authoritative runtime.
///
/// The caller must bind [playerId] only after validating pairing/session
/// credentials. This endpoint is deliberately not an authentication service.
final class AuthoritativeActionEndpoint<S, A, PV, IV> {
  AuthoritativeActionEndpoint({
    required this.peer,
    required this.session,
    required this.playerId,
    required this.decodeAction,
    required this.nowEpochMs,
    this.protocolMajor = 1,
  }) {
    if (playerId.isEmpty) throw ArgumentError('playerId cannot be empty.');
    if (protocolMajor < 1) throw ArgumentError.value(protocolMajor);
  }

  final ProtocolPeer peer;
  final AuthoritativeGameSession<S, A, PV, IV> session;
  final String playerId;
  final ProtocolActionDecoder<A> decodeAction;
  final int Function() nowEpochMs;
  final int protocolMajor;

  final StreamController<Object> _errors = StreamController<Object>();
  StreamSubscription<Envelope>? _subscription;
  final Set<Future<void>> _inFlight = {};
  int _outgoingSequence = 0;
  bool _closed = false;

  Stream<Object> get errors => _errors.stream;
  bool get isStarted => _subscription != null;
  bool get isClosed => _closed;

  void start() {
    if (_closed) throw StateError('Endpoint is closed.');
    if (_subscription != null) throw StateError('Endpoint already started.');
    _subscription = peer.messages.listen(
      (envelope) {
        // The game reducer and version check are synchronous. Start each
        // command in stream order, then track only its asynchronous send.
        final task = _handle(envelope);
        _inFlight.add(task);
        task.then<void>(
          (_) => _inFlight.remove(task),
          onError: (Object error, StackTrace stackTrace) {
            _inFlight.remove(task);
            if (!_errors.isClosed) _errors.add(error);
          },
        );
      },
      onError: (Object error, StackTrace stackTrace) {
        if (!_errors.isClosed) _errors.add(error);
      },
    );
  }

  /// Decodes one game action and applies it through the authoritative runtime.
  ///
  /// Kept synchronous so state-version checks and reducers cannot overlap.
  ActionResult processActionRequest(ActionRequest request) =>
      processDetailedActionRequest(request).result;

  /// Applies one action and preserves its audience-scoped events for projection.
  ProtocolActionOutcome processDetailedActionRequest(ActionRequest request) {
    try {
      final action = decodeAction(request.action);
      final receipt = session.submitAction(
        playerId: playerId,
        expectedVersion: request.baseVersion,
        action: action,
        nowEpochMs: nowEpochMs(),
      );
      return ProtocolActionOutcome(
        result: ActionResult(
          clientActionId: request.clientActionId,
          stateVersion: receipt.stateVersion,
          accepted: receipt.accepted,
          reasonCode: receipt.reason?.name ?? '',
          message: receipt.message ?? '',
        ),
        events: receipt.events,
      );
    } catch (_) {
      return ProtocolActionOutcome(
        result: ActionResult(
          clientActionId: request.clientActionId,
          stateVersion: session.stateVersion,
          accepted: false,
          reasonCode: 'invalidActionPayload',
          message: 'The action payload could not be decoded.',
        ),
      );
    }
  }

  Future<void> _handle(Envelope envelope) async {
    if (_closed || envelope.body is! ActionRequest) return;
    final request = envelope.body as ActionRequest;
    final result = processActionRequest(request);

    await peer.send(Envelope(
      protocolMajor: protocolMajor,
      sequence: ++_outgoingSequence,
      acknowledgement: envelope.sequence,
      body: result,
    ));
  }

  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    await _subscription?.cancel();
    await Future.wait(_inFlight.toList());
    if (!_errors.isClosed) unawaited(_errors.close());
  }
}
