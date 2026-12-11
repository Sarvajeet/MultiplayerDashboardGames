import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:tt_protocol/tt_protocol.dart';
import 'package:tt_transport/tt_transport.dart';
import 'package:tabletop_flutter/tabletop_controller_client.dart';
import 'package:tabletop_flutter/tabletop_controller_credentials.dart';

final class _MemoryTransport implements TransportConnection {
  _MemoryTransport._();

  static (_MemoryTransport, _MemoryTransport) pair() {
    final first = _MemoryTransport._();
    final second = _MemoryTransport._();
    first._other = second;
    second._other = first;
    return (first, second);
  }

  late final _MemoryTransport _other;
  final StreamController<Uint8List> _messages =
      StreamController<Uint8List>();
  bool _open = true;

  @override
  Stream<Uint8List> get messages => _messages.stream;

  @override
  bool get isOpen => _open;

  @override
  bool get isSecure => true;

  @override
  Future<void> send(Uint8List message) async {
    if (!_open || !_other._open) {
      throw StateError('Memory transport is closed.');
    }
    _other._messages.add(Uint8List.fromList(message));
  }

  @override
  Future<void> close({int? code, String? reason}) async {
    if (!_open) return;
    _open = false;
    await _messages.close();
  }
}

void main() {
  group('TabletopControllerClient reconnect', () {
    final credential = TabletopControllerCredential(
      hostUri: Uri.parse('wss://table.local:4567/ws'),
      certificateSha256: List<String>.filled(64, 'a').join(),
      gameId: 'hearts',
      sessionId: 'session-restored',
      seatId: 'seat-player-2',
      sessionToken: List<int>.filled(32, 4),
    );

    test('sends the saved token and accepts the rotated Welcome token',
        () async {
      final pair = _MemoryTransport.pair();
      final server = ProtocolPeer(pair.$2);
      final incoming = StreamIterator<Envelope>(server.messages);
      final rotatedToken = List<int>.filled(32, 5);
      await server.sendNext(
        protocolMajor: 1,
        acknowledgement: 0,
        body: Challenge(
          challengeId: List<int>.filled(16, 1),
          nonce: List<int>.filled(32, 2),
          sessionId: credential.sessionId,
          protocolMajor: 1,
        ),
      );

      final connecting = TabletopControllerClient.connectWithResume(
        credential: credential,
        connector: (_) async => pair.$1,
      );

      TabletopControllerClient? client;
      try {
        expect(await incoming.moveNext(), isTrue);
        final hello = incoming.current.body as Hello;
        expect(hello.sessionToken, credential.sessionToken);
        expect(hello.pairingTicketId, isEmpty);
        expect(hello.pairingProof, isEmpty);

        await server.sendNext(
          protocolMajor: 1,
          acknowledgement: incoming.current.sequence,
          body: Welcome(
            sessionId: credential.sessionId,
            seatId: credential.seatId,
            sessionToken: rotatedToken,
            stateVersion: 22,
          ),
        );

        client = await connecting;
        expect(client.welcome.sessionId, credential.sessionId);
        expect(client.welcome.seatId, credential.seatId);
        expect(client.welcome.sessionToken, rotatedToken);
        expect(client.welcome.stateVersion, 22);

        await client.submitAction(
          baseVersion: 22,
          encodedAction: [1, 2, 3],
          clientActionId: 'stable-replay-id',
        );
        expect(await incoming.moveNext(), isTrue);
        final replayable = incoming.current.body as ActionRequest;
        expect(replayable.clientActionId, 'stable-replay-id');
        expect(replayable.baseVersion, 22);
        expect(replayable.action, [1, 2, 3]);
      } finally {
        await incoming.cancel();
        if (client != null) await client.close();
        await server.close();
      }
    });

    test('refuses to send a token to a different table session', () async {
      final pair = _MemoryTransport.pair();
      final server = ProtocolPeer(pair.$2);
      const wrongSession = 'another-table';
      await server.sendNext(
        protocolMajor: 1,
        acknowledgement: 0,
        body: Challenge(
          challengeId: List<int>.filled(16, 7),
          nonce: List<int>.filled(32, 8),
          sessionId: wrongSession,
          protocolMajor: 1,
        ),
      );

      await expectLater(
        TabletopControllerClient.connectWithResume(
          credential: credential,
          connector: (_) async => pair.$1,
        ),
        throwsStateError,
      );
      await server.close();
    });
  });
}
