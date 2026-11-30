import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:test/test.dart';
import 'package:tt_protocol/tt_protocol.dart';
import 'package:tt_transport/tt_transport.dart';

class _FakeTransport implements TransportConnection {
  final StreamController<Uint8List> _messages =
      StreamController<Uint8List>();
  bool _open = true;
  bool closeCalled = false;
  final Completer<void> closed = Completer<void>();

  @override
  Stream<Uint8List> get messages => _messages.stream;

  @override
  bool get isOpen => _open;

  @override
  bool get isSecure => false;

  void push(Uint8List bytes) => _messages.add(bytes);

  @override
  Future<void> send(Uint8List message) async => push(message);

  @override
  Future<void> close({int? code, String? reason}) async {
    if (!_open) return;
    _open = false;
    closeCalled = true;
    if (!closed.isCompleted) closed.complete();
    unawaited(_messages.close());
  }
}

Envelope _envelope(ProtocolBody body) => Envelope(
      protocolMajor: 1,
      sequence: 21,
      acknowledgement: 17,
      body: body,
    );

void main() {
  group('EnvelopeCodec', () {
    test('round-trips action requests and protobuf wire format', () {
      final envelope = _envelope(ActionRequest(
        clientActionId: 'move-123',
        baseVersion: 42,
        action: [0, 1, 2, 255],
        estimatedHostTimeMicros: -1500,
      ));
      final bytes = EnvelopeCodec.encode(envelope);
      final decoded = EnvelopeCodec.decode(bytes);

      expect(decoded.protocolMajor, 1);
      expect(decoded.sequence, 21);
      expect(decoded.acknowledgement, 17);
      final body = decoded.body as ActionRequest;
      expect(body.clientActionId, 'move-123');
      expect(body.baseVersion, 42);
      expect(body.action, [0, 1, 2, 255]);
      expect(body.estimatedHostTimeMicros, -1500);
      expect(bytes.take(6), [8, 1, 16, 21, 24, 17]);
    });

    test('round-trips every envelope body variant', () {
      final bodies = <ProtocolBody>[
        Hello(
          clientVersion: '0.1.0',
          minProtocolMajor: 1,
          maxProtocolMajor: 2,
          pairingProof: [4, 5, 6],
          pairingTicketId: 'ticket-1',
          challengeId: [7, 8, 9],
        ),
        Challenge(
          challengeId: [1, 2, 3],
          nonce: List<int>.generate(32, (index) => index),
          sessionId: 'room-1',
          protocolMajor: 1,
        ),
        Hello(
          clientVersion: '0.1.0',
          minProtocolMajor: 1,
          maxProtocolMajor: 1,
          sessionToken: [6, 5, 4],
        ),
        Welcome(
          sessionId: 'room-1',
          seatId: 'seat-2',
          sessionToken: [9, 8, 7],
          stateVersion: 5,
        ),
        ActionRequest(
          clientActionId: 'a1',
          baseVersion: 3,
          action: [1, 2],
          estimatedHostTimeMicros: 25,
        ),
        ActionResult(
          clientActionId: 'a1',
          stateVersion: 4,
          accepted: false,
          reasonCode: 'staleVersion',
          message: 'Refresh',
        ),
        Snapshot(
          stateVersion: 5,
          publicView: [1],
          privateView: [2],
          legalActions: [[3], [4, 5]],
          stage: [6],
        ),
        EventBatch(
          stateVersion: 6,
          events: [[1, 2], [3]],
          legalActions: [[4]],
          stage: [5],
        ),
        Ping(100),
        Pong(clientTimestampMicros: 100, hostTimestampMicros: 110),
        Notice(
          kind: 'info',
          localizationKey: 'player.joined',
          arguments: ['Alex', 'Blue'],
        ),
        Emote('thumbs-up'),
        const RequestSnapshot(reason: 'sequence-gap'),
      ];

      for (final body in bodies) {
        final original = _envelope(body);
        final decoded = EnvelopeCodec.decode(EnvelopeCodec.encode(original));
        expect(decoded.protocolMajor, original.protocolMajor);
        expect(decoded.sequence, original.sequence);
        expect(decoded.acknowledgement, original.acknowledgement);
        expect(decoded.body.runtimeType, body.runtimeType);
      }
    });

    test('rejects envelopes without exactly one body', () {
      expect(() => EnvelopeCodec.decode([8, 1]), throwsFormatException);
      expect(
        () => EnvelopeCodec.decode([8, 1, 0x52, 0, 0x5a, 0]),
        throwsFormatException,
      );
    });

    test('skips unknown protobuf fields', () {
      final valid = EnvelopeCodec.encode(_envelope(const RequestSnapshot()));
      final decoded = EnvelopeCodec.decode([...valid, 0x28, 0x7b]);
      expect(decoded.body, isA<RequestSnapshot>());
      expect(decoded.sequence, 21);
    });

    test('rejects malformed, truncated and unsafe integer payloads', () {
      expect(
        () => EnvelopeCodec.decode([8, 1, 0x52, 3, 1]),
        throwsFormatException,
      );
      expect(
        () => Envelope(
          protocolMajor: 1,
          sequence: 0x20000000000000,
          acknowledgement: 0,
          body: const RequestSnapshot(),
        ),
        throwsArgumentError,
      );
      expect(
        () => ActionRequest(clientActionId: 'x', baseVersion: 0, action: []),
        throwsArgumentError,
      );
    });
  });

  group('ProtocolPeer', () {
    test('exchanges typed envelopes over WebSocket', () async {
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

      try {
        final received = server.messages.first;
        await client.send(_envelope(Emote('wave')));
        expect((await received).body, isA<Emote>());
        final response = client.messages.first;
        await server.send(_envelope(Ping(1234)));
        expect((await response).body, isA<Ping>());
      } finally {
        await client.close();
        await server.close();
        await host.close();
      }
    });

    test('rejects unsupported protocol major versions', () async {
      final transport = _FakeTransport();
      final peer = ProtocolPeer(
        transport,
        supportedProtocolMajors: const {1},
      );
      final rejected = Completer<Object>();
      final subscription = peer.messages.listen(
        (_) {},
        onError: (Object error) {
          if (!rejected.isCompleted) rejected.complete(error);
        },
      );

      transport.push(EnvelopeCodec.encode(Envelope(
        protocolMajor: 2,
        sequence: 1,
        acknowledgement: 0,
        body: const RequestSnapshot(),
      )));

      final error = await rejected.future.timeout(
        const Duration(seconds: 2),
      );
      expect(error, isA<FormatException>());
      await transport.closed.future.timeout(const Duration(seconds: 2));
      expect(transport.closeCalled, isTrue);

      await subscription.cancel();
      await peer.close();
    });
  });
}
