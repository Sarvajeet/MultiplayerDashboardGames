import 'package:test/test.dart';
import 'package:tt_trick_taking/tt_trick_taking.dart';

void main() {
  const seats = ['north', 'east', 'south', 'west'];
  final scoring = SpadesPartnershipScoring(
    teams: const {
      'north': 'north-south',
      'south': 'north-south',
      'east': 'east-west',
      'west': 'east-west',
    },
    bagLimit: 3,
    bagPenalty: 100,
  );

  group('Spades partnership and nil scoring', () {
    test('shares team contract score and bag balance with partners', () {
      final result = scoring.score(TrickRoundResult(
        seats: seats,
        bids: const {'north': 3, 'south': 2, 'east': 2, 'west': 2},
        tricksWon: const {'north': 4, 'south': 2, 'east': 3, 'west': 4},
        existingBags: const {'north': 2, 'south': 2, 'east': 0, 'west': 0},
      ));

      // North/South make five tricks, take two bags, and cross the bag limit.
      expect(result.scores['north'], -49);
      expect(result.scores['south'], -49);
      expect(result.bagsRemaining['north'], 0);
      expect(result.bagsRemaining['south'], 0);
      // East/West make their four-trick contract, then take a bag penalty.
      expect(result.scores['east'], -57);
      expect(result.scores['west'], -57);
      expect(result.bagsRemaining['east'], 0);
    });

    test('rewards a successful nil and penalizes a failed nil', () {
      final result = scoring.score(TrickRoundResult(
        seats: seats,
        bids: const {'north': 0, 'south': 4, 'east': 0, 'west': 3},
        tricksWon: const {'north': 0, 'south': 5, 'east': 1, 'west': 2},
      ));

      // North/South: 40 contract + 1 overtrick + 100 nil.
      expect(result.scores['north'], 141);
      expect(result.scores['south'], 141);
      // East/West: team contract made (30), with failed nil (-100).
      expect(result.scores['east'], -70);
      expect(result.scores['west'], -70);
    });

    test('rejects inconsistent partner bag balances', () {
      expect(
        () => scoring.score(TrickRoundResult(
          seats: seats,
          bids: const {'north': 1, 'south': 1, 'east': 1, 'west': 1},
          tricksWon: const {'north': 1, 'south': 1, 'east': 1, 'west': 1},
          existingBags: const {'north': 1, 'south': 2},
        )),
        throwsArgumentError,
      );
    });
  });
}
