import 'package:test/test.dart';
import 'package:tt_engine/tt_engine.dart';
import 'package:tt_trick_taking/tt_trick_taking.dart';

void main() {
  const seats = ['a', 'b', 'c', 'd'];

  group('TrickTakingTitleMatch', () {
    test('automatically rotates Hearts passing between rounds', () {
      final titleMatch = TrickTakingTitleMatch.hearts(
        seats: seats,
        penaltyLimit: 100,
      );
      var matchState = titleMatch.initialState;

      expect(
        titleMatch.presetForRound(matchState).game.rules.passDirection,
        HeartsPassDirection.left,
      );
      final firstRound = titleMatch.startNextRound(
        matchState,
        GameConfig(),
        SeededRng(41),
      );
      expect(firstRound.phase, TrickTakingPhase.passing);

      final completedRound = TrickTakingState(
        seats: seats,
        hands: {for (final seat in seats) seat: const <TrickCard>[]},
        currentTrick: const [],
        currentPlayerIndex: 0,
        trickLeaderIndex: 0,
        tricksWon: const {'a': 3, 'b': 3, 'c': 3, 'd': 4},
        trumpSuit: null,
        trickNumber: 13,
        phase: TrickTakingPhase.finished,
        capturedHearts: const {'a': 1, 'b': 4, 'c': 0, 'd': 8},
        queenOfSpadesCapturedBy: 'd',
        winners: const ['d'],
      );
      matchState = titleMatch.recordCompletedRound(
        matchState,
        completedRound,
      );

      expect(matchState.roundsPlayed, 1);
      expect(
        titleMatch.presetForRound(matchState).game.rules.passDirection,
        HeartsPassDirection.right,
      );
      expect(
        titleMatch.startNextRound(
          matchState,
          GameConfig(),
          SeededRng(42),
        ).phase,
        TrickTakingPhase.passing,
      );
    });

    test('uses the penalty threshold to complete a Hearts match', () {
      final titleMatch = TrickTakingTitleMatch.hearts(
        seats: seats,
        penaltyLimit: 40,
      );
      var matchState = titleMatch.initialState;
      final completedRound = TrickTakingState(
        seats: seats,
        hands: {for (final seat in seats) seat: const <TrickCard>[]},
        currentTrick: const [],
        currentPlayerIndex: 0,
        trickLeaderIndex: 0,
        tricksWon: const {'a': 3, 'b': 3, 'c': 3, 'd': 4},
        trumpSuit: null,
        trickNumber: 13,
        phase: TrickTakingPhase.finished,
        capturedHearts: const {'a': 12, 'b': 1, 'c': 0, 'd': 0},
        queenOfSpadesCapturedBy: 'a',
        winners: const ['d'],
      );

      matchState = titleMatch.recordCompletedRound(
        matchState,
        completedRound,
      );
      expect(matchState.isComplete, isFalse);

      matchState = titleMatch.recordCompletedRound(
        matchState,
        completedRound,
      );
      expect(matchState.isComplete, isTrue);
      expect(matchState.winners, ['a']);
      expect(
        () => titleMatch.startNextRound(matchState, GameConfig(), SeededRng(1)),
        throwsStateError,
      );
    });


    test('carries Spades bags between rounds and applies the ten-bag penalty', () {
      final titleMatch = TrickTakingTitleMatch.spades(
        seats: seats,
        targetScore: 500,
      );
      var matchState = titleMatch.initialState;

      final firstRound = TrickTakingState(
        seats: seats,
        hands: {for (final seat in seats) seat: const <TrickCard>[]},
        currentTrick: const [],
        currentPlayerIndex: 0,
        trickLeaderIndex: 0,
        tricksWon: const {'a': 4, 'b': 3, 'c': 3, 'd': 3},
        trumpSuit: CardSuit.spades,
        trickNumber: 13,
        phase: TrickTakingPhase.finished,
        bids: const {'a': 2, 'b': 3, 'c': 3, 'd': 3},
        winners: const ['a'],
      );

      matchState = titleMatch.recordCompletedRound(matchState, firstRound);
      expect(matchState.bags['a'], 2);
      expect(matchState.roundsPlayed, 1);

      final secondRound = TrickTakingState(
        seats: seats,
        hands: {for (final seat in seats) seat: const <TrickCard>[]},
        currentTrick: const [],
        currentPlayerIndex: 0,
        trickLeaderIndex: 0,
        tricksWon: const {'a': 12, 'b': 1, 'c': 0, 'd': 0},
        trumpSuit: CardSuit.spades,
        trickNumber: 13,
        phase: TrickTakingPhase.finished,
        bids: const {'a': 2, 'b': 1, 'c': 1, 'd': 1},
        winners: const ['a'],
      );

      matchState = titleMatch.recordCompletedRound(matchState, secondRound);
      expect(matchState.bags['a'], 2);
      expect(matchState.totals['a'], -48);
      expect(matchState.roundsPlayed, 2);
      expect(matchState.isComplete, isFalse);
    });

    test('Call Break uses a fixed five-round match by default', () {
      final titleMatch = TrickTakingTitleMatch.callBreak(seats: seats);
      expect(titleMatch.maximumRounds, 5);
      expect(titleMatch.presetForRound(titleMatch.initialState).info.id, 'call-break');
    });
  });
}
