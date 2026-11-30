import 'rng.dart';

/// Minimal contract for objects that can live in a reusable tabletop
/// container. Game-specific card faces can implement this without importing
/// another game's package.
abstract interface class TabletopCard {
  String get id;
}

/// Immutable deck. The last card is the top and is drawn first.
final class CardDeck<T extends TabletopCard> {
  CardDeck(Iterable<T> cards) : cards = List.unmodifiable(cards) {
    _validateUniqueIds(this.cards, 'deck');
  }

  final List<T> cards;

  int get length => cards.length;
  bool get isEmpty => cards.isEmpty;

  CardDeck<T> shuffled(GameRng rng) {
    final shuffled = List<T>.of(cards);
    for (var i = shuffled.length - 1; i > 0; i--) {
      final j = rng.nextInt(i + 1);
      final current = shuffled[i];
      shuffled[i] = shuffled[j];
      shuffled[j] = current;
    }
    return CardDeck<T>(shuffled);
  }

  CardDraw<T> drawTop() {
    if (isEmpty) throw StateError('Cannot draw from an empty deck.');
    return CardDraw<T>(
      card: cards.last,
      remaining: CardDeck<T>(cards.take(cards.length - 1)),
    );
  }
}

/// The result of drawing one card. The source deck is never mutated.
final class CardDraw<T extends TabletopCard> {
  const CardDraw({required this.card, required this.remaining});

  final T card;
  final CardDeck<T> remaining;
}

/// Immutable ordered cards held by one player.
final class CardHand<T extends TabletopCard> {
  CardHand(Iterable<T> cards) : cards = List.unmodifiable(cards) {
    _validateUniqueIds(this.cards, 'hand');
  }

  final List<T> cards;

  int get length => cards.length;
  bool get isEmpty => cards.isEmpty;

  T? cardById(String id) {
    for (final card in cards) {
      if (card.id == id) return card;
    }
    return null;
  }

  CardHand<T> add(T card) {
    if (cards.any((existing) => existing.id == card.id)) {
      throw ArgumentError.value(card.id, 'card.id', 'Duplicate card id.');
    }
    return CardHand<T>([...cards, card]);
  }

  CardHand<T> removeById(String id) {
    final index = cards.indexWhere((card) => card.id == id);
    if (index < 0) throw StateError('Card not found in hand: $id');
    final next = List<T>.of(cards)..removeAt(index);
    return CardHand<T>(next);
  }
}

/// Immutable discard or play pile. The last card is the visible top card.
final class CardPile<T extends TabletopCard> {
  CardPile(Iterable<T> cards) : cards = List.unmodifiable(cards) {
    _validateUniqueIds(this.cards, 'pile');
  }

  final List<T> cards;

  int get length => cards.length;
  bool get isEmpty => cards.isEmpty;

  T get top {
    if (isEmpty) throw StateError('An empty pile has no top card.');
    return cards.last;
  }

  CardPile<T> push(T card) {
    if (cards.any((existing) => existing.id == card.id)) {
      throw ArgumentError.value(card.id, 'card.id', 'Duplicate card id.');
    }
    return CardPile<T>([...cards, card]);
  }

  PileTake<T> takeTop() {
    if (isEmpty) throw StateError('Cannot take from an empty pile.');
    return PileTake<T>(
      card: cards.last,
      remaining: CardPile<T>(cards.take(cards.length - 1)),
    );
  }
}

/// The result of removing the top card from a pile.
final class PileTake<T extends TabletopCard> {
  const PileTake({required this.card, required this.remaining});

  final T card;
  final CardPile<T> remaining;
}

void _validateUniqueIds<T extends TabletopCard>(
  List<T> cards,
  String containerName,
) {
  final ids = <String>{};
  for (final card in cards) {
    if (card.id.isEmpty) {
      throw ArgumentError('$containerName cannot contain an empty card id.');
    }
    if (!ids.add(card.id)) {
      throw ArgumentError(
        '$containerName cannot contain duplicate card id: ${card.id}',
      );
    }
  }
}
