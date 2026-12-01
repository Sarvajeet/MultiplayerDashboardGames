import 'package:test/test.dart';
import 'package:tt_trick_taking/tt_trick_taking.dart';

void main() {
  const a = 'a';
  const b = 'b';
  const c = 'c';
  const d = 'd';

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


    test('carries partnership Spades team bags across rounds', () {
      final match = TrickMatch(
        seats: [a, b, c, d],
        scoring: SpadesPartnershipScoring(
          teams: const {a: 'north-south', c: 'north-south', b: 'east-west', d: 'east-west'},
          bagLimit: 3,
          bagPenalty: 100,
        ),
        maximumRounds: 2,
      );

      var state = match.recordRound(match.initialState, TrickRoundResult(
        seats: [a, b, c, d],
        tricksWon: {a: 3, b: 2, c: 2, d: 2},
        bids: {a: 2, b: 2, c: 2, d: 2},
      ));
      expect(state.bags[a], 1);
      expect(state.bags[c], 1);
      expect(state.bags[b], 0);
      expect(state.totals[a], 41);
      expect(state.totals[c], 41);

      state = match.recordRound(state, TrickRoundResult(
        seats: [a, b, c, d],
        tricksWon: {a: 3, b: 2, c: 3, d: 2},
        bids: {a: 2, b: 2, c: 2, d: 2},
      ));
      // The partners' three combined overtricks trigger one team bag penalty.
      expect(state.bags[a], 0);
      expect(state.bags[c], 0);
      expect(state.totals[a], -17);
      expect(state.totals[c], -17);
      expect(state.totals[b], 80);
      expect(state.totals[d], 80);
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
