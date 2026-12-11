import 'package:tt_engine/tt_engine.dart';

import 'shedding_game.dart';

/// Private, versioned checkpoint codec for the shedding family.
///
/// A checkpoint contains every player's hand and the remaining draw pile.
/// It must only be stored inside an encrypted host checkpoint.
abstract final class SheddingCheckpointCodec {
  static const schema = 'tabletop.shedding-checkpoint';
  static const schemaVersion = 1;

  static Map<String, Object?> encodeState(SheddingState state) => {
        'schema': schema,
        'version': schemaVersion,
        'seats': state.seats,
        'hands': {
          for (final entry in state.hands.entries)
            entry.key: entry.value.map(_encodeCard).toList(growable: false),
        },
        'drawPile': state.drawPile.map(_encodeCard).toList(growable: false),
        'discardPile':
            state.discardPile.map(_encodeCard).toList(growable: false),
        'currentPlayerIndex': state.currentPlayerIndex,
        'direction': state.direction,
        'activeColor': state.activeColor.name,
        'pendingDraw': state.pendingDraw,
        'hasDrawnThisTurn': state.hasDrawnThisTurn,
        'winner': state.winner,
      };

  static SheddingState decodeState(Map<String, Object?> snapshot) {
    if (snapshot['schema'] != schema ||
        snapshot['version'] != schemaVersion) {
      throw const FormatException('Unsupported shedding checkpoint schema.');
    }
    final seats = _stringList(snapshot['seats'], 'seats');
    final handsData = _objectMap(snapshot['hands'], 'hands');
    final hands = <SeatId, List<SheddingCard>>{
      for (final entry in handsData.entries)
        entry.key: _cardList(entry.value, 'hands.${entry.key}'),
    };
    final winner = snapshot['winner'];
    if (winner != null && (winner is! String || winner.isEmpty)) {
      throw const FormatException('winner must be null or a non-empty seat id.');
    }
    final state = SheddingState(
      seats: seats,
      hands: hands,
      drawPile: _cardList(snapshot['drawPile'], 'drawPile'),
      discardPile: _cardList(snapshot['discardPile'], 'discardPile'),
      currentPlayerIndex:
          _integer(snapshot['currentPlayerIndex'], 'currentPlayerIndex'),
      direction: _direction(snapshot['direction']),
      activeColor: _enum<CardColor>(
        snapshot['activeColor'],
        CardColor.values,
        'activeColor',
      ),
      pendingDraw: _integer(snapshot['pendingDraw'], 'pendingDraw'),
      hasDrawnThisTurn: _boolean(
        snapshot['hasDrawnThisTurn'],
        'hasDrawnThisTurn',
      ),
      winner: winner as String?,
    );
    _validateState(state);
    return state;
  }

  static Map<String, Object?> _encodeCard(SheddingCard card) => {
        'id': card.id,
        'kind': card.kind.name,
        if (card.color != null) 'color': card.color!.name,
        if (card.number != null) 'number': card.number,
      };

  static SheddingCard _decodeCard(Object? value) {
    final card = _objectMap(value, 'card');
    final rawColor = card['color'];
    final rawNumber = card['number'];
    if (rawNumber != null && rawNumber is! int) {
      throw const FormatException('Card number must be an integer.');
    }
    return SheddingCard(
      id: _string(card['id'], 'card.id'),
      kind: _enum<CardKind>(card['kind'], CardKind.values, 'card.kind'),
      color: rawColor == null
          ? null
          : _enum<CardColor>(rawColor, CardColor.values, 'card.color'),
      number: rawNumber as int?,
    );
  }

  static List<SheddingCard> _cardList(Object? value, String field) {
    if (value is! List) throw FormatException('$field must be a list.');
    return value.map(_decodeCard).toList(growable: false);
  }

  static void _validateState(SheddingState state) {
    if (state.seats.isEmpty ||
        state.seats.toSet().length != state.seats.length ||
        state.currentPlayerIndex < 0 ||
        state.currentPlayerIndex >= state.seats.length ||
        state.pendingDraw < 0 ||
        state.discardPile.isEmpty) {
      throw const FormatException('Shedding checkpoint state is inconsistent.');
    }
    if (state.hands.keys.toSet().difference(state.seats.toSet()).isNotEmpty ||
        state.seats.any((seat) => !state.hands.containsKey(seat))) {
      throw const FormatException('Shedding checkpoint hands do not match seats.');
    }
    final cardIds = <String>{};
    final allCards = <SheddingCard>[
      ...state.drawPile,
      ...state.discardPile,
      for (final hand in state.hands.values) ...hand,
    ];
    for (final card in allCards) {
      if (card.id.isEmpty || !cardIds.add(card.id)) {
        throw const FormatException('Shedding checkpoint contains duplicate cards.');
      }
    }
    if (state.winner != null &&
        (!state.seats.contains(state.winner) ||
            state.hands[state.winner]!.isNotEmpty)) {
      throw const FormatException('Shedding checkpoint winner is inconsistent.');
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

  static int _direction(Object? value) {
    if (value != 1 && value != -1) {
      throw const FormatException('direction must be 1 or -1.');
    }
    return value as int;
  }

  static bool _boolean(Object? value, String field) {
    if (value is! bool) throw FormatException('$field must be a boolean.');
    return value;
  }

  static List<String> _stringList(Object? value, String field) {
    if (value is! List ||
        value.any((item) => item is! String || item.isEmpty)) {
      throw FormatException('$field must be a list of non-empty strings.');
    }
    return value.cast<String>();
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
