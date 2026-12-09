import 'package:tt_engine/tt_engine.dart';

import 'match_scoring.dart';
import 'scoring.dart';
import 'trick_taking_game.dart';

/// Private, versioned checkpoint codec for the trick-taking family.
///
/// Unlike the public wire codec, a checkpoint contains every hand. It must
/// only be written inside an encrypted host checkpoint.
abstract final class TrickTakingCheckpointCodec {
  static const schema = 'tabletop.trick-taking-checkpoint';
  static const schemaVersion = 1;

  static Map<String, Object?> encodeState(TrickTakingState state) => {
        'schema': schema,
        'version': schemaVersion,
        'seats': state.seats,
        'hands': {
          for (final entry in state.hands.entries)
            entry.key: entry.value.map(_encodeCard).toList(growable: false),
        },
        'currentTrick': state.currentTrick
            .map((play) => {
                  'seat': play.seat,
                  'card': _encodeCard(play.card),
                })
            .toList(growable: false),
        'currentPlayerIndex': state.currentPlayerIndex,
        'trickLeaderIndex': state.trickLeaderIndex,
        'tricksWon': state.tricksWon,
        'trumpSuit': state.trumpSuit?.name,
        'trickNumber': state.trickNumber,
        'phase': state.phase.name,
        'bids': state.bids,
        'heartsCaptured': state.heartsCaptured,
        'queenOfSpadesCapturedBy': state.queenOfSpadesCapturedBy,
        'cardsPerPlayer': state.cardsPerPlayer,
        'passSelections': {
          for (final entry in state.passSelections.entries)
            entry.key: entry.value.map(_encodeCard).toList(growable: false),
        },
        'passDirection': state.passDirection.name,
        'heartsBroken': state.heartsBroken,
        'winners': state.winners,
      };

  static TrickTakingState decodeState(Map<String, Object?> snapshot) {
    _validateHeader(snapshot);
    final seats = _stringList(snapshot['seats'], 'seats');
    final handsData = _objectMap(snapshot['hands'], 'hands');
    final hands = <SeatId, List<TrickCard>>{
      for (final entry in handsData.entries)
        entry.key: _cardList(entry.value, 'hands.${entry.key}'),
    };
    final currentTrick = _objectList(snapshot['currentTrick'], 'currentTrick')
        .map((value) {
      final play = _objectMap(value, 'currentTrick entry');
      return PlayedTrickCard(
        seat: _string(play['seat'], 'currentTrick.seat'),
        card: _decodeCard(play['card']),
      );
    }).toList(growable: false);
    final passData = _objectMap(snapshot['passSelections'], 'passSelections');
    final passSelections = <SeatId, List<TrickCard>>{
      for (final entry in passData.entries)
        entry.key: _cardList(entry.value, 'passSelections.${entry.key}'),
    };
    final trump = snapshot['trumpSuit'];
    return TrickTakingState(
      seats: seats,
      hands: hands,
      currentTrick: currentTrick,
      currentPlayerIndex: _integer(snapshot['currentPlayerIndex'], 'currentPlayerIndex'),
      trickLeaderIndex: _integer(snapshot['trickLeaderIndex'], 'trickLeaderIndex'),
      tricksWon: _intMap(snapshot['tricksWon'], 'tricksWon'),
      trumpSuit: trump == null ? null : _enum<CardSuit>(trump, CardSuit.values, 'trumpSuit'),
      trickNumber: _integer(snapshot['trickNumber'], 'trickNumber'),
      phase: _enum<TrickTakingPhase>(snapshot['phase'], TrickTakingPhase.values, 'phase'),
      bids: _intMap(snapshot['bids'], 'bids'),
      capturedHearts: _intMap(snapshot['heartsCaptured'], 'heartsCaptured'),
      queenOfSpadesCapturedBy: snapshot['queenOfSpadesCapturedBy'] == null
          ? null
          : _string(snapshot['queenOfSpadesCapturedBy'], 'queenOfSpadesCapturedBy'),
      cardsPerPlayer: _integer(snapshot['cardsPerPlayer'], 'cardsPerPlayer'),
      passSelections: passSelections,
      passDirection: _enum<HeartsPassDirection>(
        snapshot['passDirection'],
        HeartsPassDirection.values,
        'passDirection',
      ),
      heartsBroken: _boolean(snapshot['heartsBroken'], 'heartsBroken'),
      winners: _stringList(snapshot['winners'], 'winners'),
    );
  }

  static Map<String, Object?> encodeMatchState(TrickMatchState state) => {
        'schema': schema,
        'version': schemaVersion,
        'seats': state.seats,
        'totals': state.totals,
        'bags': state.bags,
        'roundsPlayed': state.roundsPlayed,
        'isComplete': state.isComplete,
        'winners': state.winners,
      };

