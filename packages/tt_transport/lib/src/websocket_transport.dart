import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

/// Validates a peer certificate when the caller supplies an out-of-band pin.
///
/// The validator should compare the certificate DER bytes against a trusted
/// fingerprint obtained through the pairing flow (for example, from the TV QR
/// code). Never accept every certificate in production.
typedef CertificateValidator = bool Function(X509Certificate certificate);

/// Binary message channel shared by LAN and relay-backed connections.
///
/// The protocol package owns message encoding. This layer only moves opaque
/// binary frames and deliberately has no knowledge of game actions or state.
abstract interface class TransportConnection {
  Stream<Uint8List> get messages;

  bool get isOpen;

  bool get isSecure;

  Future<void> send(Uint8List message);

  Future<void> close({int? code, String? reason});
}

/// A host-side WebSocket endpoint. It can bind a plain socket for local tests
/// or a TLS socket when supplied a server [SecurityContext].
final class WebSocketHost {
  WebSocketHost._({
    required HttpServer server,
    required this.path,
    required this.maxFrameBytes,
    required this.onConnection,
    required this.isSecure,
    required this.pingInterval,
  }) : _server = server {
    _server.listen(_upgrade);
  }

  static Future<WebSocketHost> bind({
    InternetAddress? address,
    int port = 0,
    String path = '/ws',
    SecurityContext? securityContext,
    int maxFrameBytes = 64 * 1024,
    Duration? pingInterval = const Duration(seconds: 20),
    required void Function(TransportConnection connection) onConnection,
  }) async {
    _validatePathAndLimit(path, maxFrameBytes);
    final bindAddress = address ?? InternetAddress.anyIPv4;
    final server = securityContext == null
        ? await HttpServer.bind(bindAddress, port)
        : await HttpServer.bindSecure(
            bindAddress,
            port,
            securityContext,
          );
    return WebSocketHost._(
      server: server,
      path: path,
      maxFrameBytes: maxFrameBytes,
      onConnection: onConnection,
      isSecure: securityContext != null,
      pingInterval: pingInterval,
    );
  }

  final HttpServer _server;
  final Set<_IoWebSocketConnection> _connections = {};
  final String path;
  final int maxFrameBytes;
  final void Function(TransportConnection connection) onConnection;
  final bool isSecure;
  final Duration? pingInterval;
  bool _closed = false;

  int get port => _server.port;
  bool get isOpen => !_closed;

  Future<void> _upgrade(HttpRequest request) async {
    if (_closed) {
      request.response.statusCode = HttpStatus.serviceUnavailable;
      await request.response.close();
      return;
    }
    if (request.uri.path != path ||
        !WebSocketTransformer.isUpgradeRequest(request)) {
      request.response.statusCode = HttpStatus.notFound;
      await request.response.close();
      return;
    }

    try {
      final socket = await WebSocketTransformer.upgrade(request);
      socket.pingInterval = pingInterval;
      late final _IoWebSocketConnection connection;
      connection = _IoWebSocketConnection(
        socket,
        maxFrameBytes: maxFrameBytes,
        isSecure: isSecure,
        onClosed: () => _connections.remove(connection),
      );
      _connections.add(connection);
      try {
        onConnection(connection);
      } catch (_) {
        await connection.close(
          code: WebSocket.internalServerError,
          reason: 'Connection handler failed',
        );
      }
    } catch (_) {
      if (!request.response.headersSent) {
        request.response.statusCode = HttpStatus.badRequest;
        await request.response.close();
      }
    }
  }

  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    final connections = List<_IoWebSocketConnection>.of(_connections);
    await Future.wait(
      connections.map((connection) => connection.close(
            code: WebSocketStatus.goingAway,
            reason: 'Host shutting down',
          )),
    );
    await _server.close(force: true);
  }
}

/// Controller-side WebSocket connector.
///
/// For a pinned self-signed LAN certificate, provide a validator that checks
/// the peer certificate against the fingerprint delivered during pairing.
final class WebSocketClient {
  WebSocketClient._();

