import 'dart:async';
import 'dart:io';

import 'package:tt_engine/tt_engine.dart';

import 'action_endpoint.dart';
import 'envelope.dart';
import 'pairing_authority.dart';
import 'pairing_server.dart';
import 'session_gateway.dart';
import 'session_hub.dart';
import 'session_projector.dart';

typedef ProtocolControllerConnectedHandler<S, A, PV, IV> = FutureOr<void>
    Function(
  AuthenticatedProtocolConnection connection,
  ProtocolSessionGateway<S, A, PV, IV> gateway,
);

/// Host-side assembly of pairing, authoritative session fanout and WebSockets.
///
/// The host app creates one instance for a table. Phone controllers receive
/// one-time invites and join the TLS-first pairing endpoint. Authenticated
/// connections are automatically attached to the shared session hub. The
/// local board can attach directly without a network hop.
final class ProtocolTableHost<S, A, PV, IV> {
  ProtocolTableHost._({
    required this.session,
    required this.pairingAuthority,
    required this.hub,
    required this.pairingServer,
  });

  static Future<ProtocolTableHost<S, A, PV, IV>> bind<S, A, PV, IV>({
    required AuthoritativeGameSession<S, A, PV, IV> session,
    required ProtocolViewEncoder<PV, IV, A> encoder,
    required ProtocolActionDecoder<A> decodeAction,
    required int Function() nowEpochMs,
    int Function()? nowMicros,
    PairingRandomBytes? randomBytes,
    PairingAuthority? restoredPairingAuthority,
    Map<String, Object?>? restoredActionDeduplicationSnapshot,
    InternetAddress? address,
    int port = 0,
    String path = '/ws',
    SecurityContext? securityContext,
    bool requireTls = true,
    Duration? pingInterval = const Duration(seconds: 20),
    ProtocolControllerConnectedHandler<S, A, PV, IV>? onControllerConnected,
    int protocolMajor = 1,
  }) async {
    final authority = restoredPairingAuthority ??
        PairingAuthority(
          sessionId: session.table.id,
          protocolMajor: protocolMajor,
          randomBytes: randomBytes,
        );
    if (authority.sessionId != session.table.id ||
        authority.protocolMajor != protocolMajor) {
      throw ArgumentError(
        'Restored pairing authority does not belong to this table/protocol.',
      );
    }
    final hub = ProtocolSessionHub<S, A, PV, IV>(
      session: session,
      encoder: encoder,
      decodeAction: decodeAction,
      nowEpochMs: nowEpochMs,
      nowMicros: nowMicros,
      protocolMajor: protocolMajor,
      restoredActionDeduplicationSnapshot:
          restoredActionDeduplicationSnapshot,
    );
    final server = await ProtocolPairingServer.bind(
      authority: authority,
      nowEpochMs: nowEpochMs,
      stateVersion: () => session.stateVersion,
      address: address,
      port: port,
      path: path,
      securityContext: securityContext,
      requireTls: requireTls,
      pingInterval: pingInterval,
      onAuthenticated: (connection) async {
        final gateway = hub.attachController(
          peer: connection.peer,
          playerId: connection.playerId,
          incomingMessages: connection.messages,
        );
        await gateway.start();
        await onControllerConnected?.call(connection, gateway);
      },
    );
    return ProtocolTableHost<S, A, PV, IV>._(
      session: session,
      pairingAuthority: authority,
      hub: hub,
      pairingServer: server,
    );
  }

  final AuthoritativeGameSession<S, A, PV, IV> session;
  final PairingAuthority pairingAuthority;
  final ProtocolSessionHub<S, A, PV, IV> hub;
  final ProtocolPairingServer pairingServer;

  int get port => pairingServer.port;
  bool get isSecure => pairingServer.isSecure;
  bool get isOpen => pairingServer.isOpen && !hub.isClosed;
  int get activeConnections => hub.activeConnections;

  /// Creates a one-time invite for an existing player seat.
  PairingInvite invitePlayer({
    required String playerId,
    required int nowEpochMs,
  }) {
    final seat = session.table.seatForPlayer(playerId);
    if (seat == null) {
      throw ArgumentError('Player is not seated in this table.');
    }
    return pairingAuthority.createInvite(
      playerId: playerId,
      seatId: seat.id,
      nowEpochMs: nowEpochMs,
    );
  }

  /// Attaches the local TV/tablet board directly to the shared hub.
  Future<ProtocolSessionGateway<S, A, PV, IV>> attachBoard({
    required ProtocolPeer peer,
  }) async {
    final gateway = hub.attachBoard(peer: peer);
    await gateway.start();
    return gateway;
  }

  /// Broadcasts timer- or host-generated events to all active views.
  Future<void> publishEvents(Iterable<GameEvent<Object?>> events) =>
      hub.publishEvents(events);

  Future<void> close() async {
    await pairingServer.close();
    await hub.close();
  }
}
