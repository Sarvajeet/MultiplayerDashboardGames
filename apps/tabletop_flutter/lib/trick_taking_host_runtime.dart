import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:tt_catalogue/tt_catalogue.dart';
import 'package:tt_engine/tt_engine.dart';
import 'package:tt_protocol/tt_protocol.dart';
import 'package:tt_trick_taking/tt_trick_taking.dart';

import 'tabletop_host_security.dart';
import 'tabletop_checkpoint_store.dart';

/// One-time QR invite for a seat at a trick-taking table.
final class TrickTakingSeatInvite {
  const TrickTakingSeatInvite({
    required this.seat,
    required this.payload,
    required this.expiresAtEpochMs,
  });

  final SessionSeat seat;
  final String payload;
  final int expiresAtEpochMs;
}

/// Starts one authoritative round using the shared trick-taking engine.
///
/// Call Break, Spades and Hearts are all configured through the selected
/// catalogue launch; the runtime and protocol adapter are shared.
final class TrickTakingHostRuntime {
  TrickTakingHostRuntime._({
    required this.session,
    required this.host,
    required this.hostUri,
    required this.certificateSha256,
    required this.launch,
    required this.match,
    required this.matchState,
    TrickScoreResult? lastRoundScore,
  }) : _lastRoundScore = lastRoundScore;

  final TrickTakingGameLaunch launch;
  final AuthoritativeGameSession<
      TrickTakingState,
      TrickTakingAction,
      TrickTakingPublicView,
      TrickTakingPrivateView> session;
  final ProtocolTableHost<
      TrickTakingState,
      TrickTakingAction,
      TrickTakingPublicView,
      TrickTakingPrivateView> host;
  final Uri hostUri;
  final String certificateSha256;
  final TrickTakingTitleMatch match;
  TrickMatchState matchState;
  TrickScoreResult? _lastRoundScore;

  int get currentRoundNumber => matchState.roundsPlayed + 1;
  bool get isMatchComplete => matchState.isComplete;
  TrickScoreResult? get lastRoundScore => _lastRoundScore;

  List<TrickTakingSeatInvite>? _seatInvites;
  FileTabletopCheckpointStore? _actionCheckpointStore;
  Future<void> _checkpointWriteTail = Future<void>.value();

  /// Creates a complete, JSON-compatible checkpoint for this hosted match.
  ///
  /// The snapshot contains private hands and unused invite secrets. Persist it
  /// only after encrypting it with a key held outside the checkpoint file.
  Map<String, Object?> createCheckpoint() => session.createSnapshot(
        encodeState: TrickTakingCheckpointCodec.encodeState,
        metadata: {
          'schema': 'tabletop.trick-taking-host',
          'version': 1,
          'titleId': launch.info.id,
          'matchState': TrickTakingCheckpointCodec.encodeMatchState(matchState),
          'lastRoundScore': _lastRoundScore == null
              ? null
              : TrickTakingCheckpointCodec.encodeScoreResult(_lastRoundScore!),
          'pairingAuthority': host.pairingAuthority.exportSnapshot(),
          'actionDeduplication': host.hub.exportActionDeduplicationSnapshot(),
          'certificateSha256': certificateSha256,
          'hostUri': hostUri.toString(),
        },
      );

  /// Persists the current checkpoint through an encrypted file store.
  /// Serializes checkpoint writes so action barriers and UI saves cannot
  /// overwrite one another out of order.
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

  /// Installs the durable write-ahead barrier before player invites are shown.
  void enableActionCheckpointing(FileTabletopCheckpointStore store) {
    _actionCheckpointStore = store;
    host.hub.setActionPersistenceHandler(_persistActionCheckpoint);
  }

  Future<void> _persistActionCheckpoint() async {
    final store = _actionCheckpointStore;
    if (store != null) await persistCheckpoint(store);
  }