  static TrickMatchState decodeMatchState(Map<String, Object?> snapshot) {
    _validateHeader(snapshot);
    return TrickMatchState(
      seats: _stringList(snapshot['seats'], 'match.seats'),
      totals: _numMap(snapshot['totals'], 'match.totals'),
      bags: _intMap(snapshot['bags'], 'match.bags'),
      roundsPlayed: _integer(snapshot['roundsPlayed'], 'match.roundsPlayed'),
      isComplete: _boolean(snapshot['isComplete'], 'match.isComplete'),
      winners: _stringList(snapshot['winners'], 'match.winners'),
    );
  }

  static Map<String, Object?> encodeScoreResult(TrickScoreResult score) => {
        'schema': schema,
        'version': schemaVersion,
        'scores': score.scores,
        'bagsRemaining': score.bagsRemaining,
        'bagPenalties': score.bagPenalties,
        'description': score.description,
      };

  static TrickScoreResult decodeScoreResult(Map<String, Object?> snapshot) {
    _validateHeader(snapshot);
    return TrickScoreResult(
      scores: _numMap(snapshot['scores'], 'score.scores'),
      bagsRemaining: _intMap(snapshot['bagsRemaining'], 'score.bagsRemaining'),
      bagPenalties: _intMap(snapshot['bagPenalties'], 'score.bagPenalties'),
      description: _string(snapshot['description'], 'score.description'),
    );
  }

  static Map<String, Object?> _encodeCard(TrickCard card) => {
        'id': card.id,
        'suit': card.suit.name,
        'rank': card.rank.name,
      };

  static TrickCard _decodeCard(Object? value) {
    final card = _objectMap(value, 'card');
    return TrickCard(
      id: _string(card['id'], 'card.id'),
      suit: _enum<CardSuit>(card['suit'], CardSuit.values, 'card.suit'),
      rank: _enum<CardRank>(card['rank'], CardRank.values, 'card.rank'),
    );
  }

  static List<TrickCard> _cardList(Object? value, String field) =>
      _objectList(value, field).map(_decodeCard).toList(growable: false);

  static void _validateHeader(Map<String, Object?> snapshot) {
    if (snapshot['schema'] != schema ||
        snapshot['version'] != schemaVersion) {
      throw const FormatException('Unsupported trick-taking checkpoint schema.');
    }
  }

  static Map<String, Object?> _objectMap(Object? value, String field) {
    if (value is! Map) throw FormatException('$field must be an object.');
    final result = <String, Object?>{};
    for (final entry in value.entries) {
      if (entry.key is! String) {
        throw FormatException('$field keys must be strings.');
      }
      result[entry.key as String] = entry.value;
    }
    return result;
  }

  static List<Object?> _objectList(Object? value, String field) {
    if (value is! List) throw FormatException('$field must be a list.');
    return value.cast<Object?>();
  }

  static String _string(Object? value, String field) {
    if (value is! String || value.isEmpty) {
      throw FormatException('$field must be a non-empty string.');
    }
    return value;
  }

  static int _integer(Object? value, String field) {
    if (value is! int || value < 0) {
      throw FormatException('$field must be a non-negative integer.');
    }
    return value;
  }

  static bool _boolean(Object? value, String field) {
    if (value is! bool) throw FormatException('$field must be a boolean.');
    return value;
  }

  static List<String> _stringList(Object? value, String field) {
    final result = _objectList(value, field);
    if (result.any((item) => item is! String || item.isEmpty)) {
      throw FormatException('$field must contain non-empty strings.');
    }
    return result.cast<String>();
  }

  static Map<String, int> _intMap(Object? value, String field) {
    final data = _objectMap(value, field);
    return {
      for (final entry in data.entries)
        entry.key: _integer(entry.value, '$field.${entry.key}'),
    };
  }

  static Map<String, num> _numMap(Object? value, String field) {
    final data = _objectMap(value, field);
    return {
      for (final entry in data.entries)
        entry.key: _number(entry.value, '$field.${entry.key}'),
    };
  }

  static num _number(Object? value, String field) {
    if (value is! num || !value.isFinite) {
      throw FormatException('$field must be a finite number.');
    }
    return value;
  }

  static T _enum<T extends Enum>(
    Object? value,
    Iterable<T> values,
    String field,
  ) {
    if (value is! String) throw FormatException('$field must be a string.');
    for (final candidate in values) {
      if (candidate.name == value) return candidate;
    }
    throw FormatException('Unknown $field value: $value.');
  }
}
