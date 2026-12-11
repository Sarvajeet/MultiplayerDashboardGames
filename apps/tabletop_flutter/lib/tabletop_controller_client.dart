import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:tt_protocol/tt_protocol.dart';
import 'package:tt_transport/tt_transport.dart';

import 'tabletop_controller_credentials.dart';

typedef TabletopTransportConnector = Future<TransportConnection> Function(Uri uri);

/// A terminal pairing failure. The saved credential must not be retried.
final class TabletopControllerPairingException implements Exception {
  const TabletopControllerPairingException(this.failure);

  /// Host-provided PairingFailure enum name, or 'unknown'.
  final String failure;

  bool get requiresNewInvite =>
      failure == 'invalidSessionToken' ||
      failure == 'sessionTokenExpired' ||
      failure == 'invalidTicket' ||
      failure == 'ticketExpired' ||
      failure == 'protocolMismatch';

  @override
  String toString() => 'Controller pairing failed: $failure';
}

/// Authenticates a phone controller against a host-issued QR invite or resumes
/// a previously paired seat using its rotating secure-storage token.
final class TabletopControllerClient {
  TabletopControllerClient._({
    required this.peer,
    required this.incoming,
    required this.welcome,
  });

  static const protocolMajor = 1;
  final ProtocolPeer peer;
  final StreamIterator<Envelope> incoming;
  final Welcome welcome;
  final StreamController<Envelope> _messages =
      StreamController<Envelope>.broadcast();
  bool _closed = false;
  int _actionCounter = 0;

  Stream<Envelope> get messages => _messages.stream;
  bool get isConnected => !_closed && peer.isOpen;

  static Future<TabletopControllerClient> connect({
    required Uri hostUri,
    required String invitePayload,
    TabletopTransportConnector? connector,
    String clientVersion = '0.1.0',
  }) async {
    if (hostUri.scheme != 'wss' && hostUri.scheme != 'ws') {
      throw ArgumentError('Host address must begin with wss:// or ws://.');
    }
    if (hostUri.scheme != 'wss' &&
        hostUri.host != 'localhost' &&
        hostUri.host != '127.0.0.1') {
      throw ArgumentError('Use a trusted wss:// host outside loopback.');
    }
    final invite = _parseInvite(invitePayload);
    return _connect(
      hostUri: hostUri,
      certificateSha256: invite.certificateSha256,
      pairingTicketId: invite.ticketId,
      pairingSecret: invite.secret,
      connector: connector,
      clientVersion: clientVersion,
    );
  }

  /// Reconnects with the seat token stored after the previous Welcome.
  ///
  /// The host rotates the token on successful use. Persist the returned
  /// [welcome] immediately, replacing the credential supplied here.
  static Future<TabletopControllerClient> connectWithResume({
    required TabletopControllerCredential credential,
    TabletopTransportConnector? connector,
    String clientVersion = '0.1.0',
  }) =>
      _connect(
        hostUri: credential.hostUri,
        certificateSha256: credential.certificateSha256,
        sessionToken: credential.sessionToken,
        expectedSessionId: credential.sessionId,
        expectedSeatId: credential.seatId,
        connector: connector,
        clientVersion: clientVersion,
      );

