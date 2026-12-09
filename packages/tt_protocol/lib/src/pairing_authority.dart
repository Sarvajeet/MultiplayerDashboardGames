import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';

import 'envelope.dart';

typedef PairingRandomBytes = List<int> Function(int length);

enum PairingFailure {
  invalidIdentity,
  invalidChallenge,
  challengeExpired,
  invalidTicket,
  ticketExpired,
  protocolMismatch,
  invalidProof,
  invalidSessionToken,
  sessionTokenExpired,
}

final class PairingException implements Exception {
  const PairingException(this.failure);

  final PairingFailure failure;

  @override
  String toString() => 'PairingException(' + failure.name + ')';
}

/// One-time invite to pair a specific player identity with a seat.
///
/// The secret is included in the QR/deep-link payload shown by the host. Treat
/// it as a password: never log it or send it to a relay service.
final class PairingInvite {
  PairingInvite._({
    required this.ticketId,
    required List<int> secret,
    required this.playerId,
    required this.seatId,
    required this.expiresAtEpochMs,
  }) : secret = List.unmodifiable(secret);

  final String ticketId;
  final List<int> secret;
  final String playerId;
  final String seatId;
  final int expiresAtEpochMs;

  Map<String, String> get qrPayload => {
        'ticketId': ticketId,
        'secret': base64Url.encode(secret).replaceAll('=', ''),
      };
}

final class AuthenticatedSession {
  const AuthenticatedSession({
    required this.playerId,
    required this.seatId,
    required this.welcome,
  });

  final String playerId;
  final String seatId;
  final Welcome welcome;
}

/// In-memory pairing authority for one table session.
///
/// The host issues short-lived one-use tickets, proves possession with a
/// nonce-bound HMAC-SHA256 challenge, and gives the client a random session
/// token. Resume tokens are rotated on use. Persisting this registry across a
/// host restart belongs in the future host-storage layer.
final class PairingAuthority {
  PairingAuthority({
    required this.sessionId,
    this.protocolMajor = 1,
    this.challengeLifetimeMs = 30000,
    this.inviteLifetimeMs = 300000,
    this.sessionTokenLifetimeMs = 86400000,
    PairingRandomBytes? randomBytes,
  }) : _randomBytes = randomBytes ?? _secureRandomBytes {
    if (sessionId.isEmpty) throw ArgumentError('sessionId cannot be empty.');
    if (protocolMajor < 1 || protocolMajor > 0xffffffff) {
      throw ArgumentError.value(protocolMajor, 'protocolMajor');
    }
    if (challengeLifetimeMs < 1 ||
        inviteLifetimeMs < 1 ||
        sessionTokenLifetimeMs < 1) {
      throw ArgumentError('Pairing lifetimes must be positive.');
    }
  }

  final String sessionId;
  final int protocolMajor;
  final int challengeLifetimeMs;
  final int inviteLifetimeMs;
  final int sessionTokenLifetimeMs;
  final PairingRandomBytes _randomBytes;

  final Map<String, _TicketRecord> _tickets = {};
  final Map<String, _ChallengeRecord> _challenges = {};
  final Map<String, _SessionRecord> _sessions = {};

  int get outstandingTickets => _tickets.length;
  int get outstandingChallenges => _challenges.length;
  int get activeSessionTokens => _sessions.length;

  PairingInvite createInvite({
    required String playerId,
    required String seatId,
    required int nowEpochMs,
  }) {
    if (playerId.trim().isEmpty || seatId.trim().isEmpty || nowEpochMs < 0) {
      throw const PairingException(PairingFailure.invalidIdentity);
    }
    _removeExpired(nowEpochMs);
    final ticketId = _newId(18);
    final secret = _bytes(32);
    final expiry = nowEpochMs + inviteLifetimeMs;
    _tickets[ticketId] = _TicketRecord(
      secret: secret,
      playerId: playerId,
      seatId: seatId,
      expiresAtEpochMs: expiry,
    );
    return PairingInvite._(
      ticketId: ticketId,
      secret: secret,
      playerId: playerId,
      seatId: seatId,
      expiresAtEpochMs: expiry,
    );
  }

