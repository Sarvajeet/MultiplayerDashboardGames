import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:tt_catalogue/tt_catalogue.dart';
import 'package:tt_engine/tt_engine.dart';
import 'package:tt_protocol/tt_protocol.dart';
import 'package:tt_shedding/tt_shedding.dart';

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
  }) {
    if (!certificatePem.contains('BEGIN CERTIFICATE') ||
        !privateKeyPem.contains('BEGIN')) {
      throw const FormatException(
        'Provide a PEM certificate and its matching private key.',
      );
    }
    return SecurityContext()
      ..useCertificateChainBytes(Uint8List.fromList(utf8.encode(certificatePem)))
      ..usePrivateKeyBytes(Uint8List.fromList(utf8.encode(privateKeyPem)));
  }

  static String certificateFingerprint(String certificatePem) {
    final match = RegExp(
      r'-----BEGIN CERTIFICATE-----([\s\S]+?)-----END CERTIFICATE-----',
    ).firstMatch(certificatePem);
    if (match == null) {
      throw const FormatException('Certificate PEM block was not found.');
    }
    final encoded = match.group(1)!.replaceAll(RegExp(r'\s'), '');
    final der = base64.decode(base64.normalize(encoded));
    return sha256.convert(der).toString();
  }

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
      id: sessionId ?? _newId(),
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
    final fingerprint = certificateSha256
        .replaceAll(':', '')
        .toLowerCase();
    if (!RegExp(r'^[0-9a-f]{64}$').hasMatch(fingerprint)) {
      throw ArgumentError.value(
        certificateSha256,
        'certificateSha256',
        'Expected a SHA-256 certificate fingerprint.',
      );
    }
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

  Future<void> close() => host.close();
}

String _newId() {
  final random = Random.secure();
  final bytes = List<int>.generate(18, (_) => random.nextInt(256));
  return base64Url.encode(bytes).replaceAll('=', '');
}
