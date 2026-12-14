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

class _MultiplayerGame implements GameDefinition<int, _Action, int, String> {
  @override
  GameInfo get info => const GameInfo(
        id: 'hub',
        name: 'Hub Test',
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
          type: 'table-animation',
          payload: 'deal',
          audience: BoardAudience(),
        ),
        GameEvent<Object?>(
          type: 'private',
          payload: 'secret-$seat',
          audience: SeatsAudience([seat]),
        ),
      ]);

  @override
  int publicView(int state) => state;

  @override
  String privateView(int state, SeatId seat) => 'hand-$seat-$state';

  @override
  Outcome? outcome(int state) => state >= 1
      ? Outcome(winners: ['seat-a'])
      : null;
}

TableSession _lobby() {
  var lobby = TableSession(
    id: 'hub-table',
    gameId: 'hub',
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
  test('fans accepted actions to every view with audience-specific privacy',
      () async {
    final game = AuthoritativeGameSession<int, _Action, int, String>.start(
      lobby: _lobby(),
      definition: _MultiplayerGame(),
      seed: 5,
      nowEpochMs: 104,
    );
    final hub = ProtocolSessionHub<int, _Action, int, String>(
      session: game,
      encoder: _encoder(),
      decodeAction: (bytes) {
        if (bytes.length != 1 || bytes.single != 1) {
          throw const FormatException('Invalid action bytes.');
        }
        return _Action.increment;
      },
      nowEpochMs: () => 105,
    );

    final pairA = _MemoryTransport.pair();
    final pairB = _MemoryTransport.pair();
    final pairBoard = _MemoryTransport.pair();
    final clientA = ProtocolPeer(pairA.$1);
    final clientB = ProtocolPeer(pairB.$1);
    final clientBoard = ProtocolPeer(pairBoard.$1);
    final gatewayA = hub.attachController(
      peer: ProtocolPeer(pairA.$2),
      playerId: 'player-a',
    );
    final gatewayB = hub.attachController(
      peer: ProtocolPeer(pairB.$2),
      playerId: 'player-b',
    );
    final gatewayBoard = hub.attachBoard(peer: ProtocolPeer(pairBoard.$2));

    final incomingA = StreamIterator<Envelope>(clientA.messages);
    final incomingB = StreamIterator<Envelope>(clientB.messages);
    final incomingBoard = StreamIterator<Envelope>(clientBoard.messages);

    try {
      await Future.wait([
        gatewayA.start(),
        gatewayB.start(),
        gatewayBoard.start(),
      ]);
      expect(await incomingA.moveNext(), isTrue);
      expect(await incomingB.moveNext(), isTrue);
      expect(await incomingBoard.moveNext(), isTrue);
      expect(utf8.decode((incomingA.current.body as Snapshot).privateView),
          'hand-seat-a-0');
      expect(utf8.decode((incomingB.current.body as Snapshot).privateView),
          'hand-seat-b-0');
      expect((incomingBoard.current.body as Snapshot).privateView, isEmpty);

      final moveBaseVersion = game.stateVersion;
      await clientA.send(Envelope(
        protocolMajor: 1,
        sequence: 1,
        acknowledgement: 0,
        body: ActionRequest(
          clientActionId: 'move-1',
          baseVersion: moveBaseVersion,
          action: [1],
        ),
      ));

      // The actor receives its action receipt, filtered events and new snapshot.
      expect(await incomingA.moveNext(), isTrue);
      final receipt = incomingA.current.body as ActionResult;
      expect(receipt.accepted, isTrue);
      expect(receipt.stateVersion, game.stateVersion);
      expect(await incomingA.moveNext(), isTrue);
      final eventsA = incomingA.current.body as EventBatch;
      expect(eventsA.events.map(utf8.decode), [
        'score:1',
        'private:secret-seat-a',
      ]);
      expect(await incomingA.moveNext(), isTrue);
      final snapshotA = incomingA.current.body as Snapshot;
      expect(utf8.decode(snapshotA.publicView), 'public:1');
      expect(utf8.decode(snapshotA.privateView), 'hand-seat-a-1');

      // Player B receives public + B-only events, never A's private event.
      expect(await incomingB.moveNext(), isTrue);
      final eventsB = incomingB.current.body as EventBatch;
      expect(eventsB.events.map(utf8.decode), ['score:1']);
      expect(await incomingB.moveNext(), isTrue);
      final snapshotB = incomingB.current.body as Snapshot;
      expect(utf8.decode(snapshotB.privateView), 'hand-seat-b-1');

      // The board gets public + board-only animation, never either player's hand.
      expect(await incomingBoard.moveNext(), isTrue);
      final boardEvents = incomingBoard.current.body as EventBatch;
      expect(boardEvents.events.map(utf8.decode), [
        'score:1',
        'table-animation:deal',
      ]);
      expect(await incomingBoard.moveNext(), isTrue);
      final boardSnapshot = incomingBoard.current.body as Snapshot;
      expect(boardSnapshot.privateView, isEmpty);
      expect(boardSnapshot.legalActions, isEmpty);
      expect(utf8.decode(boardSnapshot.publicView), 'public:1');
      expect(game.status, TableSessionStatus.finished);
      expect(hub.activeConnections, 3);

      // A fresh gateway for the same authenticated player can replay the
      // unacknowledged request. The hub-scoped deduplicator returns the
      // original receipt and does not apply the action twice.
      final pairRetry = _MemoryTransport.pair();
      final retryClient = ProtocolPeer(pairRetry.$1);
      final retryGateway = hub.attachController(
        peer: ProtocolPeer(pairRetry.$2),
        playerId: 'player-a',
      );
      final retryIncoming = StreamIterator<Envelope>(retryClient.messages);
      await retryGateway.start();
      expect(await retryIncoming.moveNext(), isTrue);
      expect(
        utf8.decode((retryIncoming.current.body as Snapshot).publicView),
        'public:1',
      );
      await retryClient.send(Envelope(
        protocolMajor: 1,
        sequence: 1,
        acknowledgement: 0,
        body: ActionRequest(
          clientActionId: 'move-1',
          baseVersion: moveBaseVersion,
          action: [1],
        ),
      ));
      expect(await retryIncoming.moveNext(), isTrue);
      final duplicateReceipt = retryIncoming.current.body as ActionResult;
      expect(duplicateReceipt.accepted, isTrue);
      expect(duplicateReceipt.stateVersion, game.stateVersion);
      expect(game.state, 1);
      expect(game.stateVersion, moveBaseVersion + 1);
      expect(await retryIncoming.moveNext(), isTrue);
      expect(
        utf8.decode((retryIncoming.current.body as Snapshot).publicView),
        'public:1',
      );
      await retryIncoming.cancel();
      await retryClient.close();

      // The same session object can begin the next round. No gateway is
      // detached and the next public/private snapshots flow over existing peers.
      final finishedVersion = game.stateVersion;
      game.startNextRound(
        playerId: 'player-a',
        nextDefinition: _MultiplayerGame(),
        nowEpochMs: 106,
      );
      expect(game.table.id, 'hub-table');
      expect(game.stateVersion, finishedVersion + 1);
      expect(game.status, TableSessionStatus.playing);
      await hub.publishEvents([
        const GameEvent<Object?>(
          type: 'round-started',
          payload: {'round': 2},
          audience: PublicAudience(),
        ),
      ]);

      expect(await incomingA.moveNext(), isTrue);
      expect((incomingA.current.body as EventBatch).events.map(utf8.decode),
          ['round-started:{round: 2}']);
      expect(await incomingA.moveNext(), isTrue);
      final nextSnapshotA = incomingA.current.body as Snapshot;
      expect(utf8.decode(nextSnapshotA.publicView), 'public:0');
      expect(utf8.decode(nextSnapshotA.privateView), 'hand-seat-a-0');

      expect(await incomingB.moveNext(), isTrue);
      expect((incomingB.current.body as EventBatch).events.map(utf8.decode),
          ['round-started:{round: 2}']);
      expect(await incomingB.moveNext(), isTrue);
      final nextSnapshotB = incomingB.current.body as Snapshot;
      expect(utf8.decode(nextSnapshotB.publicView), 'public:0');
      expect(utf8.decode(nextSnapshotB.privateView), 'hand-seat-b-0');

      expect(await incomingBoard.moveNext(), isTrue);
      expect((incomingBoard.current.body as EventBatch).events.map(utf8.decode),
          ['round-started:{round: 2}']);
      expect(await incomingBoard.moveNext(), isTrue);
      final nextBoardSnapshot = incomingBoard.current.body as Snapshot;
      expect(utf8.decode(nextBoardSnapshot.publicView), 'public:0');
      expect(nextBoardSnapshot.privateView, isEmpty);
      expect(hub.activeConnections, 3);
    } finally {
      await incomingA.cancel();
      await incomingB.cancel();
      await incomingBoard.cancel();
      await hub.close();
      await clientA.close();
      await clientB.close();
      await clientBoard.close();
    }
  });
  test('restored hub returns the original receipt without reapplying a move',
      () async {
    final originalGame =
        AuthoritativeGameSession<int, _Action, int, String>.start(
      lobby: _lobby(),
      definition: _MultiplayerGame(),
      seed: 17,
      nowEpochMs: 104,
    );
    ProtocolSessionHub<int, _Action, int, String> createHub(
      AuthoritativeGameSession<int, _Action, int, String> session, {
      Map<String, Object?>? deduplicationSnapshot,
    }) =>
        ProtocolSessionHub<int, _Action, int, String>(
          session: session,
          encoder: _encoder(),
          decodeAction: (bytes) {
            if (bytes.length != 1 || bytes.single != 1) {
              throw const FormatException('Invalid action bytes.');
            }
            return _Action.increment;
          },
          nowEpochMs: () => 105,
          restoredActionDeduplicationSnapshot: deduplicationSnapshot,
        );

    final originalHub = createHub(originalGame);
    final originalPair = _MemoryTransport.pair();
    final originalClient = ProtocolPeer(originalPair.$1);
    final originalGateway = originalHub.attachController(
      peer: ProtocolPeer(originalPair.$2),
      playerId: 'player-a',
    );
    final originalIncoming = StreamIterator<Envelope>(originalClient.messages);

    ProtocolSessionHub<int, _Action, int, String>? restoredHub;
    ProtocolPeer? restoredClient;
    StreamIterator<Envelope>? restoredIncoming;
    try {
      await originalGateway.start();
      expect(await originalIncoming.moveNext(), isTrue);
      expect((originalIncoming.current.body as Snapshot).stateVersion,
          originalGame.stateVersion);

      final request = ActionRequest(
        clientActionId: 'survives-host-restart',
        baseVersion: originalGame.stateVersion,
        action: [1],
      );
      await originalClient.send(Envelope(
        protocolMajor: 1,
        sequence: 1,
        acknowledgement: 0,
        body: request,
      ));
      expect(await originalIncoming.moveNext(), isTrue);
      final originalReceipt = originalIncoming.current.body as ActionResult;
      expect(originalReceipt.accepted, isTrue);
      expect(await originalIncoming.moveNext(), isTrue);
      expect(originalIncoming.current.body, isA<EventBatch>());
      expect(await originalIncoming.moveNext(), isTrue);
      expect(
        utf8.decode((originalIncoming.current.body as Snapshot).publicView),
        'public:1',
      );
      expect(originalGame.state, 1);

      // Recreate both the authoritative session and protocol hub from the
      // same encrypted-checkpoint payloads used by host recovery.
      final gameSnapshot = originalGame.createSnapshot(
        encodeState: (state) => {'value': state},
      );
      final restoredGame =
          AuthoritativeGameSession<int, _Action, int, String>.restoreFromSnapshot(
        snapshot: gameSnapshot,
        definition: _MultiplayerGame(),
        decodeState: (state) => state['value']! as int,
      );
      restoredHub = createHub(
        restoredGame,
        deduplicationSnapshot:
            originalHub.exportActionDeduplicationSnapshot(),
      );
      final restoredPair = _MemoryTransport.pair();
      restoredClient = ProtocolPeer(restoredPair.$1);
      final restoredGateway = restoredHub.attachController(
        peer: ProtocolPeer(restoredPair.$2),
        playerId: 'player-a',
      );
      restoredIncoming = StreamIterator<Envelope>(restoredClient.messages);

      await restoredGateway.start();
      expect(await restoredIncoming.moveNext(), isTrue);
      expect(
        utf8.decode(
          (restoredIncoming.current.body as Snapshot).publicView,
        ),
        'public:1',
      );

      await restoredClient.send(Envelope(
        protocolMajor: 1,
        sequence: 1,
        acknowledgement: 0,
        body: request,
      ));
      expect(await restoredIncoming.moveNext(), isTrue);
      final restoredReceipt = restoredIncoming.current.body as ActionResult;
      expect(restoredReceipt.accepted, isTrue);
      expect(restoredReceipt.clientActionId, originalReceipt.clientActionId);
      expect(restoredReceipt.stateVersion, originalReceipt.stateVersion);
      expect(await restoredIncoming.moveNext(), isTrue);
      final duplicateSnapshot = restoredIncoming.current.body as Snapshot;
      expect(utf8.decode(duplicateSnapshot.publicView), 'public:1');
      expect(restoredGame.state, 1);
      expect(restoredGame.stateVersion, originalGame.stateVersion);
    } finally {
      await originalIncoming.cancel();
      await restoredIncoming?.cancel();
      await originalHub.close();
      await restoredHub?.close();
      await originalClient.close();
      await restoredClient?.close();
    }
  });

  test('does not acknowledge an action until checkpoint persistence completes',
      () async {
    final game = AuthoritativeGameSession<int, _Action, int, String>.start(
      lobby: _lobby(),
      definition: _MultiplayerGame(),
      seed: 23,
      nowEpochMs: 104,
    );
    final hub = ProtocolSessionHub<int, _Action, int, String>(
      session: game,
      encoder: _encoder(),
      decodeAction: (bytes) {
        if (bytes.length != 1 || bytes.single != 1) {
          throw const FormatException('Invalid action bytes.');
        }
        return _Action.increment;
      },
      nowEpochMs: () => 105,
    );
    final persistenceEntered = Completer<void>();
    final allowPersistenceToFinish = Completer<void>();
    hub.setActionPersistenceHandler(() async {
      if (!persistenceEntered.isCompleted) persistenceEntered.complete();
      await allowPersistenceToFinish.future;
    });

    final pair = _MemoryTransport.pair();
    final client = ProtocolPeer(pair.$1);
    final gateway = hub.attachController(
      peer: ProtocolPeer(pair.$2),
      playerId: 'player-a',
    );
    final incoming = StreamIterator<Envelope>(client.messages);
    try {
      await gateway.start();
      expect(await incoming.moveNext(), isTrue);
      final initial = incoming.current.body as Snapshot;
      final request = ActionRequest(
        clientActionId: 'persist-before-ack',
        baseVersion: initial.stateVersion,
        action: [1],
      );
      await client.send(Envelope(
        protocolMajor: 1,
        sequence: 1,
        acknowledgement: 0,
        body: request,
      ));

      await persistenceEntered.future;
      expect(game.state, 1);

      var receivedBeforePersistence = false;
      final receiptFuture = incoming.moveNext().then((received) {
        receivedBeforePersistence = true;
        return received;
      });
      await Future<void>.delayed(const Duration(milliseconds: 25));
      expect(receivedBeforePersistence, isFalse);

      allowPersistenceToFinish.complete();
      expect(await receiptFuture, isTrue);
      final receipt = incoming.current.body as ActionResult;
      expect(receipt.accepted, isTrue);
      expect(receipt.clientActionId, request.clientActionId);
      expect(await incoming.moveNext(), isTrue);
      expect(incoming.current.body, isA<EventBatch>());
      expect(await incoming.moveNext(), isTrue);
      expect(
        utf8.decode((incoming.current.body as Snapshot).publicView),
        'public:1',
      );
    } finally {
      if (!allowPersistenceToFinish.isCompleted) {
        allowPersistenceToFinish.complete();
      }
      await incoming.cancel();
      await hub.close();
      await client.close();
    }
  });

  test('closes the controller connection rather than acking an unpersisted move',
      () async {
    final game = AuthoritativeGameSession<int, _Action, int, String>.start(
      lobby: _lobby(),
      definition: _MultiplayerGame(),
      seed: 29,
      nowEpochMs: 104,
    );
    final hub = ProtocolSessionHub<int, _Action, int, String>(
      session: game,
      encoder: _encoder(),
      decodeAction: (_) => _Action.increment,
      nowEpochMs: () => 105,
    );
    hub.setActionPersistenceHandler(() async {
      throw StateError('disk unavailable');
    });

    final pair = _MemoryTransport.pair();
    final serverTransport = pair.$2;
    final client = ProtocolPeer(pair.$1);
    final gateway = hub.attachController(
      peer: ProtocolPeer(serverTransport),
      playerId: 'player-a',
    );
    final incoming = StreamIterator<Envelope>(client.messages);
    try {
      await gateway.start();
      expect(await incoming.moveNext(), isTrue);
      final initial = incoming.current.body as Snapshot;
      await client.send(Envelope(
        protocolMajor: 1,
        sequence: 1,
        acknowledgement: 0,
        body: ActionRequest(
          clientActionId: 'must-not-ack',
          baseVersion: initial.stateVersion,
          action: [1],
        ),
      ));

      // This in-memory transport deliberately does not propagate a close to
      // the opposite endpoint, so assert the host-side close directly rather
      // than waiting for the client stream to terminate.
      await Future<void>.delayed(const Duration(milliseconds: 25));
      expect(serverTransport.isOpen, isFalse);
      expect(game.state, 1);
      expect(game.stateVersion, initial.stateVersion + 1);
    } finally {
      await incoming.cancel();
      await hub.close();
      await client.close();
    }
  });

}
