import 'dart:convert';
import 'dart:typed_data';

import 'package:tt_engine/tt_engine.dart';

import 'trick_taking_game.dart';

/// Stable, versioned wire format for every game using the trick-taking family.
///
/// Public and private views are encoded independently. Public board payloads
/// contain hand counts and played cards only; unplayed hands are sent only to
/// their authenticated seat.
abstract final class TrickTakingWireCodec {
  static const schema = 'tabletop.trick-taking';
  static const schemaVersion = 1;

  static Uint8List encodePublicView(TrickTakingPublicView view) => _encode({
        'schema': schema,
        'version': schemaVersion,
        'kind': 'public',
        'seats': view.seats,
        'handCounts': view.handCounts,
        'currentTrick': view.currentTrick
            .map((play) => {
                  'seat': play.seat,
                  'card': _card(play.card),
                })
            .toList(growable: false),
        'currentSeat': view.currentSeat,
        'trickLeader': view.trickLeader,
        'tricksWon': view.tricksWon,
        'trumpSuit': view.trumpSuit?.name,
        'trickNumber': view.trickNumber,
        'phase': view.phase.name,
        'bids': view.bids,
        'heartsCaptured': view.heartsCaptured,
        'queenOfSpadesCapturedBy': view.queenOfSpadesCapturedBy,
        'winners': view.winners,
      });

  static Uint8List encodePrivateView(TrickTakingPrivateView view) => _encode({
        'schema': schema,
        'version': schemaVersion,
        'kind': 'private',
        'seat': view.seat,
        'hand': view.hand.map(_card).toList(growable: false),
        'bid': view.bid,
        'selectedToPass':
            view.selectedToPass.map(_card).toList(growable: false),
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

  static Uint8List encodeAction(TrickTakingAction action) {
    if (action is PlaceTrickBid) {
      if (action.tricks < 0) {
        throw ArgumentError.value(action.tricks, 'tricks');
      }
      return _encode({
        'schema': schema,
        'version': schemaVersion,
        'kind': 'action',
        'action': 'bid',
        'tricks': action.tricks,
      });
    }
    if (action is SubmitPassCards) {
      if (action.cardIds.toSet().length != action.cardIds.length ||
          action.cardIds.any((id) => id.isEmpty)) {
        throw ArgumentError('Passed card ids must be unique and non-empty.');
      }
      return _encode({
        'schema': schema,
        'version': schemaVersion,
        'kind': 'action',
        'action': 'pass',
        'cardIds': action.cardIds,
      });
    }
    if (action is PlayTrickCard) {
      if (action.cardId.isEmpty) {
        throw ArgumentError('cardId cannot be empty.');
      }
      return _encode({
        'schema': schema,
        'version': schemaVersion,
        'kind': 'action',
        'action': 'play',
        'cardId': action.cardId,
      });
    }
    throw ArgumentError('Unsupported trick-taking action: ${action.runtimeType}');
  }

  /// Decodes a command from an untrusted phone. The engine still validates it
  /// against the authoritative seat, phase, and current legal action set.
  static TrickTakingAction decodeAction(List<int> bytes) {
    final data = _decode(bytes, expectedKind: 'action');
    switch (_string(data, 'action')) {
      case 'bid':
        final tricks = data['tricks'];
        if (tricks is! int || tricks < 0) {
          throw const FormatException('Bid must be a non-negative integer.');
        }
        return PlaceTrickBid(tricks);
      case 'pass':
        final ids = data['cardIds'];
        if (ids is! List ||
            ids.any((id) => id is! String || id.isEmpty) ||
            ids.toSet().length != ids.length) {
          throw const FormatException('cardIds must be unique non-empty strings.');
        }
        return SubmitPassCards(ids.cast<String>());
      case 'play':
        final cardId = _string(data, 'cardId');
        if (cardId.isEmpty) {
          throw const FormatException('cardId is required.');
        }
        return PlayTrickCard(cardId);
      default:
        throw const FormatException('Unknown trick-taking action.');
    }
  }

  /// Encodes a legal action using the same representation used for commands.
  static Uint8List encodeLegalAction(TrickTakingAction action) =>
      encodeAction(action);

  static Uint8List _encode(Map<String, Object?> value) =>
      Uint8List.fromList(utf8.encode(jsonEncode(value)));

  static Map<String, dynamic> _decode(
    List<int> bytes, {
    required String expectedKind,
  }) {
    final decoded = jsonDecode(utf8.decode(bytes));
    if (decoded is! Map<String, dynamic>) {
      throw const FormatException('Trick-taking payload must be a JSON object.');
    }
    if (decoded['schema'] != schema ||
        decoded['version'] != schemaVersion ||
        decoded['kind'] != expectedKind) {
      throw const FormatException('Unsupported trick-taking payload schema.');
    }
    return decoded;
  }

  static Map<String, Object?> _card(TrickCard card) => {
        'id': card.id,
        'suit': card.suit.name,
        'rank': card.rank.name,
        'rankValue': card.rank.value,
      };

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
    if (value is Iterable) {
      return value.map(_jsonSafe).toList(growable: false);
    }
    return value.toString();
  }

  static String _string(Map<String, dynamic> data, String key) {
    final value = data[key];
    if (value is! String) throw FormatException('$key must be a string.');
    return value;
  }
}