  /// Creates a one-use challenge that expires after [challengeLifetimeMs].
  Challenge issueChallenge({required int nowEpochMs}) {
    if (nowEpochMs < 0) throw ArgumentError.value(nowEpochMs, 'nowEpochMs');
    _removeExpired(nowEpochMs);
    final challengeId = _bytes(16);
    final nonce = _bytes(32);
    final challenge = Challenge(
      challengeId: challengeId,
      nonce: nonce,
      sessionId: sessionId,
      protocolMajor: protocolMajor,
    );
    _challenges[_id(challengeId)] = _ChallengeRecord(
      challenge: challenge,
      expiresAtEpochMs: nowEpochMs + challengeLifetimeMs,
    );
    return challenge;
  }

  /// Client-side helper to produce the proof for one invite and challenge.
  static List<int> createProof({
    required PairingInvite invite,
    required Challenge challenge,
    required int protocolMajor,
  }) {
    final transcript = _proofTranscript(
      challenge: challenge,
      ticketId: invite.ticketId,
      protocolMajor: protocolMajor,
    );
    return Hmac(sha256, invite.secret).convert(transcript).bytes;
  }

  /// Creates a nonce-bound proof from the two fields encoded in [PairingInvite.qrPayload].
  ///
  /// This client-side entry point lets mobile clients consume a QR payload
  /// without constructing a host-side invite object.
  static List<int> createProofFromQrPayload({
    required String ticketId,
    required List<int> secret,
    required Challenge challenge,
    required int protocolMajor,
  }) {
    if (ticketId.isEmpty || secret.isEmpty) {
      throw ArgumentError('Pairing ticket id and secret are required.');
    }
    final transcript = _proofTranscript(
      challenge: challenge,
      ticketId: ticketId,
      protocolMajor: protocolMajor,
    );
    return Hmac(sha256, secret).convert(transcript).bytes;
  }

  /// Validates a new pairing or resumes an existing session.
  ///
  /// New pairing uses a ticket id, challenge id and HMAC proof. A reconnect
  /// sends only the previous random session token; it is invalidated and
  /// rotated before a new Welcome is returned.
  AuthenticatedSession authenticateHello({
    required Hello hello,
    required int nowEpochMs,
    int stateVersion = 0,
  }) {
    if (nowEpochMs < 0) throw ArgumentError.value(nowEpochMs, 'nowEpochMs');
    _validateProtocolRange(hello);

    if (hello.sessionToken.isNotEmpty) {
      return _resume(
        hello.sessionToken,
        nowEpochMs: nowEpochMs,
        stateVersion: stateVersion,
      );
    }

    if (hello.pairingTicketId.isEmpty ||
        hello.challengeId.isEmpty ||
        hello.pairingProof.isEmpty) {
      throw const PairingException(PairingFailure.invalidProof);
    }

    // Consume the challenge on the first attempt, including failed attempts.
    // A client must obtain a fresh nonce instead of replaying a proof.
    final challengeKey = _id(hello.challengeId);
    final challengeRecord = _challenges.remove(challengeKey);
    if (challengeRecord == null) {
      throw const PairingException(PairingFailure.invalidChallenge);
    }
    if (nowEpochMs >= challengeRecord.expiresAtEpochMs) {
      throw const PairingException(PairingFailure.challengeExpired);
    }
    if (challengeRecord.challenge.sessionId != sessionId ||
        challengeRecord.challenge.protocolMajor != protocolMajor) {
      throw const PairingException(PairingFailure.invalidChallenge);
    }

    final ticket = _tickets[hello.pairingTicketId];
    if (ticket == null) {
      throw const PairingException(PairingFailure.invalidTicket);
    }
    if (nowEpochMs >= ticket.expiresAtEpochMs) {
      _tickets.remove(hello.pairingTicketId);
      throw const PairingException(PairingFailure.ticketExpired);
    }

    final expectedProof = Hmac(sha256, ticket.secret)
        .convert(_proofTranscript(
          challenge: challengeRecord.challenge,
          ticketId: hello.pairingTicketId,
          protocolMajor: protocolMajor,
        ))
        .bytes;
    if (!_constantTimeEquals(expectedProof, hello.pairingProof)) {
      throw const PairingException(PairingFailure.invalidProof);
    }

    _tickets.remove(hello.pairingTicketId);
    return _newAuthenticatedSession(
      playerId: ticket.playerId,
      seatId: ticket.seatId,
      nowEpochMs: nowEpochMs,
      stateVersion: stateVersion,
    );
  }

