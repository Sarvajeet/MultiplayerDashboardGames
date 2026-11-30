import 'package:test/test.dart';
import 'package:tt_trick_taking/tt_trick_taking.dart';

void main() {
  const seats = ['a', 'b', 'c', 'd'];

  group('Reusable trick-taking scoring strategies', () {
    test('contract scoring supports bids met, exceeded and missed', () {
      const scoring = ContractBidScoring(
        pointsPerBid: 10,
        pointsPerOvertrick: 1,
      );
      final result = scoring.score(TrickRoundResult(
        seats: seats,
        bids: const {'a': 3, 'b': 4, 'c': 1, 'd': 2},
        tricksWon: const {'a': 3, 'b': 6, 'c': 0, 'd': 1},
      ));

      expect(result.scores, {'a': 30, 'b': 42, 'c': -10, 'd': -20});
    });

    test('contract scoring requires a bid for every player', () {
      const scoring = ContractBidScoring();
      expect(
        () => scoring.score(TrickRoundResult(
          seats: seats,
          bids: const {'a': 1},
          tricksWon: const {'a': 1, 'b': 1, 'c': 1, 'd': 1},
        )),
        throwsArgumentError,
      );
    });

    test('Spades scoring carries bags and applies a threshold penalty', () {
      const scoring = SpadesBidScoring(
        pointsPerBid: 10,
        pointsPerBag: 1,
        bagLimit: 10,
        bagPenalty: 100,
      );
      final result = scoring.score(TrickRoundResult(
        seats: const ['a', 'b'],
        bids: const {'a': 3, 'b': 4},
        tricksWon: const {'a': 5, 'b': 3},
        existingBags: const {'a': 8, 'b': 2},
      ));

      expect(result.scores, {'a': -68, 'b': -40});
      expect(result.bagsRemaining, {'a': 0, 'b': 2});
      expect(result.bagPenalties, {'a': 1, 'b': 0});
    });

    test('Hearts scores each heart and the Queen of Spades', () {
      const scoring = HeartsPenaltyScoring();
      final result = scoring.score(TrickRoundResult(
        seats: const ['a', 'b', 'c'],
        tricksWon: const {'a': 4, 'b': 3, 'c': 6},
        heartsCaptured: const {'a': 3, 'b': 1, 'c': 9},
        queenOfSpadesCapturedBy: 'b',
      ));

      expect(result.scores, {'a': -3, 'b': -14, 'c': -9});
    });

    test('shooting the moon transfers the configured penalty to opponents', () {
      const scoring = HeartsPenaltyScoring(moonPenalty: 26);
      final result = scoring.score(TrickRoundResult(
        seats: const ['a', 'b', 'c', 'd'],
        tricksWon: const {'a': 1, 'b': 2, 'c': 3, 'd': 7},
        heartsCaptured: const {'a': 0, 'b': 0, 'c': 0, 'd': 13},
        queenOfSpadesCapturedBy: 'd',
      ));

      expect(result.scores, {'a': -26, 'b': -26, 'c': -26, 'd': 0});
      expect(result.description, 'Shoot the moon');
    });

    test('round results reject invalid seats and negative counts', () {
      expect(
        () => TrickRoundResult(
          seats: const ['a', 'b'],
          tricksWon: const {'a': 0, 'b': -1},
        ),
        throwsArgumentError,
      );
      expect(
        () => TrickRoundResult(
          seats: const ['a', 'b'],
          tricksWon: const {'a': 0, 'b': 0, 'outsider': 1},
        ),
        throwsArgumentError,
      );
    });
  });
}
