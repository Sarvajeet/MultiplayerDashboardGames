import 'package:test/test.dart';
import 'package:tt_trick_taking/tt_trick_taking.dart';

void main() {
  group('TrickTakingCheckpointCodec', () {
    final seats = ['north', 'east', 'south', 'west'];
    final ace = TrickCard(
      id: 'spades-ace',
      suit: CardSuit.spades,
      rank: CardRank.ace,
    );
    final queen = TrickCard(
      id: 'hearts-queen',
      suit: CardSuit.hearts,
      rank: CardRank.queen,
    );

    test('round-trips all private round state including hands and pass picks',
        () {
      final state = TrickTakingState(
        seats: seats,
        hands: {
          'north': [ace, queen],
          'east': [queen],
          'south': [ace],
          'west': [queen, ace],
        },
        currentTrick: [
          PlayedTrickCard(seat: 'north', card: ace),
        ],
        currentPlayerIndex: 1,
        trickLeaderIndex: 0,
        tricksWon: {for (final seat in seats) seat: 3},
        trumpSuit: CardSuit.spades,
        trickNumber: 4,
        phase: TrickTakingPhase.passing,
        bids: {'north': 2, 'east': 3},
        capturedHearts: {'north': 4, 'south': 1},
        queenOfSpadesCapturedBy: 'west',
        cardsPerPlayer: 13,
        passSelections: {'north': [queen]},
        passDirection: HeartsPassDirection.across,
        heartsBroken: true,
      );

      final restored = TrickTakingCheckpointCodec.decodeState(
        TrickTakingCheckpointCodec.encodeState(state),
      );

      expect(
        TrickTakingCheckpointCodec.encodeState(restored),
        TrickTakingCheckpointCodec.encodeState(state),
      );
      expect(restored.hands['north']!.map((card) => card.id),
          ['spades-ace', 'hearts-queen']);
      expect(restored.passSelections['north']!.single.id, 'hearts-queen');
      expect(restored.currentTrick.single.seat, 'north');
      expect(restored.phase, TrickTakingPhase.passing);
      expect(restored.passDirection, HeartsPassDirection.across);
    });

    test('round-trips cumulative match totals and bag balances', () {
      final match = TrickMatchState(
        seats: seats,
        totals: {'north': 42, 'east': -18, 'south': 10, 'west': 6},
        bags: {'north': 2, 'east': 0, 'south': 9, 'west': 1},
        roundsPlayed: 3,
        isComplete: false,
      );
      final restored = TrickTakingCheckpointCodec.decodeMatchState(
        TrickTakingCheckpointCodec.encodeMatchState(match),
      );

      expect(
        TrickTakingCheckpointCodec.encodeMatchState(restored),
        TrickTakingCheckpointCodec.encodeMatchState(match),
      );
    });

    test('round-trips the last completed round score for idempotent UI restore',
        () {
      final score = TrickScoreResult(
        scores: {'north': 20, 'east': -10, 'south': 2, 'west': 0},
        bagsRemaining: {'north': 2, 'east': 0, 'south': 1, 'west': 0},
        bagPenalties: {'north': 0, 'east': 1, 'south': 0, 'west': 0},
        description: 'Spades contract and bag scoring',
      );
      final restored = TrickTakingCheckpointCodec.decodeScoreResult(
        TrickTakingCheckpointCodec.encodeScoreResult(score),
      );

      expect(restored.scores, score.scores);
      expect(restored.bagsRemaining, score.bagsRemaining);
      expect(restored.bagPenalties, score.bagPenalties);
      expect(restored.description, score.description);
    });

    test('rejects malformed version and unknown card enum values', () {
      expect(
        () => TrickTakingCheckpointCodec.decodeMatchState({
          'schema': TrickTakingCheckpointCodec.schema,
          'version': 99,
        }),
        throwsFormatException,
      );
      expect(
        () => TrickTakingCheckpointCodec.decodeState({
          'schema': TrickTakingCheckpointCodec.schema,
          'version': TrickTakingCheckpointCodec.schemaVersion,
          'seats': seats,
          'hands': {
            for (final seat in seats)
              seat: [
                {'id': 'card', 'suit': 'moon', 'rank': 'ace'},
              ],
          },
          'currentTrick': const [],
          'currentPlayerIndex': 0,
          'trickLeaderIndex': 0,
          'tricksWon': {for (final seat in seats) seat: 0},
          'trumpSuit': null,
          'trickNumber': 0,
          'phase': 'playing',
          'bids': const {},
          'heartsCaptured': const {},
          'queenOfSpadesCapturedBy': null,
          'cardsPerPlayer': 1,
          'passSelections': const {},
          'passDirection': 'hold',
          'heartsBroken': false,
          'winners': const [],
        }),
        throwsFormatException,
      );
    });
  });
}
