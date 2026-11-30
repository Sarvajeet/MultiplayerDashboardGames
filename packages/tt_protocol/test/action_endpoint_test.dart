import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:test/test.dart';
import 'package:tt_engine/tt_engine.dart';
import 'package:tt_protocol/tt_protocol.dart';
import 'package:tt_transport/tt_transport.dart';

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

void main() {
  test('routes actions through the authoritative session and returns receipts',
      () async {
    final game = AuthoritativeGameSession<int, _Action, int, String>.start(
      lobby: _readyLobby(),
      definition: _TinyGame(),
      seed: 7,
      nowEpochMs: 104,
    );
    final accepted = Completer<TransportConnection>();
    final host = await WebSocketHost.bind(
      address: InternetAddress.loopbackIPv4,
      onConnection: accepted.complete,
    );
    final clientTransport = await WebSocketClient.connect(
      Uri(
        scheme: 'ws',
        host: InternetAddress.loopbackIPv4.address,
        port: host.port,
        path: '/ws',
      ),
    );
    final serverTransport = await accepted.future.timeout(
      const Duration(seconds: 3),
    );
    final client = ProtocolPeer(clientTransport);
    final server = ProtocolPeer(serverTransport);
    final endpoint = AuthoritativeActionEndpoint<int, _Action, int, String>(
      peer: server,
      session: game,
      playerId: 'player-host',
      decodeAction: (bytes) {
        if (bytes.length != 1 || bytes.single != 1) {
          throw const FormatException('Unknown action payload.');
        }
        return _Action.increment;
      },
      nowEpochMs: () => 105,
    )..start();

    try {
      final initialVersion = game.stateVersion;
      final acceptedReply = client.messages
          .where((message) => message.body is ActionResult)
          .map((message) => message.body as ActionResult)
          .first;
      await client.send(Envelope(
        protocolMajor: 1,
        sequence: 1,
        acknowledgement: 0,
        body: ActionRequest(
          clientActionId: 'increment-1',
          baseVersion: initialVersion,
          action: Uint8List.fromList([1]),
        ),
      ));

      final success = await acceptedReply.timeout(const Duration(seconds: 3));
      expect(success.clientActionId, 'increment-1');
      expect(success.accepted, isTrue);
      expect(success.stateVersion, initialVersion + 1);
      expect(game.state, 1);

      final staleReply = client.messages
          .where((message) => message.body is ActionResult)
          .map((message) => message.body as ActionResult)
          .first;
      await client.send(Envelope(
        protocolMajor: 1,
        sequence: 2,
        acknowledgement: 1,
        body: ActionRequest(
          clientActionId: 'increment-stale',
          baseVersion: initialVersion,
          action: Uint8List.fromList([1]),
        ),
      ));

      final rejected = await staleReply.timeout(const Duration(seconds: 3));
      expect(rejected.accepted, isFalse);
      expect(rejected.reasonCode, RejectReason.staleVersion.name);
      expect(game.state, 1);
    } finally {
      await endpoint.close();
      await client.close();
      await server.close();
      await host.close();
    }
  });

  test('converts malformed game action bytes into a protocol rejection',
      () async {
    final game = AuthoritativeGameSession<int, _Action, int, String>.start(
      lobby: _readyLobby(),
      definition: _TinyGame(),
      seed: 7,
      nowEpochMs: 104,
    );
    final accepted = Completer<TransportConnection>();
    final host = await WebSocketHost.bind(
      address: InternetAddress.loopbackIPv4,
      onConnection: accepted.complete,
    );
    final clientTransport = await WebSocketClient.connect(
      Uri(
        scheme: 'ws',
        host: InternetAddress.loopbackIPv4.address,
        port: host.port,
        path: '/ws',
      ),
    );
    final serverTransport = await accepted.future.timeout(
      const Duration(seconds: 3),
    );
    final client = ProtocolPeer(clientTransport);
    final server = ProtocolPeer(serverTransport);
    final endpoint = AuthoritativeActionEndpoint<int, _Action, int, String>(
      peer: server,
      session: game,
      playerId: 'player-host',
      decodeAction: (_) => throw const FormatException('bad bytes'),
      nowEpochMs: () => 105,
    )..start();

    try {
      final reply = client.messages
          .where((message) => message.body is ActionResult)
          .map((message) => message.body as ActionResult)
          .first;
      await client.send(Envelope(
        protocolMajor: 1,
        sequence: 1,
        acknowledgement: 0,
        body: ActionRequest(
          clientActionId: 'bad-action',
          baseVersion: game.stateVersion,
          action: [255],
        ),
      ));
      final result = await reply.timeout(const Duration(seconds: 3));

      expect(result.accepted, isFalse);
      expect(result.reasonCode, 'invalidActionPayload');
      expect(game.state, 0);
      expect(game.stateVersion, 4);
    } finally {
      await endpoint.close();
      await client.close();
      await server.close();
      await host.close();
    }
  });
}
