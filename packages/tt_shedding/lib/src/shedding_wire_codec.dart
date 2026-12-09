import 'dart:convert';
import 'dart:typed_data';

import 'package:tt_engine/tt_engine.dart';

import 'shedding_game.dart';

/// Stable JSON wire format for shedding-family snapshots and commands.
///
/// The public and private projections are encoded separately so a caller can
/// safely place [encodePublicView] in a shared-board snapshot and only send
/// [encodePrivateView] to the authenticated seat.
abstract final class SheddingWireCodec {
  static const schema = 'tabletop.shedding';
  static const schemaVersion = 1;

  static Uint8List encodePublicView(SheddingPublicView view) =>
      _encode({
        'schema': schema,
        'version': schemaVersion,
        'kind': 'public',
        'seats': view.seats,
        'handCounts': view.handCounts,
        'topCard': _card(view.topCard),
        'activeColor': view.activeColor.name,
        'currentSeat': view.currentSeat,
        'pendingDraw': view.pendingDraw,
        'direction': view.direction,
        'winner': view.winner,
      });

  static Uint8List encodePrivateView(SheddingPrivateView view) =>
      _encode({
        'schema': schema,
        'version': schemaVersion,
        'kind': 'private',
        'seat': view.seat,
        'hand': view.hand.map(_card).toList(growable: false),
        'hasDrawnThisTurn': view.hasDrawnThisTurn,
      });

  static Uint8List encodeStage(Stage stage) {
    if (stage is SequentialStage) {
      return _encode({
        'schema': schema,
        'version': schemaVersion,
        'kind': 'stage',
        'type': 'sequential',
        'seat': stage.seat,
        if (stage.deadlineEpochMs != null)
          'deadlineEpochMs': stage.deadlineEpochMs,
      });
    }
    if (stage is SimultaneousStage) {
      return _encode({
        'schema': schema,
        'version': schemaVersion,
        'kind': 'stage',
        'type': 'simultaneous',
        'seats': stage.seats.toList()..sort(),
        if (stage.deadlineEpochMs != null)
          'deadlineEpochMs': stage.deadlineEpochMs,
      });
    }
    if (stage is ReactionWindowStage) {
      return _encode({
        'schema': schema,
        'version': schemaVersion,
        'kind': 'stage',
        'type': 'reactionWindow',
        'eligibleSeats': stage.eligibleSeats.toList()..sort(),
        'opensAtEpochMs': stage.opensAtEpochMs,
        'closesAtEpochMs': stage.closesAtEpochMs,
      });
    }
    throw ArgumentError('Unsupported stage: ${stage.runtimeType}');
  }

  static Uint8List encodeEvent(GameEvent<Object?> event) => _encode({
        'schema': schema,
        'version': schemaVersion,
        'kind': 'event',
        'type': event.type,
        'payload': _jsonSafe(event.payload),
      });

  static Uint8List encodeAction(SheddingAction action) {
    if (action is PlaySheddingCard) {
      return _encode({
        'schema': schema,
        'version': schemaVersion,
        'kind': 'action',
        'action': 'play',
        'cardId': action.cardId,
        if (action.chosenColor != null)
          'chosenColor': action.chosenColor!.name,
      });
    }
    if (action is DrawSheddingCard) {
      return _encode({
        'schema': schema,
        'version': schemaVersion,
        'kind': 'action',
        'action': 'draw',
      });
    }
    if (action is PassSheddingTurn) {
      return _encode({
        'schema': schema,
        'version': schemaVersion,
        'kind': 'action',
        'action': 'pass',
      });
    }
    throw ArgumentError('Unsupported shedding action: ${action.runtimeType}');
  }

  /// Decodes a command received from an untrusted controller connection.
  /// The game engine must still validate it against the current legal actions.
  static SheddingAction decodeAction(List<int> bytes) {
    final data = _decode(bytes, expectedKind: 'action');
    switch (_string(data, 'action')) {
      case 'play':
        final cardId = _string(data, 'cardId');
        if (cardId.isEmpty) throw const FormatException('cardId is required.');
        final color = data['chosenColor'];
        return PlaySheddingCard(
          cardId,
          chosenColor: color == null ? null : _enumValue(CardColor.values, color),
        );
      case 'draw':
        return const DrawSheddingCard();
      case 'pass':
        return const PassSheddingTurn();
      default:
        throw const FormatException('Unknown shedding action.');
    }
  }

  /// Encodes one legal action for display by a controller.
  static Uint8List encodeLegalAction(SheddingAction action) =>
      encodeAction(action);

  static Uint8List _encode(Map<String, Object?> value) =>
      Uint8List.fromList(utf8.encode(jsonEncode(value)));

  static Map<String, dynamic> _decode(
    List<int> bytes, {
    required String expectedKind,
  }) {
    final decoded = jsonDecode(utf8.decode(bytes));
    if (decoded is! Map<String, dynamic>) {
      throw const FormatException('Shedding payload must be a JSON object.');
    }
    if (decoded['schema'] != schema ||
        decoded['version'] != schemaVersion ||
        decoded['kind'] != expectedKind) {
      throw const FormatException('Unsupported shedding payload schema.');
    }
    return decoded;
  }

  static Object? _jsonSafe(Object? value) {
    if (value == null || value is String || value is bool || value is num) {
      return value;
    }
    if (value is Map) {
      return {
        for (final entry in value.entries)
          entry.key.toString(): _jsonSafe(entry.value),
      };
    }
    if (value is Iterable) return value.map(_jsonSafe).toList(growable: false);
    return value.toString();
  }

  static Map<String, Object?> _card(SheddingCard card) => {
        'id': card.id,
        'kind': card.kind.name,
        if (card.color != null) 'color': card.color!.name,
        if (card.number != null) 'number': card.number,
      };

  static String _string(Map<String, dynamic> data, String key) {
    final value = data[key];
    if (value is! String) throw FormatException('$key must be a string.');
    return value;
  }

  static T _enumValue<T extends Enum>(List<T> values, Object? value) {
    if (value is! String) throw const FormatException('Invalid enum value.');
    return values.firstWhere(
      (candidate) => candidate.name == value,
      orElse: () => throw FormatException('Unknown enum value: $value'),
    );
  }
}
