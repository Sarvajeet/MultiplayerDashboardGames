import 'dart:typed_data';

import 'package:test/test.dart';
import 'package:tt_engine/tt_engine.dart';
import 'package:tt_protocol/tt_protocol.dart';
import 'package:tt_transport/tt_transport.dart';

class _NoopTransport implements TransportConnection {
  @override
  Stream<Uint8List> get messages => const Stream<Uint8List>.empty();

  @override
  bool get isOpen => true;

  @override
  bool get isSecure => false;

  @override
  Future<void> send(Uint8List message) async {}

  @override
  Future<void> close({int? code, String? reason}) async {}
}

enum _Action { increment }

class _TinyGame implements GameDefinition<int, _Action, int, String> {
  @override
  GameInfo get info => const GameInfo(
        id: 'tiny',
        name: 'Tiny Game',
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
  ) =>
      Applied(state + 1);

  @override
  int publicView(int state) => state;

  @override
  String privateView(int state, SeatId seat) => '$seat:$state';

  @override
  Outcome? outcome(int state) => null;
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

AuthoritativeGameSession<int, _Action, int, String> _game() =>
    AuthoritativeGameSession<int, _Action, int, String>.start(
      lobby: _readyLobby(),
      definition: _TinyGame(),
      seed: 7,
      nowEpochMs: 104,
    );

void main() {
  test('maps protocol actions into authoritative receipts and rejects stale versions', () {
    final game = _game();
    final endpoint = AuthoritativeActionEndpoint<int, _Action, int, String>(
      peer: ProtocolPeer(_NoopTransport()),
      session: game,
      playerId: 'player-host',
      decodeAction: (bytes) {
        if (bytes.length != 1 || bytes.single != 1) {
          throw const FormatException('Unknown action payload.');
        }
        return _Action.increment;
      },
      nowEpochMs: () => 105,
    );

    final baseVersion = game.stateVersion;
    final accepted = endpoint.processActionRequest(ActionRequest(
      clientActionId: 'increment-1',
      baseVersion: baseVersion,
      action: [1],
    ));

    expect(accepted.accepted, isTrue);
    expect(accepted.clientActionId, 'increment-1');
    expect(accepted.stateVersion, baseVersion + 1);
    expect(game.state, 1);

    final stale = endpoint.processActionRequest(ActionRequest(
      clientActionId: 'increment-stale',
      baseVersion: baseVersion,
      action: [1],
    ));

    expect(stale.accepted, isFalse);
    expect(stale.reasonCode, RejectReason.staleVersion.name);
    expect(stale.stateVersion, baseVersion + 1);
    expect(game.state, 1);
  });

  test('rejects malformed game action bytes without changing state', () {
    final game = _game();
    final endpoint = AuthoritativeActionEndpoint<int, _Action, int, String>(
      peer: ProtocolPeer(_NoopTransport()),
      session: game,
      playerId: 'player-host',
      decodeAction: (_) => throw const FormatException('bad bytes'),
      nowEpochMs: () => 105,
    );

    final result = endpoint.processActionRequest(ActionRequest(
      clientActionId: 'bad-action',
      baseVersion: game.stateVersion,
      action: [255],
    ));

    expect(result.accepted, isFalse);
    expect(result.reasonCode, 'invalidActionPayload');
    expect(game.state, 0);
    expect(game.stateVersion, 4);
  });


  test('retries across endpoint instances return the original receipt once', () {
    final game = _game();
    final deduplicator = ActionRequestDeduplicator();
    AuthoritativeActionEndpoint<int, _Action, int, String> endpoint() =>
        AuthoritativeActionEndpoint<int, _Action, int, String>(
          peer: ProtocolPeer(_NoopTransport()),
          session: game,
          playerId: 'player-host',
          deduplicator: deduplicator,
          decodeAction: (bytes) {
            if (bytes.length != 1 || bytes.single != 1) {
              throw const FormatException('bad action');
            }
            return _Action.increment;
          },
          nowEpochMs: () => 105,
        );

    final firstEndpoint = endpoint();
    final retryEndpoint = endpoint();
    final request = ActionRequest(
      clientActionId: 'retry-safe-1',
      baseVersion: game.stateVersion,
      action: [1],
    );

    final first = firstEndpoint.processDetailedActionRequest(request);
    final retry = retryEndpoint.processDetailedActionRequest(request);

    expect(first.result.accepted, isTrue);
    expect(first.isDuplicate, isFalse);
    expect(retry.result.accepted, isTrue);
    expect(retry.isDuplicate, isTrue);
    expect(retry.result.stateVersion, first.result.stateVersion);
    expect(game.state, 1);
    expect(game.stateVersion, 4);

    final conflictingReuse = retryEndpoint.processDetailedActionRequest(
      ActionRequest(
        clientActionId: 'retry-safe-1',
        baseVersion: request.baseVersion,
        action: [2],
      ),
    );
    expect(conflictingReuse.result.accepted, isFalse);
    expect(conflictingReuse.result.reasonCode, 'duplicateActionIdConflict');
    expect(conflictingReuse.isDuplicate, isTrue);
    expect(game.state, 1);
  });

}
