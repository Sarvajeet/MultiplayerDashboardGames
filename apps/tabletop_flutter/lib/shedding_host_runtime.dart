import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:tt_catalogue/tt_catalogue.dart';
import 'package:tt_engine/tt_engine.dart';
import 'package:tt_protocol/tt_protocol.dart';
import 'package:tt_shedding/tt_shedding.dart';

import 'tabletop_checkpoint_store.dart';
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
  FileTabletopCheckpointStore? _actionCheckpointStore;
  Future<void> _checkpointWriteTail = Future<void>.value();

  /// Creates an encrypted-store-ready checkpoint.
  ///
  /// Game state contains private hands and pairing data contains live
  /// credentials. Never persist this map as plaintext.
  Map<String, Object?> createCheckpoint() => session.createSnapshot(
        encodeState: SheddingCheckpointCodec.encodeState,
        metadata: {
          'schema': 'tabletop.shedding-host',
          'version': 1,
          'titleId': session.definition.info.id,
          'pairingAuthority': host.pairingAuthority.exportSnapshot(),
          'actionDeduplication': host.hub.exportActionDeduplicationSnapshot(),
          'certificateSha256': certificateSha256,
          'hostUri': hostUri.toString(),
        },
      );

  /// Persists the current game and reconnect credentials using encrypted
  /// application-private storage.
  /// Serializes checkpoint writes so timer saves and action barriers cannot
  /// overwrite each other out of order. The snapshot is captured immediately,
  /// before waiting behind an earlier filesystem write.
  Future<void> persistCheckpoint(FileTabletopCheckpointStore store) {
    final checkpoint = createCheckpoint();
    final write = _checkpointWriteTail.then(
      (_) => store.save(session.table.id, checkpoint),
    );
    _checkpointWriteTail = write.catchError(
      (Object error, StackTrace stackTrace) {},
    );
    return write;
  }

  /// Enables write-ahead persistence before controller invites are exposed.
  void enableActionCheckpointing(FileTabletopCheckpointStore store) {
    _actionCheckpointStore = store;
    host.hub.setActionPersistenceHandler(_persistActionCheckpoint);
  }

  Future<void> _persistActionCheckpoint() async {
    final store = _actionCheckpointStore;
    if (store != null) await persistCheckpoint(store);
  }

  /// Restores a saved shedding host. Returns null if the table has no save.
  static Future<SheddingHostRuntime?> restoreFromStore({
    required FileTabletopCheckpointStore store,
    required String tableId,
    required SheddingGameLaunch launch,
    required SecurityContext securityContext,
    required String certificateSha256,
    required String advertisedHost,
    required int nowEpochMs,
    FileTabletopCheckpointStore? checkpointStore,
    InternetAddress? bindAddress,
    int port = 0,
    String? path,
  }) async {
    final snapshot = await store.load(tableId);
    if (snapshot == null) return null;
    return restoreFromCheckpoint(
      launch: launch,
      snapshot: snapshot,
      securityContext: securityContext,
      certificateSha256: certificateSha256,
      advertisedHost: advertisedHost,
      nowEpochMs: nowEpochMs,
      checkpointStore: checkpointStore ?? store,
      bindAddress: bindAddress,
      port: port,
      path: path,
    );
  }

  /// Recreates the game session and authenticated protocol host from a
  /// decrypted checkpoint. The original TLS certificate fingerprint and
  /// listening endpoint are retained so paired controllers can resume.
  static Future<SheddingHostRuntime> restoreFromCheckpoint({
    required SheddingGameLaunch launch,
    required Map<String, Object?> snapshot,
    required SecurityContext securityContext,
    required String certificateSha256,
    required String advertisedHost,
    required int nowEpochMs,
    FileTabletopCheckpointStore? checkpointStore,
    InternetAddress? bindAddress,
    int port = 0,
    String? path,
  }) async {
    final rawMetadata = snapshot['metadata'];
    if (rawMetadata is! Map) {
      throw const FormatException('Shedding host checkpoint metadata is missing.');
    }
    final metadata = Map<String, Object?>.from(rawMetadata);
    if (metadata['schema'] != 'tabletop.shedding-host' ||
        metadata['version'] != 1 ||
        metadata['titleId'] != launch.info.id) {
      throw ArgumentError('Checkpoint does not belong to the selected shedding title.');
    }

    final fingerprint =
        TabletopHostSecurity.normalizeFingerprint(certificateSha256);
    final savedFingerprint = TabletopHostSecurity.normalizeFingerprint(
      _checkpointString(metadata['certificateSha256'], 'certificateSha256'),
    );
    if (fingerprint != savedFingerprint) {
      throw StateError(
        'Host recovery requires the same pinned TLS certificate fingerprint.',
      );
    }

    final savedUri = Uri.tryParse(
      _checkpointString(metadata['hostUri'], 'hostUri'),
    );
    if (savedUri == null ||
        savedUri.scheme != 'wss' ||
        savedUri.host.isEmpty ||
        savedUri.port <= 0) {
      throw const FormatException('Checkpoint host endpoint is invalid.');
    }
    final bindPort = port == 0 ? savedUri.port : port;
    final bindPath = path ?? savedUri.path;
    if (bindPath.isEmpty || !bindPath.startsWith('/')) {
      throw ArgumentError.value(bindPath, 'path', 'Must be an absolute WebSocket path.');
    }

    final gameSession = AuthoritativeGameSession<
        SheddingState, SheddingAction, SheddingPublicView, SheddingPrivateView>
        .restoreFromSnapshot(
      snapshot: snapshot,
      definition: launch.game,
      decodeState: SheddingCheckpointCodec.decodeState,
    );

    final rawPairing = metadata['pairingAuthority'];
    if (rawPairing is! Map) {
      throw const FormatException('Checkpoint pairing registry is missing.');
    }
    final pairingAuthority = PairingAuthority.restoreSnapshot(
      snapshot: Map<String, Object?>.from(rawPairing),
      nowEpochMs: nowEpochMs,
    );
    final rawDeduplication = metadata['actionDeduplication'];
    final Map<String, Object?>? deduplicationSnapshot;
    if (rawDeduplication == null) {
      deduplicationSnapshot = null;
    } else if (rawDeduplication is Map) {
      deduplicationSnapshot = Map<String, Object?>.from(rawDeduplication);
    } else {
      throw const FormatException('Checkpoint action deduplication data is invalid.');
    }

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
      port: bindPort,
      path: bindPath,
      securityContext: securityContext,
      requireTls: true,
      restoredPairingAuthority: pairingAuthority,
      restoredActionDeduplicationSnapshot: deduplicationSnapshot,
    );

    final runtime = SheddingHostRuntime._(
      session: gameSession,
      host: protocolHost,
      hostUri: Uri(
        scheme: 'wss',
        host: advertisedHost,
        port: protocolHost.port,
        path: bindPath,
      ),
      certificateSha256: fingerprint,
    );
    if (checkpointStore != null) {
      runtime.enableActionCheckpointing(checkpointStore);
    }
    return runtime;
  }

  static String _checkpointString(Object? value, String field) {
    if (value is! String || value.isEmpty) {
      throw FormatException('Checkpoint $field must be a non-empty string.');
    }
    return value;
  }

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
    FileTabletopCheckpointStore? checkpointStore,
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
    final runtime = SheddingHostRuntime._(
      session: gameSession,
      host: protocolHost,
      hostUri: uri,
      certificateSha256: fingerprint,
    );
    if (checkpointStore != null) {
      runtime.enableActionCheckpointing(checkpointStore);
    }
    return runtime;
  }

  /// Creates one private, one-use ticket per seat. Never log this payload.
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