  /// Exports resumable pairing records for an encrypted host checkpoint.
  ///
  /// The snapshot contains outstanding invite secrets. Encrypt it before
  /// writing to disk or sending it to another process. Raw client resume
  /// tokens are never stored: only their SHA-256 lookup hashes are included.
  /// In-flight challenges are intentionally omitted and must be re-issued.
  Map<String, Object?> exportSnapshot() => {
        'schemaVersion': 1,
        'sessionId': sessionId,
        'protocolMajor': protocolMajor,
        'challengeLifetimeMs': challengeLifetimeMs,
        'inviteLifetimeMs': inviteLifetimeMs,
        'sessionTokenLifetimeMs': sessionTokenLifetimeMs,
        'tickets': _tickets.entries
            .map((entry) => <String, Object?>{
                  'ticketId': entry.key,
                  'secret': base64Url.encode(entry.value.secret)
                      .replaceAll('=', ''),
                  'playerId': entry.value.playerId,
                  'seatId': entry.value.seatId,
                  'expiresAtEpochMs': entry.value.expiresAtEpochMs,
                })
            .toList(growable: false),
        'sessions': _sessions.entries
            .map((entry) => <String, Object?>{
                  'tokenHash': entry.key,
                  'playerId': entry.value.playerId,
                  'seatId': entry.value.seatId,
                  'expiresAtEpochMs': entry.value.expiresAtEpochMs,
                })
            .toList(growable: false),
      };

