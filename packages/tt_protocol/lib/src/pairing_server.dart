import 'dart:async';
import 'dart:io';

import 'package:tt_transport/tt_transport.dart';

import 'envelope.dart';
import 'pairing_authority.dart';
import 'pairing_handshake.dart';

typedef ProtocolAuthenticatedConnectionHandler = FutureOr<void> Function(
  AuthenticatedProtocolConnection connection,
);

/// A peer whose player and seat identities have been established by pairing.
final class AuthenticatedProtocolConnection {
  const AuthenticatedProtocolConnection({
    required this.peer,
    required this.messages,
    required this.identity,
  });

  final ProtocolPeer peer;
  final Stream<Envelope> messages;
  final AuthenticatedSession identity;

  String get playerId => identity.playerId;
  String get seatId => identity.seatId;
  Welcome get welcome => identity.welcome;

  Future<void> close({int? code, String? reason}) =>
      peer.close(code: code, reason: reason);
}

/// Binds a WebSocket listener and performs the pairing handshake on each peer.
///
/// TLS is required by default. Set [requireTls] to false only for loopback
/// tests or explicitly trusted local development. The callback receives an
/// authenticated identity and the handshake-owned message stream, which can
/// be passed directly to [ProtocolSessionGateway].
final class ProtocolPairingServer {
  ProtocolPairingServer._({
    required WebSocketHost host,
    required this.authority,
    required this.onAuthenticated,
    required this.nowEpochMs,
    required this.stateVersion,
    required this.requireTls,
  }) : _host = host;

  static Future<ProtocolPairingServer> bind({
    required PairingAuthority authority,
    required ProtocolAuthenticatedConnectionHandler onAuthenticated,
    required int Function() nowEpochMs,
    int Function()? stateVersion,
    InternetAddress? address,
    int port = 0,
    String path = '/ws',
    SecurityContext? securityContext,
    bool requireTls = true,
    Duration? pingInterval = const Duration(seconds: 20),
  }) async {
    if (requireTls && securityContext == null) {
      throw ArgumentError(
        'A TLS SecurityContext is required unless requireTls is false.',
      );
    }

    late final ProtocolPairingServer server;
    final host = await WebSocketHost.bind(
      address: address,
      port: port,
      path: path,
      securityContext: securityContext,
      pingInterval: pingInterval,
      onConnection: (transport) {
        unawaited(server._accept(transport));
      },
    );
    server = ProtocolPairingServer._(
      host: host,
      authority: authority,
      onAuthenticated: onAuthenticated,
      nowEpochMs: nowEpochMs,
      stateVersion: stateVersion ?? (() => 0),
      requireTls: requireTls,
    );
    return server;
  }

  final WebSocketHost _host;
  final PairingAuthority authority;
  final ProtocolAuthenticatedConnectionHandler onAuthenticated;
  final int Function() nowEpochMs;
  final int Function() stateVersion;
  final bool requireTls;

  final Set<ProtocolPeer> _peers = {};
  final Set<ProtocolPairingHandshake> _handshakes = {};
  final StreamController<Object> _errors = StreamController<Object>();
  bool _closed = false;

  int get port => _host.port;
  bool get isOpen => !_closed && _host.isOpen;
  bool get isSecure => _host.isSecure;
  int get activeConnections => _peers.length;
  Stream<Object> get errors => _errors.stream;

  Future<void> _accept(TransportConnection transport) async {
    if (_closed) {
      await transport.close(
        code: 1001,
        reason: 'Pairing server is shutting down',
      );
      return;
    }
    if (requireTls && !transport.isSecure) {
      await transport.close(
        code: 1008,
        reason: 'TLS is required',
      );
      return;
    }

    final peer = ProtocolPeer(transport);
    _peers.add(peer);
    unawaited(peer.done.then((_) => _peers.remove(peer)));

    late final ProtocolPairingHandshake handshake;
    handshake = ProtocolPairingHandshake(
      peer: peer,
      authority: authority,
      nowEpochMs: nowEpochMs,
      stateVersion: stateVersion(),
      protocolMajor: authority.protocolMajor,
      onAuthenticated: (identity) async {
        final connection = AuthenticatedProtocolConnection(
          peer: peer,
          messages: handshake.authenticatedMessages,
          identity: identity,
        );
        await onAuthenticated(connection);
      },
    );
    _handshakes.add(handshake);
    unawaited(peer.done.then((_) => _handshakes.remove(handshake)));

    try {
      await handshake.start();
    } catch (error, stackTrace) {
      if (!_errors.isClosed) _errors.add(error);
      if (!_errors.isClosed) _errors.add(stackTrace);
      await handshake.close(
        code: 1011,
        reason: 'Could not start pairing handshake',
      );
    }
  }

  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    await _host.close();
    final peers = List<ProtocolPeer>.of(_peers);
    await Future.wait(peers.map((peer) => peer.close(
          code: 1001,
          reason: 'Pairing server shutting down',
        )));
    final handshakes = List<ProtocolPairingHandshake>.of(_handshakes);
    await Future.wait(handshakes.map((handshake) => handshake.close()));
    _peers.clear();
    _handshakes.clear();
    if (!_errors.isClosed) unawaited(_errors.close());
  }
}
