import 'package:test/test.dart';
import 'package:tt_engine/tt_engine.dart';
import 'package:tt_trick_taking/tt_trick_taking.dart';

void main() {
  group('Trick-taking family engine', () {
    test('standard deck has 52 unique cards', () {
      final cards = const Standard52CardDeck().createDeck();
      expect(cards, hasLength(52));
      expect(cards.map((card) => card.id).toSet(), hasLength(52));
    });

    test('same seed produces the same four-player deal', () {
      final game = TrickTakingGame();
      const seats = ['a', 'b', 'c', 'd'];
      final first = game.setup(GameConfig(), seats, SeededRng(12));
      final second = game.setup(GameConfig(), seats, SeededRng(12));
      for (final seat in seats) {
        expect(first.hands[seat]!.map((card) => card.id).toList(),
            second.hands[seat]!.map((card) => card.id).toList());
        expect(first.hands[seat], hasLength(13));
      }
      expect(first.hands.values.expand((hand) => hand).map((card) => card.id).toSet(),
          hasLength(52));
    });


    test('supports odd player counts by leaving remainder cards undealt', () {
      final game = TrickTakingGame();
      final state = game.setup(
        GameConfig(),
        const ['a', 'b', 'c'],
        SeededRng(17),
      );
      expect(state.hands.values.map((hand) => hand.length), [17, 17, 17]);
      expect(
        state.hands.values.expand((hand) => hand).map((card) => card.id).toSet(),
        hasLength(51),
      );
    });

    test('requires follow suit when possible', () {
      final game = TrickTakingGame();
      final state = TrickTakingState(
        seats: const ['a', 'b'],
        hands: {
          'a': const [TrickCard(id: 'sa', suit: CardSuit.spades, rank: CardRank.ace)],
          'b': const [
            TrickCard(id: 'h2', suit: CardSuit.hearts, rank: CardRank.two),
            TrickCard(id: 'h3', suit: CardSuit.hearts, rank: CardRank.three),
          ],
        },
        currentTrick: const [
          PlayedTrickCard(
            seat: 'a',
            card: TrickCard(id: 'h10', suit: CardSuit.hearts, rank: CardRank.ten),
          ),
        ],
        currentPlayerIndex: 1,
        trickLeaderIndex: 0,
        tricksWon: const {'a': 0, 'b': 0},
        trumpSuit: null,
        trickNumber: 0,
      );
      expect(
        game.legalActions(state, 'b').whereType<PlayTrickCard>().map((a) => a.cardId),
        ['h2', 'h3'],
      );
    });

    test('trump beats lead suit when a player is void in that suit', () {
      final game = TrickTakingGame();
      final state = TrickTakingState(
        seats: const ['a', 'b'],
        hands: {
          'a': const [TrickCard(id: 'h2', suit: CardSuit.hearts, rank: CardRank.two)],
          'b': const [TrickCard(id: 'sa', suit: CardSuit.spades, rank: CardRank.ace)],
        },
        currentTrick: const [
          PlayedTrickCard(
            seat: 'a',
            card: TrickCard(id: 'hk', suit: CardSuit.hearts, rank: CardRank.king),
          ),
        ],
        currentPlayerIndex: 1,
        trickLeaderIndex: 0,
        tricksWon: const {'a': 0, 'b': 0},
        trumpSuit: CardSuit.spades,
        trickNumber: 4,
      );
      final result = game.apply(
        state, 'b', const PlayTrickCard('sa'), SeededRng(1),
      ) as Applied<TrickTakingState>;
      expect(result.next.tricksWon['b'], 1);
      expect(result.next.currentTrick, isEmpty);
      expect(result.next.currentSeat, 'b');
      expect(result.next.trickNumber, 5);
    });

    test('highest lead-suit card wins when no trump is played', () {
      final game = TrickTakingGame();
      final state = TrickTakingState(
        seats: const ['a', 'b'],
        hands: {
          'a': const [TrickCard(id: 's2', suit: CardSuit.spades, rank: CardRank.two)],
          'b': const [TrickCard(id: 'h3', suit: CardSuit.hearts, rank: CardRank.three)],
        },
        currentTrick: const [
          PlayedTrickCard(
            seat: 'a',
            card: TrickCard(id: 'h10', suit: CardSuit.hearts, rank: CardRank.ten),
          ),
        ],
        currentPlayerIndex: 1,
        trickLeaderIndex: 0,
        tricksWon: const {'a': 0, 'b': 0},
        trumpSuit: CardSuit.spades,
        trickNumber: 0,
      );
      final result = game.apply(
        state, 'b', const PlayTrickCard('h3'), SeededRng(2),
      ) as Applied<TrickTakingState>;
      expect(result.next.tricksWon['a'], 1);
    });

    test('rejects illegal off-suit play', () {
      final game = TrickTakingGame();
      final state = TrickTakingState(
        seats: const ['a', 'b'],
        hands: {
          'a': const [TrickCard(id: 'h2', suit: CardSuit.hearts, rank: CardRank.two)],
          'b': const [
            TrickCard(id: 'sa', suit: CardSuit.spades, rank: CardRank.ace),
            TrickCard(id: 'h3', suit: CardSuit.hearts, rank: CardRank.three),
          ],
        },
        currentTrick: const [
          PlayedTrickCard(
            seat: 'a',
            card: TrickCard(id: 'h10', suit: CardSuit.hearts, rank: CardRank.ten),
          ),
        ],
        currentPlayerIndex: 1,
        trickLeaderIndex: 0,
        tricksWon: const {'a': 0, 'b': 0},
        trumpSuit: CardSuit.spades,
        trickNumber: 0,
      );
      expect(
        game.apply(state, 'b', const PlayTrickCard('sa'), SeededRng(1)),
        isA<Rejected<TrickTakingState>>(),
      );
    });

    test('optional bids transition to play and remain private until reveal', () {
      final game = TrickTakingGame(
        rules: const TrickTakingRules(
          requireBids: true,
          minimumBid: 1,
          maximumBid: 5,
          revealBids: false,
        ),
      );
      final state = game.setup(GameConfig(), const ['a', 'b'], SeededRng(11));
      expect(state.phase, TrickTakingPhase.bidding);
      expect(
        game.legalActions(state, 'a').whereType<PlaceTrickBid>().map((a) => a.tricks),
        [1, 2, 3, 4, 5],
      );
      final first = game.apply(
        state, 'a', const PlaceTrickBid(3), SeededRng(1),
      ) as Applied<TrickTakingState>;
      expect(first.next.currentSeat, 'b');
      expect(game.publicView(first.next).bids, isEmpty);
      expect(game.privateView(first.next, 'a').bid, 3);
      expect(first.events.single.audience, isA<SeatsAudience>());
      final second = game.apply(
        first.next, 'b', const PlaceTrickBid(2), SeededRng(2),
      ) as Applied<TrickTakingState>;
      expect(second.next.phase, TrickTakingPhase.playing);
      expect(second.next.currentSeat, 'a');
      expect(game.legalActions(second.next, 'a').first, isA<PlayTrickCard>());
    });

    test('public bid mode reveals after every player has bid', () {
      final game = TrickTakingGame(
        rules: const TrickTakingRules(
          requireBids: true, minimumBid: 1, maximumBid: 4, revealBids: true,
        ),
      );
      final state = game.setup(GameConfig(), const ['a', 'b'], SeededRng(22));
      final first = game.apply(
        state, 'a', const PlaceTrickBid(2), SeededRng(1),
      ) as Applied<TrickTakingState>;
      expect(game.publicView(first.next).bids, isEmpty);
      final second = game.apply(
        first.next, 'b', const PlaceTrickBid(3), SeededRng(2),
      ) as Applied<TrickTakingState>;
      expect(game.publicView(second.next).bids, {'a': 2, 'b': 3});
      expect(second.events.last.type, 'trick-bids-revealed');
    });

    test('rejects impossible bid ranges and bids outside the range', () {
      final impossible = TrickTakingGame(
        rules: const TrickTakingRules(requireBids: true, minimumBid: 14),
      );
      expect(
        () => impossible.setup(
          GameConfig(), const ['a', 'b', 'c', 'd'], SeededRng(44),
        ),
        throwsArgumentError,
      );
      final game = TrickTakingGame(
        rules: const TrickTakingRules(
          requireBids: true, minimumBid: 1, maximumBid: 3,
        ),
      );
      final state = game.setup(GameConfig(), const ['a', 'b'], SeededRng(33));
      expect(
        game.apply(state, 'a', const PlaceTrickBid(0), SeededRng(1)),
        isA<Rejected<TrickTakingState>>(),
      );
    });

    test('last trick ends round and allows tied trick totals', () {
      final game = TrickTakingGame();
      final state = TrickTakingState(
        seats: const ['a', 'b'],
        hands: {
          'a': const [TrickCard(id: 'h3', suit: CardSuit.hearts, rank: CardRank.three)],
          'b': const [],
        },
        currentTrick: const [
          PlayedTrickCard(
            seat: 'b',
            card: TrickCard(id: 'h2', suit: CardSuit.hearts, rank: CardRank.two),
          ),
        ],
        currentPlayerIndex: 0,
        trickLeaderIndex: 1,
        tricksWon: const {'a': 4, 'b': 5},
        trumpSuit: null,
        trickNumber: 7,
      );
      final result = game.apply(
        state, 'a', const PlayTrickCard('h3'), SeededRng(3),
      ) as Applied<TrickTakingState>;
      expect(result.next.phase, TrickTakingPhase.finished);
      expect(result.next.winners, ['a', 'b']);
      expect(game.outcome(result.next)?.winners, {'a', 'b'});
    });

    test('public hand counts do not expose another player’s cards', () {
      final game = TrickTakingGame();
      final state = game.setup(
        GameConfig(), const ['a', 'b', 'c', 'd'], SeededRng(88),
      );
      final public = game.publicView(state);
      final privateA = game.privateView(state, 'a');
      final privateB = game.privateView(state, 'b');
      expect(public.handCounts, {'a': 13, 'b': 13, 'c': 13, 'd': 13});
      expect(privateA.hand, state.hands['a']);
      expect(privateB.hand, state.hands['b']);
      expect(
        privateA.hand.map((card) => card.id).toSet().intersection(
          privateB.hand.map((card) => card.id).toSet(),
        ),
        isEmpty,
      );
    });

    test('Hearts passing transfers three selected cards to the left privately', () {
      final game = TrickTakingTitlePreset.hearts().game;
      var state = game.setup(GameConfig(), const ['a', 'b', 'c', 'd'], SeededRng(91));
      expect(state.phase, TrickTakingPhase.passing);
      final originalA = state.hands['a']!.take(3).map((card) => card.id).toList();
      final originalB = state.hands['b']!.map((card) => card.id).toSet();
      for (final seat in const ['a', 'b', 'c', 'd']) {
        final ids = state.hands[seat]!.take(3).map((card) => card.id).toList();
        final result = game.apply(state, seat, SubmitPassCards(ids), SeededRng(1));
        expect(result, isA<Applied<TrickTakingState>>());
        state = (result as Applied<TrickTakingState>).next;
      }
      expect(state.phase, TrickTakingPhase.playing);
      expect(originalA.every((id) => state.hands['b']!.any((card) => card.id == id)), isTrue);
      expect(state.hands['a']!.length, 13);
      expect(state.hands['b']!.length, 13);
      expect(state.hands['b']!.where((card) => originalB.contains(card.id)).length, 10);
      expect(game.privateView(state, 'a').selectedToPass, isEmpty);
    });


    test('Hearts opens with the two of clubs and rotates pass direction', () {
      expect(TrickTakingTitlePreset.heartsPassDirectionForRound(1),
          HeartsPassDirection.left);
      expect(TrickTakingTitlePreset.heartsPassDirectionForRound(2),
          HeartsPassDirection.right);
      expect(TrickTakingTitlePreset.heartsPassDirectionForRound(3),
          HeartsPassDirection.across);
      expect(TrickTakingTitlePreset.heartsPassDirectionForRound(4),
          HeartsPassDirection.hold);
      expect(TrickTakingTitlePreset.heartsPassDirectionForRound(5),
          HeartsPassDirection.left);
      expect(() => TrickTakingTitlePreset.heartsPassDirectionForRound(0),
          throwsArgumentError);

      final game = TrickTakingTitlePreset.hearts(roundNumber: 4).game;
      final state = game.setup(
          GameConfig(), const ['a', 'b', 'c', 'd'], SeededRng(121));
      expect(state.phase, TrickTakingPhase.playing);
      final openingSeat = state.currentSeat;
      final openingCards = state.hands[openingSeat]!.where((card) =>
          card.suit == CardSuit.clubs && card.rank == CardRank.two);
      expect(openingCards, hasLength(1));
      final legal = game.legalActions(state, openingSeat)
          .whereType<PlayTrickCard>().toList();
      expect(legal, hasLength(1));
      expect(legal.single.cardId, openingCards.single.id);
      final rejected = game.apply(
          state, openingSeat,
          PlayTrickCard(state.hands[openingSeat]!.firstWhere(
            (card) => card.id != openingCards.single.id).id),
          SeededRng(1));
      expect(rejected, isA<Rejected<TrickTakingState>>());
    });

    test('Hearts selects the opening leader after the passing exchange', () {
      final game = TrickTakingTitlePreset.hearts(roundNumber: 1).game;
      var state = game.setup(
          GameConfig(), const ['a', 'b', 'c', 'd'], SeededRng(122));
      for (final seat in const ['a', 'b', 'c', 'd']) {
        final ids = state.hands[seat]!.take(3).map((card) => card.id).toList();
        state = (game.apply(state, seat, SubmitPassCards(ids), SeededRng(1))
            as Applied<TrickTakingState>).next;
      }
      expect(state.phase, TrickTakingPhase.playing);
      final openingSeat = state.currentSeat;
      expect(state.hands[openingSeat]!.any((card) =>
          card.suit == CardSuit.clubs && card.rank == CardRank.two), isTrue);
      final legal = game.legalActions(state, openingSeat)
          .whereType<PlayTrickCard>().toList();
      expect(legal, hasLength(1));
      expect(state.hands[openingSeat]!
          .firstWhere((card) => card.id == legal.single.cardId).rank,
          CardRank.two);
    });

    test('Hearts prevents leading hearts until broken and point cards on first trick', () {
      final preset = TrickTakingTitlePreset.hearts();
      final game = TrickTakingGame(
        gameInfo: preset.info,
        rules: const TrickTakingRules(
          mustFollowSuit: true,
          forbidHeartsLeadUntilBroken: true,
          forbidPointCardsOnFirstTrick: true,
        ),
      );
      final state = TrickTakingState(
        seats: const ['a', 'b', 'c', 'd'],
        hands: {
          'a': const [
            TrickCard(id: 'h2', suit: CardSuit.hearts, rank: CardRank.two),
            TrickCard(id: 'c3', suit: CardSuit.clubs, rank: CardRank.three),
            TrickCard(id: 'sq', suit: CardSuit.spades, rank: CardRank.queen),
          ],
          'b': const [], 'c': const [], 'd': const [],
        },
        currentTrick: const [],
        currentPlayerIndex: 0,
        trickLeaderIndex: 0,
        tricksWon: const {'a': 0, 'b': 0, 'c': 0, 'd': 0},
        trumpSuit: null,
        trickNumber: 0,
      );
      expect(
        game.legalActions(state, 'a').whereType<PlayTrickCard>().map((a) => a.cardId),
        ['c3'],
      );
    });
  });
}
