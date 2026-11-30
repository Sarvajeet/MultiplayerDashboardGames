import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:tt_transport/tt_transport.dart';

const int _maxSafeInteger = 0x1fffffffffffff;
const int _maxSafeSignedInteger = 0xfffffffffffff;

sealed class ProtocolBody {
  const ProtocolBody();
}

final class Hello extends ProtocolBody {
  Hello({
    required this.clientVersion,
    required this.minProtocolMajor,
    required this.maxProtocolMajor,
    List<int> pairingProof = const [],
    this.pairingTicketId = '',
    List<int> challengeId = const [],
    List<int> sessionToken = const [],
  })  : pairingProof = Uint8List.fromList(pairingProof),
        challengeId = Uint8List.fromList(challengeId),
        sessionToken = Uint8List.fromList(sessionToken) {
    if (minProtocolMajor < 1 || maxProtocolMajor < minProtocolMajor) {
      throw ArgumentError('Invalid supported protocol-major range.');
    }
    if (this.sessionToken.isNotEmpty &&
        (pairingTicketId.isNotEmpty ||
            this.challengeId.isNotEmpty ||
            this.pairingProof.isNotEmpty)) {
      throw ArgumentError(
        'A resume token cannot be combined with a new-pairing proof.',
      );
    }
  }

  final String clientVersion;
  final int minProtocolMajor;
  final int maxProtocolMajor;
  final Uint8List pairingProof;
  final String pairingTicketId;
  final Uint8List challengeId;
  final Uint8List sessionToken;
}


/// A short-lived host nonce used to bind pairing proofs to one connection.
final class Challenge extends ProtocolBody {
  Challenge({
    required List<int> challengeId,
    required List<int> nonce,
    required this.sessionId,
    required this.protocolMajor,
  })  : challengeId = Uint8List.fromList(challengeId),
        nonce = Uint8List.fromList(nonce) {
    if (this.challengeId.isEmpty || this.nonce.length < 16) {
      throw ArgumentError('Challenge id and nonce must be present.');
    }
    if (sessionId.isEmpty || protocolMajor < 1) {
      throw ArgumentError('Challenge requires a session and protocol major.');
    }
  }

  final Uint8List challengeId;
  final Uint8List nonce;
  final String sessionId;
  final int protocolMajor;
}

final class Welcome extends ProtocolBody {
  Welcome({
    required this.sessionId,
    required this.seatId,
    required List<int> sessionToken,
    required this.stateVersion,
  }) : sessionToken = Uint8List.fromList(sessionToken) {
    _validateCounter(stateVersion, 'stateVersion');
    if (sessionId.isEmpty || seatId.isEmpty) {
      throw ArgumentError('Welcome requires a session id and seat id.');
    }
  }

  final String sessionId;
  final String seatId;
  final Uint8List sessionToken;
  final int stateVersion;
}

final class ActionRequest extends ProtocolBody {
  ActionRequest({
    required this.clientActionId,
    required this.baseVersion,
    required List<int> action,
    this.estimatedHostTimeMicros,
  }) : action = Uint8List.fromList(action) {
    _validateCounter(baseVersion, 'baseVersion');
    if (clientActionId.isEmpty || this.action.isEmpty) {
      throw ArgumentError('Action request requires an id and action bytes.');
    }
    if (estimatedHostTimeMicros != null) {
      _validateSigned(estimatedHostTimeMicros!, 'estimatedHostTimeMicros');
    }
  }

  final String clientActionId;
  final int baseVersion;
  final Uint8List action;
  final int? estimatedHostTimeMicros;
}

final class ActionResult extends ProtocolBody {
  ActionResult({
    required this.clientActionId,
    required this.stateVersion,
    required this.accepted,
    this.reasonCode = '',
    this.message = '',
  }) {
    _validateCounter(stateVersion, 'stateVersion');
    if (clientActionId.isEmpty) {
      throw ArgumentError('Action result requires a client action id.');
    }
    if (accepted && reasonCode.isNotEmpty) {
      throw ArgumentError('An accepted action cannot include a rejection code.');
    }
  }

  final String clientActionId;
  final int stateVersion;
  final bool accepted;
  final String reasonCode;
  final String message;
}

