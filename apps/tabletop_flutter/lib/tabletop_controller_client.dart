import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';

import 'package:tt_protocol/tt_protocol.dart';
import 'package:tt_transport/tt_transport.dart';

typedef TabletopTransportConnector = Future<TransportConnection> Function(Uri uri);

/// Authenticates a phone controller against a host-issued QR invite.
///
/// The service deliberately exposes opaque protocol snapshots. Game-specific
/// codecs belong to game-family adapters, not to the networking layer.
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
    if (hostUri.scheme != 'wss' && hostUri.host != 'localhost' &&
        hostUri.host != '127.0.0.1') {
      throw ArgumentError('Use a trusted wss:// host outside loopback.');
    }
    final invite = _parseInvite(invitePayload);
    final transport = await (connector ??
        ((uri) => WebSocketClient.connect(
              uri,
              certificateValidator: invite.certificateSha256 == null
                  ? null
                  : (certificate) =>
                      _constantTimeFingerprintEquals(
                        sha256.convert(certificate.der).toString(),
                        invite.certificateSha256!,
                      ),
            )))(hostUri);
    final peer = ProtocolPeer(transport);
    final incoming = StreamIterator<Envelope>(peer.messages);

    try {
      if (!await incoming.moveNext().timeout(const Duration(seconds: 10))) {
        throw StateError('Host closed before sending a pairing challenge.');
      }
      final challengeEnvelope = incoming.current;
      final body = challengeEnvelope.body;
      if (body is! Challenge) {
        throw FormatException('Expected a pairing challenge, received ${body.runtimeType}.');
      }
      if (body.protocolMajor != protocolMajor) {
        throw FormatException('Unsupported host protocol version ${body.protocolMajor}.');
      }
      final proof = PairingAuthority.createProofFromQrPayload(
        ticketId: invite.ticketId,
        secret: invite.secret,
        challenge: body,
        protocolMajor: protocolMajor,
      );
      await peer.send(Envelope(
        protocolMajor: protocolMajor,
        sequence: 1,
        acknowledgement: challengeEnvelope.sequence,
        body: Hello(
          clientVersion: clientVersion,
          minProtocolMajor: protocolMajor,
          maxProtocolMajor: protocolMajor,
          pairingTicketId: invite.ticketId,
          challengeId: body.challengeId,
          pairingProof: proof,
        ),
      ));
      if (!await incoming.moveNext().timeout(const Duration(seconds: 10))) {
        throw StateError('Host closed before pairing completed.');
      }
      final response = incoming.current.body;
      if (response is Notice && response.kind == 'pairing-rejected') {
        throw StateError('Pairing rejected: ${response.arguments.join(', ')}');
      }
      if (response is! Welcome) {
        throw FormatException('Expected pairing welcome, received ${response.runtimeType}.');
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
      throw const FormatException('Invite must be a JSON object from the host QR code.');
    }
    final ticketId = decoded['ticketId'];
    final secret = decoded['secret'];
    if (ticketId is! String || ticketId.isEmpty ||
        secret is! String || secret.isEmpty) {
      throw const FormatException('Invite must contain ticketId and secret.');
    }
    final normalised = base64Url.normalize(secret);
    final bytes = base64Url.decode(normalised);
    if (bytes.length != 32) {
      throw const FormatException('Invite secret has an invalid length.');
    }
    final fingerprintValue = decoded['certificateSha256'];
    if (fingerprintValue != null &&
        (fingerprintValue is! String ||
            !RegExp(r'^[0-9a-fA-F:]{64,95}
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
  }) async {
    if (!isConnected) throw StateError('Controller is not connected.');
    final actionId = 'phone-${DateTime.now().microsecondsSinceEpoch}-${++_actionCounter}';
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
  const _InviteData(this.ticketId, this.secret);
  final String ticketId;
  final List<int> secret;
}
)
                .hasMatch(fingerprintValue))) {
      throw const FormatException('Invite certificate fingerprint is invalid.');
    }
    final fingerprint = fingerprintValue is String
        ? fingerprintValue.replaceAll(':', '').toLowerCase()
        : null;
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
  }) async {
    if (!isConnected) throw StateError('Controller is not connected.');
    final actionId = 'phone-${DateTime.now().microsecondsSinceEpoch}-${++_actionCounter}';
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
  const _InviteData(this.ticketId, this.secret);
  final String ticketId;
  final List<int> secret;
}
