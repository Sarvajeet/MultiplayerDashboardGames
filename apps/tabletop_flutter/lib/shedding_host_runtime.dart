import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'package:tt_catalogue/tt_catalogue.dart';
import 'package:tt_engine/tt_engine.dart';
import 'package:tt_protocol/tt_protocol.dart';
import 'package:tt_shedding/tt_shedding.dart';

import 'tabletop_host_security.dart';

/// One-time QR invite for a seat at a hosted shedding-family table.
final class SheddingSeatInvite {
  const SheddingSeatInvite({
    required this.seat,
    required this.payload,
    required this.expiresAtEpochMs,
  });

  final SessionSeat seat;
  final String payload;
  final int expiresAtEpochMs;
}

/// Starts an authoritative shedding game and exposes its authenticated host.
///
/// The app owns presentation and certificate provisioning. The networking
/// layer remains generic: this class only composes the shedding codec with the
/// shared protocol host and authoritative game session.
final class SheddingHostRuntime {
  SheddingHostRuntime._({
    required this.session,
    required this.host,
    required this.hostUri,
    required this.certificateSha256,
  });

  final AuthoritativeGameSession<
      SheddingState, SheddingAction, SheddingPublicView, SheddingPrivateView>
      session;
  final ProtocolTableHost<
      SheddingState, SheddingAction, SheddingPublicView, SheddingPrivateView>
      host;
  final Uri hostUri;
  final String certificateSha256;

  List<SheddingSeatInvite>? _seatInvites;

  static SecurityContext securityContextFromPem({
    required String certificatePem,
    required String privateKeyPem,
  }) =>
      TabletopHostSecurity.securityContextFromPem(
        certificatePem: certificatePem,
        privateKeyPem: privateKeyPem,
      );

  static String certificateFingerprint(String certificatePem) =>
      TabletopHostSecurity.certificateFingerprint(certificatePem);

  /// Creates the deterministic session structure before any socket is bound.
  /// All selected seats are marked ready because this host starts a game
  /// directly from the lobby's selected player count.
  static AuthoritativeGameSession<
      SheddingState, SheddingAction, SheddingPublicView, SheddingPrivateView>
      createSession({
    required SheddingGameLaunch launch,
    required int playerCount,
    int seed = 1,
    int nowEpochMs = 1,
    String? sessionId,
  }) {
    if (playerCount < launch.info.minPlayers ||
        playerCount > launch.info.maxPlayers) {
      throw ArgumentError(
        '${launch.info.name} supports ${launch.info.minPlayers} to '
        '${launch.info.maxPlayers} players.',
      );
    }
    const hostPlayerId = 'player-1';
    final table = TableSession(
      id: sessionId ?? TabletopHostSecurity.createSessionId(),
      gameId: launch.info.id,
      hostPlayerId: hostPlayerId,
      config: launch.config,
      seats: List<SessionSeat>.generate(
        playerCount,
        (index) => SessionSeat(
          id: 'seat-${index + 1}',
          playerId: 'player-${index + 1}',
          displayName: 'Player ${index + 1}',
          isReady: true,
        ),
        growable: false,
      ),
      createdAtEpochMs: nowEpochMs,
      updatedAtEpochMs: nowEpochMs,
    );
    return AuthoritativeGameSession<
        SheddingState, SheddingAction, SheddingPublicView,
        SheddingPrivateView>.start(
      lobby: table,
      definition: launch.game,
      seed: seed,
      nowEpochMs: nowEpochMs,
    );
  }

  static Future<SheddingHostRuntime> start({
    required SheddingGameLaunch launch,
    required int playerCount,
    required SecurityContext securityContext,
    required String certificateSha256,
    required String advertisedHost,
    InternetAddress? bindAddress,
    int port = 0,
    String path = '/ws',
    int? seed,
  }) async {
    final fingerprint =
        TabletopHostSecurity.normalizeFingerprint(certificateSha256);
    final now = DateTime.now().millisecondsSinceEpoch;
    final gameSession = createSession(
      launch: launch,
      playerCount: playerCount,
      seed: seed ?? Random.secure().nextInt(0x7fffffff),
      nowEpochMs: now,
    );
    final protocolHost = await ProtocolTableHost.bind<
        SheddingState, SheddingAction, SheddingPublicView, SheddingPrivateView>(
      session: gameSession,
      encoder: const ProtocolViewEncoder<
          SheddingPublicView, SheddingPrivateView, SheddingAction>(
        publicView: SheddingWireCodec.encodePublicView,
        privateView: SheddingWireCodec.encodePrivateView,
        legalAction: SheddingWireCodec.encodeLegalAction,
        stage: SheddingWireCodec.encodeStage,
        event: SheddingWireCodec.encodeEvent,
      ),
      decodeAction: SheddingWireCodec.decodeAction,
      nowEpochMs: () => DateTime.now().millisecondsSinceEpoch,
      address: bindAddress ?? InternetAddress.anyIPv4,
      port: port,
      path: path,
      securityContext: securityContext,
      requireTls: true,
    );
    final uri = Uri(
      scheme: 'wss',
      host: advertisedHost,
      port: protocolHost.port,
      path: path,
    );
    return SheddingHostRuntime._(
      session: gameSession,
      host: protocolHost,
      hostUri: uri,
      certificateSha256: fingerprint,
    );
  }

  /// Creates one-time seat tickets once and reuses their QR payloads until
  /// the screen is closed. A payload is a credential and must stay private.
  List<SheddingSeatInvite> createSeatInvites() {
    final cached = _seatInvites;
    if (cached != null) return cached;
    final now = DateTime.now().millisecondsSinceEpoch;
    final invites = session.table.seats.map((seat) {
      final invite = host.invitePlayer(
        playerId: seat.playerId,
        nowEpochMs: now,
      );
      return SheddingSeatInvite(
        seat: seat,
        payload: jsonEncode({
          ...invite.qrPayload,
          'hostUri': hostUri.toString(),
          'certificateSha256': certificateSha256,
        }),
        expiresAtEpochMs: invite.expiresAtEpochMs,
      );
    }).toList(growable: false);
    _seatInvites = invites;
    return invites;
  }

  /// Issues a fresh five-minute ticket for each seat without restarting the game.
  List<SheddingSeatInvite> refreshSeatInvites() {
    _seatInvites = null;
    return createSeatInvites();
  }

  Future<void> close() => host.close();
}