final class Snapshot extends ProtocolBody {
  Snapshot({
    required this.stateVersion,
    required List<int> publicView,
    List<int> privateView = const [],
    Iterable<List<int>> legalActions = const [],
    List<int> stage = const [],
  })  : publicView = Uint8List.fromList(publicView),
        privateView = Uint8List.fromList(privateView),
        legalActions = List.unmodifiable(
          legalActions.map((bytes) => Uint8List.fromList(bytes)),
        ),
        stage = Uint8List.fromList(stage) {
    _validateCounter(stateVersion, 'stateVersion');
    if (this.publicView.isEmpty) {
      throw ArgumentError('Snapshot requires a public view.');
    }
  }

  final int stateVersion;
  final Uint8List publicView;
  final Uint8List privateView;
  final List<Uint8List> legalActions;
  final Uint8List stage;
}

final class EventBatch extends ProtocolBody {
  EventBatch({
    required this.stateVersion,
    Iterable<List<int>> events = const [],
    Iterable<List<int>> legalActions = const [],
    List<int> stage = const [],
  })  : events = List.unmodifiable(events.map(Uint8List.fromList)),
        legalActions = List.unmodifiable(legalActions.map(Uint8List.fromList)),
        stage = Uint8List.fromList(stage) {
    _validateCounter(stateVersion, 'stateVersion');
  }

  final int stateVersion;
  final List<Uint8List> events;
  final List<Uint8List> legalActions;
  final Uint8List stage;
}

final class Ping extends ProtocolBody {
  Ping(this.timestampMicros) {
    _validateCounter(timestampMicros, 'timestampMicros');
  }
  final int timestampMicros;
}

final class Pong extends ProtocolBody {
  Pong({
    required this.clientTimestampMicros,
    required this.hostTimestampMicros,
  }) {
    _validateCounter(clientTimestampMicros, 'clientTimestampMicros');
    _validateCounter(hostTimestampMicros, 'hostTimestampMicros');
  }
  final int clientTimestampMicros;
  final int hostTimestampMicros;
}

final class Notice extends ProtocolBody {
  Notice({
    required this.kind,
    required this.localizationKey,
    Iterable<String> arguments = const [],
  }) : arguments = List.unmodifiable(arguments) {
    if (kind.isEmpty || localizationKey.isEmpty) {
      throw ArgumentError('Notice requires a kind and localization key.');
    }
  }
  final String kind;
  final String localizationKey;
  final List<String> arguments;
}

final class Emote extends ProtocolBody {
  Emote(this.emoteId) {
    if (emoteId.isEmpty) throw ArgumentError('Emote id cannot be empty.');
  }
  final String emoteId;
}

final class RequestSnapshot extends ProtocolBody {
  const RequestSnapshot({this.reason = ''});
  final String reason;
}

final class Envelope {
  Envelope({
    required this.protocolMajor,
    required this.sequence,
    required this.acknowledgement,
    required this.body,
  }) {
    if (protocolMajor < 1 || protocolMajor > 0xffffffff) {
      throw ArgumentError.value(protocolMajor, 'protocolMajor');
    }
    _validateCounter(sequence, 'sequence');
    _validateCounter(acknowledgement, 'acknowledgement');
  }

  final int protocolMajor;
  final int sequence;
  final int acknowledgement;
  final ProtocolBody body;
}

/// Tabletop Protocol Buffers encoder/decoder. Unknown fields are skipped;
/// malformed lengths, invalid tags and unsupported wire types are rejected.
abstract final class EnvelopeCodec {
  static Uint8List encode(Envelope envelope) {
    final writer = _ProtoWriter()
      ..uint(1, envelope.protocolMajor)
      ..uint(2, envelope.sequence)
      ..uint(3, envelope.acknowledgement);
    final body = envelope.body;

    if (body is Hello) {
      writer.message(10, _encodeHello(body));
    } else if (body is Welcome) {
      writer.message(11, _encodeWelcome(body));
    } else if (body is Challenge) {
      writer.message(12, _encodeChallenge(body));
    } else if (body is ActionRequest) {
      writer.message(15, _encodeActionRequest(body));
    } else if (body is ActionResult) {
      writer.message(16, _encodeActionResult(body));
    } else if (body is Snapshot) {
      writer.message(17, _encodeSnapshot(body));
    } else if (body is EventBatch) {
      writer.message(18, _encodeEventBatch(body));
    } else if (body is Ping) {
      writer.message(19, _encodePing(body));
    } else if (body is Pong) {
      writer.message(20, _encodePong(body));
    } else if (body is Notice) {
      writer.message(22, _encodeNotice(body));
    } else if (body is Emote) {
      writer.message(23, _encodeEmote(body));
    } else if (body is RequestSnapshot) {
      writer.message(24, _encodeRequestSnapshot(body));
    } else {
      throw ArgumentError('Unsupported protocol body: ' + body.runtimeType.toString());
    }
    return writer.takeBytes();
  }