  static Future<TabletopControllerClient> _connect({
    required Uri hostUri,
    required String certificateSha256,
    String? pairingTicketId,
    List<int>? pairingSecret,
    List<int>? sessionToken,
    String? expectedSessionId,
    String? expectedSeatId,
    TabletopTransportConnector? connector,
    required String clientVersion,
  }) async {
    if ((sessionToken == null) ==
        (pairingTicketId == null || pairingSecret == null)) {
      throw ArgumentError('Provide either pairing credentials or a resume token.');
    }
    final transport = connector != null
        ? await connector(hostUri)
        : await WebSocketClient.connect(
            hostUri,
            certificateValidator: (certificate) =>
                _constantTimeFingerprintEquals(
              sha256.convert(certificate.der).toString(),
              certificateSha256,
            ),
          );
    final peer = ProtocolPeer(transport);
    final incoming = StreamIterator<Envelope>(peer.messages);

    try {
      if (!await incoming.moveNext().timeout(const Duration(seconds: 10))) {
        throw StateError('Host closed before sending a pairing challenge.');
      }
      final challengeEnvelope = incoming.current;
      final body = challengeEnvelope.body;
      if (body is! Challenge) {
        throw FormatException(
          'Expected a pairing challenge, received ${body.runtimeType}.',
        );
      }
      if (body.protocolMajor != protocolMajor) {
        throw FormatException(
          'Unsupported host protocol version ${body.protocolMajor}.',
        );
      }

      if (sessionToken != null && body.sessionId != expectedSessionId) {
        throw StateError(
          'The saved seat credential belongs to a different table session.',
        );
      }

      final hello = sessionToken != null
          ? Hello(
              clientVersion: clientVersion,
              minProtocolMajor: protocolMajor,
              maxProtocolMajor: protocolMajor,
              sessionToken: sessionToken,
            )
          : Hello(
              clientVersion: clientVersion,
              minProtocolMajor: protocolMajor,
              maxProtocolMajor: protocolMajor,
              pairingTicketId: pairingTicketId!,
              challengeId: body.challengeId,
              pairingProof: PairingAuthority.createProofFromQrPayload(
                ticketId: pairingTicketId,
                secret: pairingSecret!,
                challenge: body,
                protocolMajor: protocolMajor,
              ),
            );
      await peer.send(Envelope(
        protocolMajor: protocolMajor,
        sequence: 1,
        acknowledgement: challengeEnvelope.sequence,
        body: hello,
      ));
      if (!await incoming.moveNext().timeout(const Duration(seconds: 10))) {
        throw StateError('Host closed before pairing completed.');
      }
      final response = incoming.current.body;
      if (response is Notice && response.kind == 'pairing-rejected') {
        throw TabletopControllerPairingException(
          response.arguments.isEmpty ? 'unknown' : response.arguments.first,
        );
      }
      if (response is! Welcome) {
        throw FormatException(
          'Expected pairing welcome, received ${response.runtimeType}.',
        );
      }
      if (expectedSessionId != null &&
          (response.sessionId != expectedSessionId ||
              response.seatId != expectedSeatId)) {
        throw StateError('Host resumed a different table seat.');
      }
      final client = TabletopControllerClient._(
        peer: peer,
        incoming: incoming,
        welcome: response,
      );
      unawaited(client._pumpMessages());
      return client;
    } catch (_) {
      await incoming.cancel();
      await peer.close();
      rethrow;
    }
  }

  static _InviteData _parseInvite(String source) {
    final decoded = jsonDecode(source);
    if (decoded is! Map<String, dynamic>) {
      throw const FormatException(
        'Invite must be a JSON object from the host QR code.',
      );
    }
    final ticketId = decoded['ticketId'];
    final secret = decoded['secret'];
    if (ticketId is! String ||
        ticketId.isEmpty ||
        secret is! String ||
        secret.isEmpty) {
      throw const FormatException('Invite must contain ticketId and secret.');
    }
    final bytes = base64Url.decode(base64Url.normalize(secret));
    if (bytes.length != 32) {
      throw const FormatException('Invite secret has an invalid length.');
    }

    final fingerprintValue = decoded['certificateSha256'];
    if (fingerprintValue is! String ||
        !RegExp(r'^[0-9a-fA-F:]{64,95}$').hasMatch(fingerprintValue)) {
      throw const FormatException(
        'Invite certificate fingerprint is invalid.',
      );
    }
    final fingerprint = fingerprintValue.replaceAll(':', '').toLowerCase();
    return _InviteData(ticketId, bytes, fingerprint);
  }

  Future<void> _pumpMessages() async {
    try {
      while (!_closed && await incoming.moveNext()) {
        if (!_messages.isClosed) _messages.add(incoming.current);
      }
    } catch (error, stackTrace) {
      if (!_messages.isClosed) _messages.addError(error, stackTrace);
    } finally {
      if (!_messages.isClosed) await _messages.close();
    }
  }

  Future<void> requestSnapshot() => peer.sendNext(
        protocolMajor: protocolMajor,
        acknowledgement: 0,
        body: const RequestSnapshot(reason: 'controller-reconnect'),
      );

  Future<String> submitAction({
    required int baseVersion,
    required List<int> encodedAction,
    String? clientActionId,
  }) async {
    if (!isConnected) throw StateError('Controller is not connected.');
    final actionId = clientActionId ??
        'phone-${DateTime.now().microsecondsSinceEpoch}-${++_actionCounter}';
    if (actionId.isEmpty) {
      throw ArgumentError.value(clientActionId, 'clientActionId');
    }
    await peer.sendNext(
      protocolMajor: protocolMajor,
      acknowledgement: 0,
      body: ActionRequest(
        clientActionId: actionId,
        baseVersion: baseVersion,
        action: Uint8List.fromList(encodedAction),
        estimatedHostTimeMicros: DateTime.now().microsecondsSinceEpoch,
      ),
    );
    return actionId;
  }

  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    await incoming.cancel();
    await peer.close();
    if (!_messages.isClosed) await _messages.close();
  }
}

final class _InviteData {
  const _InviteData(this.ticketId, this.secret, this.certificateSha256);
  final String ticketId;
  final List<int> secret;
  final String certificateSha256;
}

bool _constantTimeFingerprintEquals(String actual, String expected) {
  if (actual.length != expected.length) return false;
  var difference = 0;
  for (var index = 0; index < actual.length; index++) {
    difference |= actual.codeUnitAt(index) ^ expected.codeUnitAt(index);
  }
  return difference == 0;
}