  /// Loads and restores a checkpoint by table id. Returns null if no save exists.
  static Future<TrickTakingHostRuntime?> restoreFromStore({
    required FileTabletopCheckpointStore store,
    required String tableId,
    required TrickTakingGameLaunch launch,
    required SecurityContext securityContext,
    required String certificateSha256,
    required String advertisedHost,
    required int nowEpochMs,
    FileTabletopCheckpointStore? checkpointStore,
    InternetAddress? bindAddress,
    int port = 0,
    String path = '/ws',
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

  /// Rebinds a host from a decrypted checkpoint.
  ///
  /// The caller supplies the same TLS certificate/key, advertised address and
  /// port. Reusing the endpoint and certificate lets already paired phones
  /// reconnect with their previous rotating resume tokens.
  static Future<TrickTakingHostRuntime> restoreFromCheckpoint({
    required TrickTakingGameLaunch launch,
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
      throw const FormatException('Trick-taking host checkpoint metadata is missing.');
    }
    final metadata = Map<String, Object?>.from(rawMetadata);
    if (metadata['schema'] != 'tabletop.trick-taking-host' ||
        metadata['version'] != 1 ||
        metadata['titleId'] != launch.info.id) {
      throw ArgumentError('Checkpoint does not belong to the selected title.');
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
      throw ArgumentError.value(
        bindPath,
        'path',
        'Must be an absolute WebSocket path.',
      );
    }

    final rawTable = snapshot['table'];
    if (rawTable is! Map) {
      throw const FormatException('Checkpoint table metadata is missing.');
    }
    final table = tableSessionFromSnapshot(
      Map<String, Object?>.from(rawTable),
    );
    final seats = table.seats.map((seat) => seat.id).toList(growable: false);
    final match = _createTitleMatch(launch, seats);
    final rawMatch = metadata['matchState'];
    if (rawMatch is! Map) {
      throw const FormatException('Checkpoint match state is missing.');
    }
    final matchState = TrickTakingCheckpointCodec.decodeMatchState(
      Map<String, Object?>.from(rawMatch),
    );
    if (matchState.seats.length != seats.length ||
        matchState.seats.toSet().difference(seats.toSet()).isNotEmpty) {
      throw ArgumentError('Checkpoint match seats do not match the table.');
    }

    TrickScoreResult? lastScore;
    final rawScore = metadata['lastRoundScore'];
    if (rawScore != null) {
      if (rawScore is! Map) {
        throw const FormatException('Checkpoint last-round score is invalid.');
      }
      lastScore = TrickTakingCheckpointCodec.decodeScoreResult(
        Map<String, Object?>.from(rawScore),
      );
    }

    final roundNumber = lastScore == null
        ? matchState.roundsPlayed + 1
        : matchState.roundsPlayed;
    if (roundNumber < 1) {
      throw const FormatException('Checkpoint round number is invalid.');
    }
    final roundDefinition = switch (launch.info.id) {
      'call-break' => TrickTakingTitlePreset.callBreak().game,
      'spades' => TrickTakingTitlePreset.spades().game,
      'hearts' => TrickTakingTitlePreset.hearts(roundNumber: roundNumber).game,
      _ => throw ArgumentError(
          'No checkpoint recovery flow is configured for ${launch.info.id}.',
        ),
    };
    final gameSession = AuthoritativeGameSession<
        TrickTakingState,
        TrickTakingAction,
        TrickTakingPublicView,
        TrickTakingPrivateView>.restoreFromSnapshot(
      snapshot: snapshot,
      definition: roundDefinition,
      decodeState: TrickTakingCheckpointCodec.decodeState,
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
        TrickTakingState,
        TrickTakingAction,
        TrickTakingPublicView,
        TrickTakingPrivateView>(
      session: gameSession,
      encoder: const ProtocolViewEncoder<
          TrickTakingPublicView,
          TrickTakingPrivateView,
          TrickTakingAction>(
        publicView: TrickTakingWireCodec.encodePublicView,
        privateView: TrickTakingWireCodec.encodePrivateView,
        legalAction: TrickTakingWireCodec.encodeLegalAction,
        stage: TrickTakingWireCodec.encodeStage,
        event: TrickTakingWireCodec.encodeEvent,
      ),
      decodeAction: TrickTakingWireCodec.decodeAction,
      nowEpochMs: () => DateTime.now().millisecondsSinceEpoch,
      address: bindAddress ?? InternetAddress.anyIPv4,
      port: bindPort,
      path: bindPath,
      securityContext: securityContext,
      requireTls: true,
      restoredPairingAuthority: pairingAuthority,
      restoredActionDeduplicationSnapshot: deduplicationSnapshot,
    );

    final runtime = TrickTakingHostRuntime._(
      session: gameSession,
      host: protocolHost,
      hostUri: Uri(
        scheme: 'wss',
        host: advertisedHost,
        port: protocolHost.port,
        path: bindPath,
      ),
      certificateSha256: fingerprint,
      launch: launch,
      match: match,
      matchState: matchState,
      lastRoundScore: lastScore,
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

  static AuthoritativeGameSession<
      TrickTakingState,
      TrickTakingAction,
      TrickTakingPublicView,
      TrickTakingPrivateView> createSession({
    required TrickTakingGameLaunch launch,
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
        TrickTakingState,
        TrickTakingAction,
        TrickTakingPublicView,
        TrickTakingPrivateView>.start(
      lobby: table,
      definition: launch.game,
      seed: seed,
      nowEpochMs: nowEpochMs,
    );
  }

  static Future<TrickTakingHostRuntime> start({
    required TrickTakingGameLaunch launch,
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
    final gameSession = createSession(
      launch: launch,
      playerCount: playerCount,
      seed: seed ?? Random.secure().nextInt(0x7fffffff),
      nowEpochMs: DateTime.now().millisecondsSinceEpoch,
    );
    final protocolHost = await ProtocolTableHost.bind<
        TrickTakingState,
        TrickTakingAction,
        TrickTakingPublicView,
        TrickTakingPrivateView>(
      session: gameSession,
      encoder: const ProtocolViewEncoder<
          TrickTakingPublicView,
          TrickTakingPrivateView,
          TrickTakingAction>(
        publicView: TrickTakingWireCodec.encodePublicView,
        privateView: TrickTakingWireCodec.encodePrivateView,
        legalAction: TrickTakingWireCodec.encodeLegalAction,
        stage: TrickTakingWireCodec.encodeStage,
        event: TrickTakingWireCodec.encodeEvent,
      ),
      decodeAction: TrickTakingWireCodec.decodeAction,
      nowEpochMs: () => DateTime.now().millisecondsSinceEpoch,
      address: bindAddress ?? InternetAddress.anyIPv4,
      port: port,
      path: path,
      securityContext: securityContext,
      requireTls: true,
    );
    final match = _createTitleMatch(
      launch,
      gameSession.table.seats.map((seat) => seat.id).toList(growable: false),
    );
    final runtime = TrickTakingHostRuntime._(
      session: gameSession,
      host: protocolHost,
      hostUri: Uri(
        scheme: 'wss',
        host: advertisedHost,
        port: protocolHost.port,
        path: path,
      ),
      certificateSha256: fingerprint,
      launch: launch,
      match: match,
      matchState: match.initialState,
    );
    if (checkpointStore != null) {
      runtime.enableActionCheckpointing(checkpointStore);
    }
    return runtime;
  }

  /// Creates one private, one-use ticket per seat. Never log this payload.
  List<TrickTakingSeatInvite> createSeatInvites() {
    final cached = _seatInvites;
    if (cached != null) return cached;
    final now = DateTime.now().millisecondsSinceEpoch;
    final invites = session.table.seats.map((seat) {
      final invite = host.invitePlayer(
        playerId: seat.playerId,
        nowEpochMs: now,
      );
      return TrickTakingSeatInvite(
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

  /// Scores the completed round and carries totals/bags into match state.
  ///
  /// Repeated calls are idempotent so the host UI can poll the live session.
  TrickScoreResult recordCompletedRound() {
    final cached = _lastRoundScore;
    if (cached != null) return cached;
    if (!session.state.isFinished) {
      throw StateError('The trick-taking round is not finished yet.');
    }
    final result = match.scoring.score(
      TrickRoundResult.fromState(
        session.state,
        existingBags: matchState.bags,
      ),
    );
    matchState = match.recordCompletedRound(matchState, session.state);
    _lastRoundScore = result;
    return result;
  }

  /// Starts the next round in the same authoritative table and protocol hub.
  ///
  /// Connected phones keep their pairing and receive the new private hands in
  /// a refreshed snapshot. Hearts pass direction is selected by match round.
  Future<void> startNextRound({int? nowEpochMs}) async {
    if (_lastRoundScore == null || !session.state.isFinished) {
      throw StateError('Record the completed round before starting another.');
    }
    if (matchState.isComplete) {
      throw StateError('The match is complete; no further round can start.');
    }
    final preset = match.presetForRound(matchState);
    final timestamp = nowEpochMs ?? DateTime.now().millisecondsSinceEpoch;
    session.startNextRound(
      playerId: session.table.hostPlayerId,
      nextDefinition: preset.game,
      nowEpochMs: timestamp,
    );
    _lastRoundScore = null;
    await host.publishEvents([
      GameEvent<Object?>(
        type: 'trick-match-round-started',
        payload: {
          'round': currentRoundNumber,
          'title': launch.info.id,
          'heartsPassDirection': preset.game.rules.passDirection.name,
        },
        audience: const PublicAudience(),
      ),
    ]);
  }

  /// Issues a fresh five-minute ticket for each seat without restarting the round.
  List<TrickTakingSeatInvite> refreshSeatInvites() {
    _seatInvites = null;
    return createSeatInvites();
  }

  Future<void> close() => host.close();
}

TrickTakingTitleMatch _createTitleMatch(
  TrickTakingGameLaunch launch,
  List<SeatId> seats,
) =>
    switch (launch.info.id) {
      'call-break' => TrickTakingTitleMatch.callBreak(seats: seats),
      'spades' => TrickTakingTitleMatch.spades(seats: seats),
      'hearts' => TrickTakingTitleMatch.hearts(seats: seats),
      _ => throw ArgumentError(
          'No match scoring flow is configured for ${launch.info.id}.',
        ),
    };
