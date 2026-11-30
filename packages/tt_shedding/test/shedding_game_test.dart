import 'package:test/test.dart';
import 'package:tt_engine/tt_engine.dart';
import 'package:tt_shedding/tt_shedding.dart';

void main() {
  const seats = ['a', 'b', 'c'];

  group('SheddingGame family engine', () {
    test('ships named titles as configurations of the same engine', () {
      final colourClash = SheddingGame.colourClash();
      final eightSwitch = SheddingGame.eightSwitch();

      expect(colourClash.runtimeType, eightSwitch.runtimeType);
      expect(colourClash.info.id, 'colour-clash');
      expect(eightSwitch.info.id, 'eight-switch');
      expect(
        eightSwitch.setup(GameConfig(), seats, SeededRng(8))
            .hands['a'],
        hasLength(5),
      );
    });
    test('same seed and config produce identical initial deals', () {
      final game = SheddingGame();
      final a = game.setup(GameConfig(), seats, SeededRng(1234));
      final b = game.setup(GameConfig(), seats, SeededRng(1234));

      for (final seat in seats) {
        expect(
          a.hands[seat]!.map((card) => card.id).toList(),
          b.hands[seat]!.map((card) => card.id).toList(),
        );
      }
      expect(a.topCard.id, b.topCard.id);
    });

    test('same engine supports a classic eights deck recipe', () {
      final game = SheddingGame(
        deck: const ClassicEightsDeck(),
        rules: const SheddingRules(cardsPerPlayer: 5),
      );
      final state = game.setup(GameConfig(), seats, SeededRng(77));

      expect(state.drawPile.length + state.discardPile.length +
          state.hands.values.fold<int>(0, (sum, hand) => sum + hand.length), 52);
      expect(
        ClassicEightsDeck()
            .createDeck()
            .where((card) => card.kind == CardKind.wildNumber),
        hasLength(4),
      );
      expect(state.topCard.kind, CardKind.number);
    });

    test('rejects a deal larger than the selected variant deck', () {
      final game = SheddingGame(deck: const ClassicEightsDeck());
      expect(
        () => game.setup(
          GameConfig(),
          ['a', 'b', 'c', 'd', 'e', 'f', 'g', 'h'],
          SeededRng(2),
        ),
        throwsArgumentError,
      );
    });

    test('starts from a neutral number card so no opening effect is skipped', () {
      final game = SheddingGame();
      final state = game.setup(GameConfig(), seats, SeededRng(123));
      expect(state.topCard.kind, CardKind.number);
    });

    test('supports per-title configuration without a new engine', () {
      final game = SheddingGame();
      final state = game.setup(
        GameConfig({'cardsPerPlayer': 5}),
        seats,
        SeededRng(5),
      );

      for (final seat in seats) {
        expect(state.hands[seat], hasLength(5));
      }
    });

    test('rejects duplicate and out-of-range seats', () {
      final game = SheddingGame();
      expect(
        () => game.setup(GameConfig(), ['a', 'a'], SeededRng(1)),
        throwsArgumentError,
      );
      expect(
        () => game.setup(
          GameConfig(),
          ['a'],
          SeededRng(1),
        ),
        throwsArgumentError,
      );
    });

    test('private view contains only the requesting seat hand', () {
      final game = SheddingGame();
      final state = game.setup(GameConfig(), seats, SeededRng(987));
      final privateA = game.privateView(state, 'a');
      final privateB = game.privateView(state, 'b');

      expect(privateA.hand, state.hands['a']);
      expect(privateB.hand, state.hands['b']);
      expect(
        privateA.hand.map((card) => card.id).toSet().intersection(
              privateB.hand.map((card) => card.id).toSet(),
            ),
        isEmpty,
      );
      expect(game.publicView(state).handCounts['a'], 7);
    });

    test('only the active seat receives legal actions', () {
      final game = SheddingGame();
      final state = game.setup(GameConfig(), seats, SeededRng(9));

      expect(game.legalActions(state, state.currentSeat), isNotEmpty);
      expect(game.legalActions(state, 'b'), isEmpty);
    });

    test('accepted actions produce a new state without mutating the old one',
        () {
      final game = SheddingGame();
      final state = game.setup(GameConfig(), seats, SeededRng(42));
      final seat = state.currentSeat;
      final action = game.legalActions(state, seat).first;
      final transition = game.apply(state, seat, action, SeededRng(7));

      expect(transition, isA<Applied<SheddingState>>());
      final next = (transition as Applied<SheddingState>).next;
      expect(next, isNot(same(state)));
      expect(state.currentPlayerIndex, 0);
    });

    test('rejects actions from the wrong seat', () {
      final game = SheddingGame();
      final state = game.setup(GameConfig(), seats, SeededRng(42));
      final result = game.apply(
        state,
        'not-current-player',
        const DrawSheddingCard(),
        SeededRng(1),
      );

      expect(result, isA<Rejected<SheddingState>>());
      expect(
        (result as Rejected<SheddingState>).reason,
        RejectReason.notYourTurn,
      );
    });
  });
}
