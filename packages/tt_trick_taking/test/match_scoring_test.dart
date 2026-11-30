import 'package:test/test.dart';
import 'package:tt_engine/tt_engine.dart';
import 'package:tt_trick_taking/tt_trick_taking.dart';

void main() {
  const a = SeatId('a');
  const b = SeatId('b');
  const c = SeatId('c');
  const d = SeatId('d');

  group('TrickMatch', () {
    test('accumulates Call Break-style scores and ends at round limit', () {
      final match = TrickMatch(
        seats: [a, b, c, d],
        scoring: const ContractBidScoring(pointsPerBid: 1, pointsPerOvertrick: 0.1),
        maximumRounds: 2,
      );
      var state = match.initialState;
      state = match.recordRound(state, TrickRoundResult(
        seats: [a, b, c, d],
        tricksWon: {a: 4, b: 2, c: 3, d: 1},
        bids: {a: 3, b: 2, c: 2, d: 2},
      ));
      expect(state.roundsPlayed, 1);
      expect(state.isComplete, isFalse);
      expect(state.totals[a], 3.1);

      state = match.recordRound(state, TrickRoundResult(
        seats: [a, b, c, d],
        tricksWon: {a: 1, b: 3, c: 2, d: 3},
        bids: {a: 2, b: 2, c: 3, d: 2},
      ));
      expect(state.isComplete, isTrue);
      expect(state.winners, [b]);
      expect(() => match.recordRound(state, TrickRoundResult(
        seats: [a, b, c, d],
        tricksWon: {a: 1, b: 1, c: 1, d: 1},
      )), throwsStateError);
    });

    test('carries Spades bags forward and applies threshold penalty', () {
      final match = TrickMatch(
        seats: [a, b, c, d],
        scoring: const SpadesBidScoring(bagLimit: 3, bagPenalty: 10),
        maximumRounds: 2,
      );
      var state = match.recordRound(match.initialState, TrickRoundResult(
        seats: [a, b, c, d],
        tricksWon: {a: 4, b: 2, c: 2, d: 2},
        bids: {a: 2, b: 2, c: 2, d: 2},
      ));
      expect(state.bags[a], 2);

      state = match.recordRound(state, TrickRoundResult(
        seats: [a, b, c, d],
        tricksWon: {a: 3, b: 2, c: 2, d: 2},
        bids: {a: 2, b: 2, c: 2, d: 2},
      ));
      expect(state.bags[a], 0);
      expect(state.totals[a], 33);
    });

    test('supports lowest-score wins for Hearts-style penalties', () {
      final match = TrickMatch(
        seats: [a, b, c, d],
        scoring: const HeartsPenaltyScoring(),
        maximumRounds: 1,
        highestScoreWins: false,
      );
      final state = match.recordRound(match.initialState, TrickRoundResult(
        seats: [a, b, c, d],
        tricksWon: {a: 3, b: 3, c: 3, d: 4},
        heartsCaptured: {a: 1, b: 4, c: 0, d: 8},
        queenOfSpadesCapturedBy: d,
      ));
      expect(state.winners, [d]);
      expect(state.totals[d], -21);
    });
  });
}