  static Envelope decode(List<int> bytes) {
    final fields = _readFields(bytes);
    final protocolMajor = _singleUint(fields, 1, required: true);
    final sequence = _singleUint(fields, 2);
    final acknowledgement = _singleUint(fields, 3);
    const bodyNumbers = [10, 11, 12, 15, 16, 17, 18, 19, 20, 22, 23, 24];
    final presentBodies = bodyNumbers
        .where((number) => fields.any((field) => field.number == number))
        .toList();
    if (presentBodies.length != 1) {
      throw const FormatException('Envelope must contain exactly one body.');
    }
    final bodyField = _singleBytes(
      fields,
      presentBodies.single,
      required: true,
    )!;
    final body = switch (presentBodies.single) {
      10 => _decodeHello(bodyField),
      11 => _decodeWelcome(bodyField),
      12 => _decodeChallenge(bodyField),
      15 => _decodeActionRequest(bodyField),
      16 => _decodeActionResult(bodyField),
      17 => _decodeSnapshot(bodyField),
      18 => _decodeEventBatch(bodyField),
      19 => _decodePing(bodyField),
      20 => _decodePong(bodyField),
      22 => _decodeNotice(bodyField),
      23 => _decodeEmote(bodyField),
      24 => _decodeRequestSnapshot(bodyField),
      _ => throw const FormatException('Unknown envelope body.'),
    };
    return Envelope(
      protocolMajor: protocolMajor,
      sequence: sequence,
      acknowledgement: acknowledgement,
      body: body,
    );
  }

  static Uint8List _encodeHello(Hello body) {
    final writer = _ProtoWriter()
      ..string(1, body.clientVersion)
      ..uint(2, body.minProtocolMajor)
      ..uint(3, body.maxProtocolMajor)
      ..bytes(4, body.pairingProof);
    if (body.pairingTicketId.isNotEmpty) {
      writer.string(5, body.pairingTicketId);
    }
    writer.bytes(6, body.challengeId);
    writer.bytes(7, body.sessionToken);
    return writer.takeBytes();
  }

  static Hello _decodeHello(Uint8List bytes) {
    final fields = _readFields(bytes);
    return Hello(
      clientVersion: _singleString(fields, 1),
      minProtocolMajor: _singleUint(fields, 2),
      maxProtocolMajor: _singleUint(fields, 3),
      pairingProof: _singleBytes(fields, 4) ?? [],
      pairingTicketId: _singleString(fields, 5),
      challengeId: _singleBytes(fields, 6) ?? [],
      sessionToken: _singleBytes(fields, 7) ?? [],
    );
  }

  static Uint8List _encodeChallenge(Challenge body) => (_ProtoWriter()
        ..bytes(1, body.challengeId)
        ..bytes(2, body.nonce)
        ..string(3, body.sessionId)
        ..uint(4, body.protocolMajor))
      .takeBytes();

  static Challenge _decodeChallenge(Uint8List bytes) {
    final fields = _readFields(bytes);
    return Challenge(
      challengeId: _singleBytes(fields, 1) ?? [],
      nonce: _singleBytes(fields, 2) ?? [],
      sessionId: _singleString(fields, 3),
      protocolMajor: _singleUint(fields, 4),
    );
  }

  static Uint8List _encodeWelcome(Welcome body) => (_ProtoWriter()
        ..string(1, body.sessionId)
        ..string(2, body.seatId)
        ..bytes(3, body.sessionToken)
        ..uint(4, body.stateVersion))
      .takeBytes();

  static Welcome _decodeWelcome(Uint8List bytes) {
    final fields = _readFields(bytes);
    return Welcome(
      sessionId: _singleString(fields, 1),
      seatId: _singleString(fields, 2),
      sessionToken: _singleBytes(fields, 3) ?? [],
      stateVersion: _singleUint(fields, 4),
    );
  }

  static Uint8List _encodeActionRequest(ActionRequest body) {
    final writer = _ProtoWriter()
      ..string(1, body.clientActionId)
      ..uint(2, body.baseVersion)
      ..bytes(3, body.action);
    if (body.estimatedHostTimeMicros != null) {
      writer.sint(4, body.estimatedHostTimeMicros!);
    }
    return writer.takeBytes();
  }

