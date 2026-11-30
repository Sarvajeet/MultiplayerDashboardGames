import 'dart:async';

import 'envelope.dart';
import 'pairing_authority.dart';

typedef AuthenticatedPeerHandler = FutureOr<void> Function(
  AuthenticatedSession session,
);

/// Challenge/Hello/Welcome handshake for one newly accepted WebSocket peer.
///
/// On success the message subscription is released and [onAuthenticated] is
/// invoked. The caller can then attach a [ProtocolSessionGateway] to the same
/// peer. The supplied [playerId] must come from the returned authenticated
/// identity, never from an untrusted client payload.
final class ProtocolPairingHandshake {
  ProtocolPairingHandshake({
    required this.peer,
    required this.authority,
    required this.nowEpochMs,
    required this.onAuthenticated,
    this.stateVersion = 0,
    this.protocolMajor = 1,
  }) {
    if (protocolMajor < 1) {
      throw ArgumentError.value(protocolMajor, 'protocolMajor');
    }
    if (stateVersion < 0) {
      throw ArgumentError.value(stateVersion, 'stateVersion');
    }
  }

  final ProtocolPeer peer;
  final PairingAuthority authority;
  final int Function() nowEpochMs;
  final int stateVersion;
  final int protocolMajor;
  final AuthenticatedPeerHandler onAuthenticated;

  final StreamController<Object> _errors = StreamController<Object>();
  StreamSubscription<Envelope>? _subscription;
  int _outgoingSequence = 0;
  bool _busy = false;
  bool _authenticated = false;
  bool _closed = false;

  bool get isAuthenticated => _authenticated;
  bool get isClosed => _closed;
  Stream<Object> get errors => _errors.stream;

  /// Begins the handshake by sending a fresh host challenge.
  Future<void> start() async {
    if (_closed) throw StateError('Pairing handshake is closed.');
    if (_subscription != null) {
      throw StateError('Pairing handshake has already started.');
    }
    _subscription = peer.messages.listen(
      _onEnvelope,
      onError: (Object error, StackTrace stackTrace) {
        if (!_errors.isClosed) _errors.add(error);
      },
    );

    final challenge = authority.issueChallenge(nowEpochMs: nowEpochMs());
    await _send(
      challenge,
      acknowledgement: 0,
    );
  }

  void _onEnvelope(Envelope envelope) {
    if (_closed || _authenticated || _busy) return;
    if (envelope.body is! Hello) {
      _busy = true;
      unawaited(_reject(
        envelope.sequence,
        PairingFailure.invalidProof,
      ));
      return;
    }

    _busy = true;
    unawaited(_authenticate(
      envelope,
      envelope.body as Hello,
    ));
  }

  Future<void> _authenticate(Envelope envelope, Hello hello) async {
    try {
      final authenticated = authority.authenticateHello(
        hello: hello,
        nowEpochMs: nowEpochMs(),
        stateVersion: stateVersion,
      );
      // Release the handshake listener before Welcome is sent. Any controller
      // frames arriving during the gateway handoff are buffered by ProtocolPeer.
      await _subscription?.cancel();
      _subscription = null;
      await _send(
        authenticated.welcome,
        acknowledgement: envelope.sequence,
      );
      await onAuthenticated(authenticated);
      _authenticated = true;
    } on PairingException catch (error) {
      await _reject(envelope.sequence, error.failure);
    } catch (error, stackTrace) {
      if (!_errors.isClosed) _errors.add(error);
      if (!_errors.isClosed) _errors.add(stackTrace);
      await close(code: 1011, reason: 'Pairing handshake failed');
    }
  }

  Future<void> _reject(int acknowledgement, PairingFailure failure) async {
    if (_closed) return;
    try {
      await _send(
        Notice(
          kind: 'pairing-rejected',
          localizationKey: 'pairing.rejected',
          arguments: [failure.name],
        ),
        acknowledgement: acknowledgement,
      );
    } finally {
      await close(code: 1008, reason: 'Pairing rejected');
    }
  }

  Future<void> _send(
    ProtocolBody body, {
    required int acknowledgement,
  }) =>
      peer.send(Envelope(
        protocolMajor: protocolMajor,
        sequence: ++_outgoingSequence,
        acknowledgement: acknowledgement,
        body: body,
      ));

  /// Closes an unpaired connection. After a successful handoff, the caller
  /// owns the peer and should close it through the session gateway instead.
  Future<void> close({int? code, String? reason}) async {
    if (_closed) return;
    _closed = true;
    await _subscription?.cancel();
    _subscription = null;
    if (!_authenticated) {
      await peer.close(code: code, reason: reason);
    }
    if (!_errors.isClosed) unawaited(_errors.close());
  }
}
