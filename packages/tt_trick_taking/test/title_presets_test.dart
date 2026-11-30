import 'package:test/test.dart';
import 'package:tt_engine/tt_engine.dart';
import 'package:tt_trick_taking/tt_trick_taking.dart';

void main() {
  group('Trick-taking title presets', () {
    test('Call Break is a four-seat shared-engine preset with fractional overtricks', () {
      final preset = TrickTakingTitlePreset.callBreak();
      expect(preset.info.id, 'call-break');
      expect(preset.game.info, preset.info);
      expect(preset.game.rules.trumpSuit, CardSuit.spades);
      expect(preset.game.rules.requireBids, isTrue);
      expect(preset.game.rules.revealBids, isFalse);

      final state = TrickTakingState(
        seats: const ['a', 'b', 'c', 'd'],
        hands: const {'a': [], 'b': [], 'c': [], 'd': []},
        currentTrick: const [],
        currentPlayerIndex: 0,
        trickLeaderIndex: 0,
        tricksWon: const {'a': 4, 'b': 0, 'c': 4, 'd': 1},
        bids: const {'a': 3, 'b': 2, 'c': 4, 'd': 1},
        trumpSuit: CardSuit.spades,
        trickNumber: 13,
        phase: TrickTakingPhase.finished,
        winners: const ['a', 'c'],
      );
      final score = preset.scoreCompletedRound(state);
      expect(score.scores, {'a': 3.1, 'b': -2, 'c': 4, 'd': 1});
    });

    test('Spades preset carries bag totals into scoring', () {
      final preset = TrickTakingTitlePreset.spades();
      final state = TrickTakingState(
        seats: const ['a', 'b', 'c', 'd'],
        hands: const {'a': [], 'b': [], 'c': [], 'd': []},
        currentTrick: const [],
        currentPlayerIndex: 0,
        trickLeaderIndex: 0,
        tricksWon: const {'a': 5, 'b': 3, 'c': 4, 'd': 1},
        bids: const {'a': 3, 'b': 4, 'c': 4, 'd': 2},
        trumpSuit: CardSuit.spades,
        trickNumber: 13,
        phase: TrickTakingPhase.finished,
        winners: const ['a'],
      );
      final score = preset.scoreCompletedRound(
        state,
        existingBags: const {'a': 8, 'b': 0, 'c': 0, 'd': 0},
      );
      expect(score.scores['a'], -68);
      expect(score.bagsRemaining['a'], 0);
    });

    test('Hearts preset scores captured hearts and Queen of Spades from play state', () {
      final preset = TrickTakingTitlePreset.hearts();
      final state = TrickTakingState(
        seats: const ['a', 'b', 'c', 'd'],
        hands: {
          'a': const [
            TrickCard(id: 'ha', suit: CardSuit.hearts, rank: CardRank.ace),
          ],
          'b': const [],
          'c': const [],
          'd': const [],
        },
        currentTrick: const [
          PlayedTrickCard(
            seat: 'b',
            card: TrickCard(id: 'sq', suit: CardSuit.spades, rank: CardRank.queen),
          ),
          PlayedTrickCard(
            seat: 'c',
            card: TrickCard(id: 'h2', suit: CardSuit.hearts, rank: CardRank.two),
          ),
          PlayedTrickCard(
            seat: 'd',
            card: TrickCard(id: 'h3', suit: CardSuit.hearts, rank: CardRank.three),
          ),
        ],
        currentPlayerIndex: 0,
        trickLeaderIndex: 1,
        tricksWon: const {'a': 0, 'b': 0, 'c': 0, 'd': 0},
        trumpSuit: null,
        trickNumber: 12,
      );

      final applied = preset.game.apply(
        state,
        'a',
        const PlayTrickCard('ha'),
        SeededRng(1),
      ) as Applied<TrickTakingState>;

      expect(applied.next.phase, TrickTakingPhase.finished);
      expect(applied.next.queenOfSpadesCapturedBy, 'b');
      expect(applied.next.heartsCaptured, {'a': 0, 'b': 3, 'c': 0, 'd': 0});
      final score = preset.scoreCompletedRound(applied.next);
      expect(score.scores, {'a': 0, 'b': -16, 'c': 0, 'd': 0});
    });

    test('a title preset refuses to score an unfinished round', () {
      final preset = TrickTakingTitlePreset.callBreak();
      final state = preset.game.setup(
        GameConfig(),
        const ['a', 'b', 'c', 'd'],
        SeededRng(10),
      );
      expect(() => preset.scoreCompletedRound(state), throwsStateError);
    });
  });
}