  static ActionRequest _decodeActionRequest(Uint8List bytes) {
    final fields = _readFields(bytes);
    return ActionRequest(
      clientActionId: _singleString(fields, 1),
      baseVersion: _singleUint(fields, 2),
      action: _singleBytes(fields, 3) ?? [],
      estimatedHostTimeMicros: _hasField(fields, 4)
          ? _singleSint(fields, 4)
          : null,
    );
  }

  static Uint8List _encodeActionResult(ActionResult body) => (_ProtoWriter()
        ..string(1, body.clientActionId)
        ..uint(2, body.stateVersion)
        ..uint(3, body.accepted ? 1 : 0)
        ..string(4, body.reasonCode)
        ..string(5, body.message))
      .takeBytes();

  static ActionResult _decodeActionResult(Uint8List bytes) {
    final fields = _readFields(bytes);
    return ActionResult(
      clientActionId: _singleString(fields, 1),
      stateVersion: _singleUint(fields, 2),
      accepted: _singleUint(fields, 3) != 0,
      reasonCode: _singleString(fields, 4),
      message: _singleString(fields, 5),
    );
  }

  static Uint8List _encodeSnapshot(Snapshot body) {
    final writer = _ProtoWriter()
      ..uint(1, body.stateVersion)
      ..bytes(2, body.publicView)
      ..bytes(3, body.privateView);
    for (final action in body.legalActions) {
      writer.bytes(4, action);
    }
    writer.bytes(5, body.stage);
    return writer.takeBytes();
  }

  static Snapshot _decodeSnapshot(Uint8List bytes) {
    final fields = _readFields(bytes);
    return Snapshot(
      stateVersion: _singleUint(fields, 1),
      publicView: _singleBytes(fields, 2) ?? [],
      privateView: _singleBytes(fields, 3) ?? [],
      legalActions: _repeatedBytes(fields, 4),
      stage: _singleBytes(fields, 5) ?? [],
    );
  }

  static Uint8List _encodeEventBatch(EventBatch body) {
    final writer = _ProtoWriter()..uint(1, body.stateVersion);
    for (final event in body.events) {
      writer.bytes(2, event);
    }
    for (final action in body.legalActions) {
      writer.bytes(3, action);
    }
    writer.bytes(4, body.stage);
    return writer.takeBytes();
  }

  static EventBatch _decodeEventBatch(Uint8List bytes) {
    final fields = _readFields(bytes);
    return EventBatch(
      stateVersion: _singleUint(fields, 1),
      events: _repeatedBytes(fields, 2),
      legalActions: _repeatedBytes(fields, 3),
      stage: _singleBytes(fields, 4) ?? [],
    );
  }

  static Uint8List _encodePing(Ping body) =>
      (_ProtoWriter()..uint(1, body.timestampMicros)).takeBytes();

  static Ping _decodePing(Uint8List bytes) =>
      Ping(_singleUint(_readFields(bytes), 1));

  static Uint8List _encodePong(Pong body) => (_ProtoWriter()
        ..uint(1, body.clientTimestampMicros)
        ..uint(2, body.hostTimestampMicros))
      .takeBytes();

  static Pong _decodePong(Uint8List bytes) {
    final fields = _readFields(bytes);
    return Pong(
      clientTimestampMicros: _singleUint(fields, 1),
      hostTimestampMicros: _singleUint(fields, 2),
    );
  }

  static Uint8List _encodeNotice(Notice body) {
    final writer = _ProtoWriter()
      ..string(1, body.kind)
      ..string(2, body.localizationKey);
    for (final argument in body.arguments) {
      writer.string(3, argument);
    }
    return writer.takeBytes();
  }

  static Notice _decodeNotice(Uint8List bytes) {
    final fields = _readFields(bytes);
    return Notice(
      kind: _singleString(fields, 1),
      localizationKey: _singleString(fields, 2),
      arguments: _repeatedStrings(fields, 3),
    );
  }

  static Uint8List _encodeEmote(Emote body) =>
      (_ProtoWriter()..string(1, body.emoteId)).takeBytes();

  static Emote _decodeEmote(Uint8List bytes) =>
      Emote(_singleString(_readFields(bytes), 1));

  static Uint8List _encodeRequestSnapshot(RequestSnapshot body) =>
      (_ProtoWriter()..string(1, body.reason)).takeBytes();

  static RequestSnapshot _decodeRequestSnapshot(Uint8List bytes) =>
      RequestSnapshot(reason: _singleString(_readFields(bytes), 1));
}