  /// Restores invite and resume-token records from an encrypted checkpoint.
  ///
  /// Challenges are not restored, so any handshake interrupted by a host
  /// restart must obtain a fresh challenge. Expired tickets/tokens are pruned.
  factory PairingAuthority.restoreSnapshot({
    required Map<String, Object?> snapshot,
    required int nowEpochMs,
    PairingRandomBytes? randomBytes,
  }) {
    if (snapshot['schemaVersion'] != 1 || nowEpochMs < 0) {
      throw const FormatException('Unsupported pairing snapshot or restore time.');
    }
    final authority = PairingAuthority(
      sessionId: _snapshotString(snapshot, 'sessionId'),
      protocolMajor: _snapshotInt(snapshot, 'protocolMajor'),
      challengeLifetimeMs: _snapshotInt(snapshot, 'challengeLifetimeMs'),
      inviteLifetimeMs: _snapshotInt(snapshot, 'inviteLifetimeMs'),
      sessionTokenLifetimeMs: _snapshotInt(snapshot, 'sessionTokenLifetimeMs'),
      randomBytes: randomBytes,
    );
    final rawTickets = snapshot['tickets'];
    final rawSessions = snapshot['sessions'];
    if (rawTickets is! List || rawSessions is! List) {
      throw const FormatException('Pairing snapshot records must be lists.');
    }

    for (final raw in rawTickets) {
      final record = _snapshotRecord(raw, 'ticket');
      final ticketId = _snapshotString(record, 'ticketId');
      final secretText = _snapshotString(record, 'secret');
      final secret = base64Url.decode(base64Url.normalize(secretText));
      if (secret.length != 32 ||
          authority._tickets.containsKey(ticketId)) {
        throw const FormatException('Invalid or duplicate pairing ticket.');
      }
      authority._tickets[ticketId] = _TicketRecord(
        secret: List<int>.unmodifiable(secret),
        playerId: _snapshotString(record, 'playerId'),
        seatId: _snapshotString(record, 'seatId'),
        expiresAtEpochMs: _snapshotInt(record, 'expiresAtEpochMs'),
      );
    }

    for (final raw in rawSessions) {
      final record = _snapshotRecord(raw, 'session');
      final tokenHash = _snapshotString(record, 'tokenHash');
      if (!RegExp(r'^[A-Za-z0-9_-]{43}    _sessions.remove(_tokenKey(token));
  }

  AuthenticatedSession _resume(
    List<int> token, {
    required int nowEpochMs,
    required int stateVersion,
  }) {
    final key = _tokenKey(token);
    final record = _sessions.remove(key);
    if (record == null) {
      throw const PairingException(PairingFailure.invalidSessionToken);
    }
    if (nowEpochMs >= record.expiresAtEpochMs) {
      throw const PairingException(PairingFailure.sessionTokenExpired);
    }
    return _newAuthenticatedSession(
      playerId: record.playerId,
      seatId: record.seatId,
      nowEpochMs: nowEpochMs,
      stateVersion: stateVersion,
    );
  }

  AuthenticatedSession _newAuthenticatedSession({
    required String playerId,
    required String seatId,
    required int nowEpochMs,
    required int stateVersion,
  }) {
    final token = _bytes(32);
    _sessions[_tokenKey(token)] = _SessionRecord(
      playerId: playerId,
      seatId: seatId,
      expiresAtEpochMs: nowEpochMs + sessionTokenLifetimeMs,
    );
    return AuthenticatedSession(
      playerId: playerId,
      seatId: seatId,
      welcome: Welcome(
        sessionId: sessionId,
        seatId: seatId,
        sessionToken: token,
        stateVersion: stateVersion,
      ),
    );
  }

  void _validateProtocolRange(Hello hello) {
    if (hello.minProtocolMajor > protocolMajor ||
        hello.maxProtocolMajor < protocolMajor) {
      throw const PairingException(PairingFailure.protocolMismatch);
    }
  }

  List<int> _bytes(int length) {
    final bytes = _randomBytes(length);
    if (bytes.length != length) {
      throw StateError('Secure random source returned the wrong number of bytes.');
    }
    return List<int>.unmodifiable(bytes);
  }

  String _newId(int length) {
    String candidate;
    do {
      candidate = _id(_bytes(length));
    } while (_tickets.containsKey(candidate) || _challenges.containsKey(candidate));
    return candidate;
  }

  String _tokenKey(List<int> token) =>
      base64Url.encode(sha256.convert(token).bytes).replaceAll('=', '');

  void _removeExpired(int nowEpochMs) {
    _tickets.removeWhere(
      (_, ticket) => nowEpochMs >= ticket.expiresAtEpochMs,
    );
    _challenges.removeWhere(
      (_, challenge) => nowEpochMs >= challenge.expiresAtEpochMs,
    );
    _sessions.removeWhere(
      (_, session) => nowEpochMs >= session.expiresAtEpochMs,
    );
  }
}

final class _TicketRecord {
  const _TicketRecord({
    required this.secret,
    required this.playerId,
    required this.seatId,
    required this.expiresAtEpochMs,
  });

  final List<int> secret;
  final String playerId;
  final String seatId;
  final int expiresAtEpochMs;
}

final class _ChallengeRecord {
  const _ChallengeRecord({
    required this.challenge,
    required this.expiresAtEpochMs,
  });

  final Challenge challenge;
  final int expiresAtEpochMs;
}

final class _SessionRecord {
  const _SessionRecord({
    required this.playerId,
    required this.seatId,
    required this.expiresAtEpochMs,
  });

  final String playerId;
  final String seatId;
  final int expiresAtEpochMs;
}

Uint8List _secureRandomBytes(int length) {
  final random = Random.secure();
  return Uint8List.fromList(
    List<int>.generate(length, (_) => random.nextInt(256)),
  );
}

String _id(List<int> bytes) => base64Url.encode(bytes).replaceAll('=', '');

List<int> _proofTranscript({
  required Challenge challenge,
  required String ticketId,
  required int protocolMajor,
}) {
  final builder = BytesBuilder(copy: false)
    ..add(utf8.encode('TABLETOP-PAIRING-V1'));
  _addLengthPrefixed(builder, challenge.challengeId);
  _addLengthPrefixed(builder, challenge.nonce);
  _addLengthPrefixed(builder, utf8.encode(challenge.sessionId));
  _addLengthPrefixed(builder, utf8.encode(ticketId));

  final version = ByteData(4)..setUint32(0, protocolMajor);
  builder.add(version.buffer.asUint8List());
  return builder.takeBytes();
}

void _addLengthPrefixed(BytesBuilder builder, List<int> value) {
  final length = ByteData(4)..setUint32(0, value.length);
  builder
    ..add(length.buffer.asUint8List())
    ..add(value);
}

bool _constantTimeEquals(List<int> expected, List<int> actual) {
  var difference = expected.length ^ actual.length;
  final length = max(expected.length, actual.length);
  for (var index = 0; index < length; index++) {
    final left = index < expected.length ? expected[index] : 0;
    final right = index < actual.length ? actual[index] : 0;
    difference |= left ^ right;
  }
  return difference == 0;
}
).hasMatch(tokenHash) ||
          authority._sessions.containsKey(tokenHash)) {
        throw const FormatException('Invalid or duplicate resume-token hash.');
      }
      authority._sessions[tokenHash] = _SessionRecord(
        playerId: _snapshotString(record, 'playerId'),
        seatId: _snapshotString(record, 'seatId'),
        expiresAtEpochMs: _snapshotInt(record, 'expiresAtEpochMs'),
      );
    }

    authority._removeExpired(nowEpochMs);
    return authority;
  }

  void revokeSessionToken(List<int> token) {
    _sessions.remove(_tokenKey(token));
  }

  AuthenticatedSession _resume(
    List<int> token, {
    required int nowEpochMs,
    required int stateVersion,
  }) {
    final key = _tokenKey(token);
    final record = _sessions.remove(key);
    if (record == null) {
      throw const PairingException(PairingFailure.invalidSessionToken);
    }
    if (nowEpochMs >= record.expiresAtEpochMs) {
      throw const PairingException(PairingFailure.sessionTokenExpired);
    }
    return _newAuthenticatedSession(
      playerId: record.playerId,
      seatId: record.seatId,
      nowEpochMs: nowEpochMs,
      stateVersion: stateVersion,
    );
  }

  AuthenticatedSession _newAuthenticatedSession({
    required String playerId,
    required String seatId,
    required int nowEpochMs,
    required int stateVersion,
  }) {
    final token = _bytes(32);
    _sessions[_tokenKey(token)] = _SessionRecord(
      playerId: playerId,
      seatId: seatId,
      expiresAtEpochMs: nowEpochMs + sessionTokenLifetimeMs,
    );
    return AuthenticatedSession(
      playerId: playerId,
      seatId: seatId,
      welcome: Welcome(
        sessionId: sessionId,
        seatId: seatId,
        sessionToken: token,
        stateVersion: stateVersion,
      ),
    );
  }

  void _validateProtocolRange(Hello hello) {
    if (hello.minProtocolMajor > protocolMajor ||
        hello.maxProtocolMajor < protocolMajor) {
      throw const PairingException(PairingFailure.protocolMismatch);
    }
  }

  List<int> _bytes(int length) {
    final bytes = _randomBytes(length);
    if (bytes.length != length) {
      throw StateError('Secure random source returned the wrong number of bytes.');
    }
    return List<int>.unmodifiable(bytes);
  }

  String _newId(int length) {
    String candidate;
    do {
      candidate = _id(_bytes(length));
    } while (_tickets.containsKey(candidate) || _challenges.containsKey(candidate));
    return candidate;
  }

  String _tokenKey(List<int> token) =>
      base64Url.encode(sha256.convert(token).bytes).replaceAll('=', '');

  void _removeExpired(int nowEpochMs) {
    _tickets.removeWhere(
      (_, ticket) => nowEpochMs >= ticket.expiresAtEpochMs,
    );
    _challenges.removeWhere(
      (_, challenge) => nowEpochMs >= challenge.expiresAtEpochMs,
    );
    _sessions.removeWhere(
      (_, session) => nowEpochMs >= session.expiresAtEpochMs,
    );
  }
}

