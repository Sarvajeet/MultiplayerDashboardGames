import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:test/test.dart';
import 'package:tt_transport/tt_transport.dart';

void main() {
  group('WebSocket transport', () {
    test('exchanges binary frames in both directions', () async {
      final accepted = Completer<TransportConnection>();
      final host = await WebSocketHost.bind(
        address: InternetAddress.loopbackIPv4,
        onConnection: accepted.complete,
      );
      final client = await WebSocketClient.connect(
        Uri(
          scheme: 'ws',
          host: InternetAddress.loopbackIPv4.address,
          port: host.port,
          path: '/ws',
        ),
      );
      final serverPeer = await accepted.future.timeout(
        const Duration(seconds: 3),
      );

      try {
        expect(host.isOpen, isTrue);
        expect(serverPeer.isSecure, isFalse);

        final serverReceive = serverPeer.messages.first;
        await client.send(Uint8List.fromList([1, 2, 3, 255]));
        expect(await serverReceive, orderedEquals([1, 2, 3, 255]));

        final clientReceive = client.messages.first;
        await serverPeer.send(Uint8List.fromList([9, 8, 7]));
        expect(await clientReceive, orderedEquals([9, 8, 7]));
      } finally {
        await client.close();
        await host.close();
      }
    });

    test('rejects non-WebSocket paths and oversized outgoing frames', () async {
      final accepted = Completer<TransportConnection>();
      final host = await WebSocketHost.bind(
        address: InternetAddress.loopbackIPv4,
        maxFrameBytes: 2,
        onConnection: accepted.complete,
      );
      final client = await WebSocketClient.connect(
        Uri(
          scheme: 'ws',
          host: InternetAddress.loopbackIPv4.address,
          port: host.port,
          path: '/ws',
        ),
        maxFrameBytes: 2,
      );
      final peer = await accepted.future.timeout(
        const Duration(seconds: 3),
      );

      try {
        await expectLater(
          client.send(Uint8List.fromList([1, 2, 3])),
          throwsArgumentError,
        );
        expect(
          WebSocketClient.connect(
            Uri(
              scheme: 'http',
              host: InternetAddress.loopbackIPv4.address,
              port: host.port,
            ),
          ),
          throwsArgumentError,
        );
        expect(peer.isOpen, isTrue);
      } finally {
        await client.close();
        await host.close();
      }
    });

    test('closes established peers when the host shuts down', () async {
      final accepted = Completer<TransportConnection>();
      final host = await WebSocketHost.bind(
        address: InternetAddress.loopbackIPv4,
        onConnection: accepted.complete,
      );
      final client = await WebSocketClient.connect(
        Uri(
          scheme: 'ws',
          host: InternetAddress.loopbackIPv4.address,
          port: host.port,
          path: '/ws',
        ),
      );
      final peer = await accepted.future.timeout(
        const Duration(seconds: 3),
      );

      await host.close();
      expect(peer.isOpen, isFalse);
      expect(client.isOpen, isFalse);
      await client.close();
    });
  });
}