/// A typed view of an opaque binary [TransportConnection].
/// Authentication remains the responsibility of the host pairing/session layer.
final class ProtocolPeer {
  ProtocolPeer(
    this.transport, {
    Set<int> supportedProtocolMajors = const {1},
  }) : supportedProtocolMajors = Set.unmodifiable(supportedProtocolMajors) {
    _incoming = StreamController<Envelope>();
    if (this.supportedProtocolMajors.isEmpty ||
        this.supportedProtocolMajors.any((major) => major < 1)) {
      throw ArgumentError('At least one positive protocol major is required.');
    }
    _subscription = transport.messages.listen(
      _onMessage,
      onError: (Object error, StackTrace stackTrace) {
        if (!_incoming.isClosed) _incoming.addError(error, stackTrace);
      },
      onDone: _finish,
    );
  }

  final TransportConnection transport;
  final Set<int> supportedProtocolMajors;
  late final StreamController<Envelope> _incoming;
  late final StreamSubscription<Uint8List> _subscription;
  final Completer<void> _done = Completer<void>();
  int _lastSentSequence = 0;
  bool _closed = false;

  Stream<Envelope> get messages => _incoming.stream;
  Future<void> get done => _done.future;
  bool get isOpen => !_closed && transport.isOpen;
  int get lastSentSequence => _lastSentSequence;

  /// Sends a caller-numbered envelope and advances the local sequence floor.
  Future<void> send(Envelope envelope) {
    if (envelope.sequence > _lastSentSequence) {
      _lastSentSequence = envelope.sequence;
    }
    return transport.send(EnvelopeCodec.encode(envelope));
  }

  /// Allocates the next sequence for this connection's outbound stream.
  ///
  /// Handshake and gameplay share the same ProtocolPeer, so sequence numbers
  /// remain monotonic when ownership moves from pairing to the session gateway.
  Future<void> sendNext({
    required int protocolMajor,
    required int acknowledgement,
    required ProtocolBody body,
  }) {
    final sequence = ++_lastSentSequence;
    return send(Envelope(
      protocolMajor: protocolMajor,
      sequence: sequence,
      acknowledgement: acknowledgement,
      body: body,
    ));
  }

  void _onMessage(Uint8List bytes) {
    try {
      final envelope = EnvelopeCodec.decode(bytes);
      if (!supportedProtocolMajors.contains(envelope.protocolMajor)) {
        throw FormatException(
          'Unsupported protocol major: ' + envelope.protocolMajor.toString(),
        );
      }
      if (!_incoming.isClosed) _incoming.add(envelope);
    } catch (error, stackTrace) {
      if (!_incoming.isClosed) _incoming.addError(error, stackTrace);
      unawaited(close(
        code: 1002,
        reason: 'Invalid or unsupported protocol message',
      ));
    }
  }

  Future<void> close({int? code, String? reason}) async {
    if (_closed) return;
    _closed = true;
    await _subscription.cancel();
    await transport.close(code: code, reason: reason);
    if (!_incoming.isClosed) unawaited(_incoming.close());
  }

  void _finish() {
    if (_closed) return;
    _closed = true;
    if (!_incoming.isClosed) unawaited(_incoming.close());
  }
}

final class _ProtoField {
  const _ProtoField(this.number, this.wireType, {this.integer, this.data});
  final int number;
  final int wireType;
  final int? integer;
  final Uint8List? data;
}

final class _ProtoWriter {
  final List<int> _output = [];

  void uint(int number, int value) {
    _validateCounter(value, 'protobuf value');
    _tag(number, 0);
    _varint(value);
  }

  void sint(int number, int value) {
    _validateSigned(value, 'protobuf value');
    _tag(number, 0);
    _varint((value << 1) ^ (value < 0 ? -1 : 0));
  }

  void string(int number, String value) => bytes(number, utf8.encode(value));
  void message(int number, List<int> value) => bytes(number, value);

  void bytes(int number, List<int> value) {
    _tag(number, 2);
    _varint(value.length);
    _output.addAll(value);
  }

  void _tag(int number, int wireType) {
    if (number < 1 || number > 0x1fffffff) {
      throw ArgumentError.value(number, 'number');
    }
    _varint((number << 3) | wireType);
  }

  void _varint(int value) {
    if (value < 0) throw ArgumentError.value(value, 'value');
    var remaining = value;
    while (remaining >= 0x80) {
      _output.add((remaining & 0x7f) | 0x80);
      remaining = remaining >> 7;
    }
    _output.add(remaining);
  }

