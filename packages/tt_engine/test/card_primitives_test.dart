import 'package:test/test.dart';
import 'package:tt_engine/tt_engine.dart';

class _Card implements TabletopCard {
  const _Card(this.id);

  @override
  final String id;
}

void main() {
  const cards = [_Card('a'), _Card('b'), _Card('c')];

  group('Reusable card containers', () {
    test('deck draws from the top without mutating the source', () {
      final deck = CardDeck<_Card>(cards);
      final draw = deck.drawTop();

      expect(draw.card.id, 'c');
      expect(draw.remaining.cards.map((card) => card.id), ['a', 'b']);
      expect(deck.cards.map((card) => card.id), ['a', 'b', 'c']);
      expect(() => deck.cards.add(const _Card('d')), throwsUnsupportedError);
    });

    test('deck shuffle is deterministic for the same seed', () {
      final first = CardDeck<_Card>(cards).shuffled(SeededRng(42));
      final second = CardDeck<_Card>(cards).shuffled(SeededRng(42));

      expect(
        first.cards.map((card) => card.id).toList(),
        second.cards.map((card) => card.id).toList(),
      );
    });

    test('hand operations return new immutable hands', () {
      final hand = CardHand<_Card>(cards.take(2));
      final updated = hand.add(const _Card('c')).removeById('a');

      expect(hand.cards.map((card) => card.id), ['a', 'b']);
      expect(updated.cards.map((card) => card.id), ['b', 'c']);
      expect(hand.cardById('b')?.id, 'b');
      expect(() => hand.add(const _Card('a')), throwsArgumentError);
      expect(() => hand.removeById('missing'), throwsStateError);
    });

    test('pile exposes and removes its top while preserving pile type', () {
      final pile = CardPile<_Card>(cards);
      final removed = pile.takeTop();

      expect(pile.top.id, 'c');
      expect(removed.card.id, 'c');
      expect(removed.remaining, isA<CardPile<_Card>>());
      expect(removed.remaining.cards.map((card) => card.id), ['a', 'b']);
      expect(pile.length, 3);
    });

    test('containers reject duplicate or empty card identifiers', () {
      expect(
        () => CardDeck<_Card>([const _Card('x'), const _Card('x')]),
        throwsArgumentError,
      );
      expect(
        () => CardHand<_Card>([const _Card('')]),
        throwsArgumentError,
      );
    });
  });
}