  static Future<TransportConnection> connect(
    Uri uri, {
    Iterable<String>? protocols,
    CertificateValidator? certificateValidator,
    int maxFrameBytes = 64 * 1024,
    Duration? pingInterval = const Duration(seconds: 20),
  }) async {
    if (uri.scheme != 'ws' && uri.scheme != 'wss') {
      throw ArgumentError.value(uri, 'uri', 'Expected a ws:// or wss:// URI.');
    }
    if (certificateValidator != null && uri.scheme != 'wss') {
      throw ArgumentError('Certificate validation requires a wss:// URI.');
    }
    if (maxFrameBytes < 1) {
      throw ArgumentError.value(maxFrameBytes, 'maxFrameBytes');
    }

    HttpClient? httpClient;
    try {
      if (certificateValidator != null) {
        // Do not silently fall back to system roots: every certificate must
        // pass the caller's explicit pairing fingerprint check.
        httpClient = HttpClient(
          context: SecurityContext(withTrustedRoots: false),
        );
        httpClient.badCertificateCallback =
            (certificate, host, port) => certificateValidator(certificate);
      }
      final socket = await WebSocket.connect(
        uri.toString(),
        protocols: protocols,
        customClient: httpClient,
      );
      socket.pingInterval = pingInterval;
      return _IoWebSocketConnection(
        socket,
        maxFrameBytes: maxFrameBytes,
        isSecure: uri.scheme == 'wss',
        httpClient: httpClient,
      );
    } catch (_) {
      httpClient?.close(force: true);
      rethrow;
    }
  }
}

final class _IoWebSocketConnection implements TransportConnection {
  _IoWebSocketConnection(
    this._socket, {
    required this.maxFrameBytes,
    required this.isSecure,
    this.onClosed,
    this.httpClient,
  }) {
    _subscription = _socket.listen(
      _onFrame,
      onError: (Object error, StackTrace stackTrace) {
        if (!_messages.isClosed) _messages.addError(error, stackTrace);
      },
      onDone: _finish,
      cancelOnError: false,
    );
  }

  final WebSocket _socket;
  final int maxFrameBytes;
  @override
  final bool isSecure;
  final HttpClient? httpClient;
  final void Function()? onClosed;
  final StreamController<Uint8List> _messages =
      StreamController<Uint8List>();
  late final StreamSubscription<dynamic> _subscription;
  bool _closed = false;

  @override
  Stream<Uint8List> get messages => _messages.stream;

  @override
  bool get isOpen => !_closed && _socket.readyState == WebSocket.open;

  void _onFrame(dynamic frame) {
    if (frame is! List<int>) {
      if (!_messages.isClosed) {
        _messages.addError(
          const FormatException('Only binary WebSocket frames are supported.'),
        );
      }
      unawaited(close(
        code: WebSocketStatus.unsupportedData,
        reason: 'Binary frames required',
      ));
      return;
    }
    if (frame.length > maxFrameBytes) {
      if (!_messages.isClosed) {
        _messages.addError(
          FormatException('Frame exceeds the $maxFrameBytes byte limit.'),
        );
      }
      unawaited(close(
        code: WebSocketStatus.messageTooBig,
        reason: 'Frame too large',
      ));
      return;
    }
    if (!_messages.isClosed) _messages.add(Uint8List.fromList(frame));
  }

  @override
  Future<void> send(Uint8List message) async {
    if (!isOpen) throw StateError('WebSocket connection is closed.');
    if (message.length > maxFrameBytes) {
      throw ArgumentError.value(
        message.length,
        'message.length',
        'Frame exceeds the $maxFrameBytes byte limit.',
      );
    }
    _socket.add(message);
    await _socket.flush();
  }

  @override
  Future<void> close({int? code, String? reason}) async {
    if (_closed) return;
    try {
      await _socket.close(code, reason);
    } finally {
      _finish();
    }
  }

  void _finish() {
    if (_closed) return;
    _closed = true;
    if (!_messages.isClosed) unawaited(_messages.close());
    onClosed?.call();
    httpClient?.close(force: true);
  }
}

void _validatePathAndLimit(String path, int maxFrameBytes) {
  if (!path.startsWith('/') || path.contains('?') || path.contains('#')) {
    throw ArgumentError.value(path, 'path', 'Expected an absolute URL path.');
  }
  if (maxFrameBytes < 1) {
    throw ArgumentError.value(maxFrameBytes, 'maxFrameBytes');
  }
}