  Uint8List takeBytes() => Uint8List.fromList(_output);
}

List<_ProtoField> _readFields(List<int> bytes) {
  final reader = _ProtoReader(bytes);
  final fields = <_ProtoField>[];
  while (!reader.isAtEnd) {
    final tag = reader.varint();
    final number = tag >> 3;
    final wireType = tag & 7;
    if (number == 0) throw const FormatException('Invalid protobuf field 0.');
    switch (wireType) {
      case 0:
        fields.add(_ProtoField(number, wireType, integer: reader.varint()));
        break;
      case 1:
        reader.skip(8);
        break;
      case 2:
        fields.add(_ProtoField(number, wireType, data: reader.lengthDelimited()));
        break;
      case 5:
        reader.skip(4);
        break;
      default:
        throw FormatException('Unsupported protobuf wire type: $wireType.');
    }
  }
  return fields;
}

final class _ProtoReader {
  _ProtoReader(this.bytes);
  final List<int> bytes;
  int offset = 0;
  bool get isAtEnd => offset == bytes.length;

  int varint() {
    var result = 0;
    var shift = 0;
    while (shift <= 56) {
      if (offset >= bytes.length) {
        throw const FormatException('Unexpected end of protobuf varint.');
      }
      final byte = bytes[offset++];
      result |= (byte & 0x7f) << shift;
      if ((byte & 0x80) == 0) {
        if (result > _maxSafeInteger) {
          throw const FormatException('Protobuf integer exceeds safe range.');
        }
        return result;
      }
      shift += 7;
    }
    throw const FormatException('Protobuf varint is too long.');
  }

  Uint8List lengthDelimited() {
    final length = varint();
    if (length > bytes.length - offset) {
      throw const FormatException('Protobuf field length exceeds message.');
    }
    final value = Uint8List.fromList(bytes.sublist(offset, offset + length));
    offset += length;
    return value;
  }

  void skip(int count) {
    if (count > bytes.length - offset) {
      throw const FormatException('Unexpected end of protobuf field.');
    }
    offset += count;
  }
}

int _singleUint(
  List<_ProtoField> fields,
  int number, {
  bool required = false,
}) {
  final match = fields.where((field) => field.number == number).toList();
  if (match.isEmpty) {
    if (required) throw FormatException('Missing protobuf field $number.');
    return 0;
  }
  if (match.last.wireType != 0) {
    throw FormatException('Field $number must be a varint.');
  }
  return match.last.integer!;
}

int _singleSint(List<_ProtoField> fields, int number) {
  final value = _singleUint(fields, number);
  return (value >> 1) ^ -(value & 1);
}

Uint8List? _singleBytes(
  List<_ProtoField> fields,
  int number, {
  bool required = false,
}) {
  final match = fields.where((field) => field.number == number).toList();
  if (match.isEmpty) {
    if (required) throw FormatException('Missing protobuf field $number.');
    return null;
  }
  if (match.last.wireType != 2) {
    throw FormatException('Field $number must be length-delimited.');
  }
  return match.last.data;
}

String _singleString(List<_ProtoField> fields, int number) {
  final value = _singleBytes(fields, number);
  if (value == null) return '';
  try {
    return utf8.decode(value);
  } on FormatException {
    throw FormatException('Field $number is not valid UTF-8.');
  }
}

List<Uint8List> _repeatedBytes(List<_ProtoField> fields, int number) =>
    List.unmodifiable(
      fields.where((field) => field.number == number).map((field) {
        if (field.wireType != 2) {
          throw FormatException('Field $number must be length-delimited.');
        }
        return field.data!;
      }),
    );

List<String> _repeatedStrings(List<_ProtoField> fields, int number) =>
    List.unmodifiable(_repeatedBytes(fields, number).map(utf8.decode));

bool _hasField(List<_ProtoField> fields, int number) =>
    fields.any((field) => field.number == number);

void _validateSigned(int value, String name) {
  if (value < -_maxSafeSignedInteger || value > _maxSafeSignedInteger) {
    throw ArgumentError.value(
      value,
      name,
      'Must be within the safe signed integer range.',
    );
  }
}

void _validateCounter(int value, String name) {
  if (value < 0 || value > _maxSafeInteger) {
    throw ArgumentError.value(
      value,
      name,
      'Must be a safe non-negative integer.',
    );
  }
}