final class _TicketRecord {
  const _TicketRecord({
    required this.secret,
    required this.playerId,
    required this.seatId,
    required this.expiresAtEpochMs,
  });

  final List<int> secret;
  final String playerId;
  final String seatId;
  final int expiresAtEpochMs;
}

final class _ChallengeRecord {
  const _ChallengeRecord({
    required this.challenge,
    required this.expiresAtEpochMs,
  });

  final Challenge challenge;
  final int expiresAtEpochMs;
}

final class _SessionRecord {
  const _SessionRecord({
    required this.playerId,
    required this.seatId,
    required this.expiresAtEpochMs,
  });

  final String playerId;
  final String seatId;
  final int expiresAtEpochMs;
}

Uint8List _secureRandomBytes(int length) {
  final random = Random.secure();
  return Uint8List.fromList(
    List<int>.generate(length, (_) => random.nextInt(256)),
  );
}

String _id(List<int> bytes) => base64Url.encode(bytes).replaceAll('=', '');

List<int> _proofTranscript({
  required Challenge challenge,
  required String ticketId,
  required int protocolMajor,
}) {
  final builder = BytesBuilder(copy: false)
    ..add(utf8.encode('TABLETOP-PAIRING-V1'));
  _addLengthPrefixed(builder, challenge.challengeId);
  _addLengthPrefixed(builder, challenge.nonce);
  _addLengthPrefixed(builder, utf8.encode(challenge.sessionId));
  _addLengthPrefixed(builder, utf8.encode(ticketId));

  final version = ByteData(4)..setUint32(0, protocolMajor);
  builder.add(version.buffer.asUint8List());
  return builder.takeBytes();
}

void _addLengthPrefixed(BytesBuilder builder, List<int> value) {
  final length = ByteData(4)..setUint32(0, value.length);
  builder
    ..add(length.buffer.asUint8List())
    ..add(value);
}

bool _constantTimeEquals(List<int> expected, List<int> actual) {
  var difference = expected.length ^ actual.length;
  final length = max(expected.length, actual.length);
  for (var index = 0; index < length; index++) {
    final left = index < expected.length ? expected[index] : 0;
    final right = index < actual.length ? actual[index] : 0;
    difference |= left ^ right;
  }
  return difference == 0;
}

Map<String, Object?> _snapshotRecord(Object? value, String field) {
  if (value is! Map) {
    throw FormatException('Pairing snapshot $field must be an object.');
  }
  return Map<String, Object?>.from(value);
}

String _snapshotString(Map<String, Object?> value, String field) {
  final result = value[field];
  if (result is! String || result.isEmpty) {
    throw FormatException('Pairing snapshot $field must be a non-empty string.');
  }
  return result;
}

int _snapshotInt(Map<String, Object?> value, String field) {
  final result = value[field];
  if (result is! int || result < 0) {
    throw FormatException('Pairing snapshot $field must be a non-negative integer.');
  }
  return result;
}
