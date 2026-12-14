import 'dart:async';

import 'package:tt_engine/tt_engine.dart';

import 'envelope.dart';
import 'session_gateway.dart';
import 'session_projector.dart';
import 'action_endpoint.dart';

/// Coordinates all board/controller connections for one authoritative game.
///
/// Every accepted action is fanned out to every connected view. The gateway
/// projector filters events and snapshots per connection, so the hub never
/// needs to know game rules or private data.
final class ProtocolSessionHub<S, A, PV, IV> {
  ProtocolSessionHub({
    required this.session,
    required this.encoder,
    required this.decodeAction,
    required this.nowEpochMs,
    this.nowMicros,
    this.protocolMajor = 1,
    Map<String, Object?>? restoredActionDeduplicationSnapshot,
  }) : _deduplicator = restoredActionDeduplicationSnapshot == null
            ? ActionRequestDeduplicator()
            : ActionRequestDeduplicator.restoreSnapshot(
                snapshot: restoredActionDeduplicationSnapshot,
              ) {
    if (protocolMajor < 1) {
      throw ArgumentError.value(protocolMajor, 'protocolMajor');
    }
  }

  final AuthoritativeGameSession<S, A, PV, IV> session;
  final ProtocolViewEncoder<PV, IV, A> encoder;
  final ProtocolActionDecoder<A> decodeAction;
  final int Function() nowEpochMs;
  final int Function()? nowMicros;
  final int protocolMajor;

  final Set<ProtocolSessionGateway<S, A, PV, IV>> _gateways = {};
  final ActionRequestDeduplicator _deduplicator;
  Future<void> Function()? _actionPersistenceHandler;
  bool _closed = false;

  bool get isClosed => _closed;
  int get activeConnections => _gateways.length;

  /// Export this alongside the game snapshot inside an encrypted checkpoint.
  Map<String, Object?> exportActionDeduplicationSnapshot() =>
      _deduplicator.exportSnapshot();

  /// Installs a durable checkpoint barrier invoked before every action receipt.
  /// The handler also runs for retries so a previously unacknowledged receipt
  /// can be committed before the host confirms it.
  void setActionPersistenceHandler(Future<void> Function()? handler) {
    if (_closed) throw StateError('Session hub is closed.');
    _actionPersistenceHandler = handler;
  }

  ProtocolSessionGateway<S, A, PV, IV> attachController({
    required ProtocolPeer peer,
    required String playerId,
    Stream<Envelope>? incomingMessages,
  }) {
    if (playerId.trim().isEmpty) {
      throw ArgumentError('playerId cannot be empty.');
    }
    if (session.table.seatForPlayer(playerId) == null) {
      throw ArgumentError('Player is not seated in this session.');
    }
    return _attach(
      peer: peer,
      playerId: playerId,
      decodeAction: decodeAction,
      incomingMessages: incomingMessages,
    );
  }

  ProtocolSessionGateway<S, A, PV, IV> attachBoard({
    required ProtocolPeer peer,
  }) =>
      _attach(peer: peer);

  ProtocolSessionGateway<S, A, PV, IV> _attach({
    required ProtocolPeer peer,
    String? playerId,
    ProtocolActionDecoder<A>? decodeAction,
    Stream<Envelope>? incomingMessages,
  }) {
    if (_closed) throw StateError('Session hub is closed.');
    late final ProtocolSessionGateway<S, A, PV, IV> gateway;
    gateway = ProtocolSessionGateway<S, A, PV, IV>(
      peer: peer,
      session: session,
      encoder: encoder,
      incomingMessages: incomingMessages,
      playerId: playerId,
      deduplicator: _deduplicator,
      decodeAction: decodeAction,
      nowEpochMs: nowEpochMs,
      nowMicros: nowMicros,
      protocolMajor: protocolMajor,
      onActionApplied: _broadcastAction,
      onActionProcessed: () async {
        await _actionPersistenceHandler?.call();
      },
    );
    _gateways.add(gateway);
    unawaited(peer.done.then((_) => _gateways.remove(gateway)));
    return gateway;
  }

  /// Publishes timer-driven or host-driven events to every connected view.
  ///
  /// Audience filtering happens independently inside every gateway.
  Future<void> publishEvents(Iterable<GameEvent<Object?>> events) async {
    if (_closed) throw StateError('Session hub is closed.');
    final batch = List<GameEvent<Object?>>.unmodifiable(events);
    final gateways = List<ProtocolSessionGateway<S, A, PV, IV>>.of(_gateways);
    await Future.wait(gateways.map((gateway) async {
      try {
        if (batch.isNotEmpty) await gateway.publishEvents(batch);
        await gateway.sendSnapshot();
      } catch (_) {
        _gateways.remove(gateway);
        unawaited(gateway.peer.close());
      }
    }));
  }

  Future<void> _broadcastAction(
    ProtocolSessionGateway<S, A, PV, IV> sender,
    ProtocolActionOutcome outcome,
    int requestSequence,
  ) async {
    final gateways = List<ProtocolSessionGateway<S, A, PV, IV>>.of(_gateways);
    await Future.wait(gateways.map((gateway) async {
      final acknowledgement = identical(gateway, sender) ? requestSequence : 0;
      try {
        if (outcome.events.isNotEmpty) {
          await gateway.publishEvents(
            outcome.events,
            acknowledgement: acknowledgement,
          );
        }
        await gateway.sendSnapshot(acknowledgement: acknowledgement);
      } catch (_) {
        _gateways.remove(gateway);
        // Do not await gateway.close here: a sender could be inside its own
        // _handle call, and close waits for that in-flight call to complete.
        unawaited(gateway.peer.close());
      }
    }));
  }

  Future<void> detach(ProtocolSessionGateway<S, A, PV, IV> gateway) async {
    if (_gateways.remove(gateway)) await gateway.close();
  }

  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    final gateways = List<ProtocolSessionGateway<S, A, PV, IV>>.of(_gateways);
    _gateways.clear();
    await Future.wait(gateways.map((gateway) => gateway.close()));
  }
}
