import 'package:tt_engine/tt_engine.dart';

enum CardSuit { clubs, diamonds, hearts, spades }

enum CardRank {
  two(2), three(3), four(4), five(5), six(6), seven(7), eight(8),
  nine(9), ten(10), jack(11), queen(12), king(13), ace(14);

  const CardRank(this.value);
  final int value;
}

enum TrickTakingPhase { bidding, passing, playing, finished }
enum HeartsPassDirection { left, right, across, hold }

final class TrickCard implements TabletopCard {
  const TrickCard({required this.id, required this.suit, required this.rank});

  @override
  final String id;
  final CardSuit suit;
  final CardRank rank;
}

final class PlayedTrickCard {
  const PlayedTrickCard({required this.seat, required this.card});

  final SeatId seat;
  final TrickCard card;
}

abstract interface class TrickDeckDefinition {
  List<TrickCard> createDeck();
}

final class Standard52CardDeck implements TrickDeckDefinition {
  const Standard52CardDeck();

  @override
  List<TrickCard> createDeck() {
    final cards = <TrickCard>[];
    for (final suit in CardSuit.values) {
      for (final rank in CardRank.values) {
        cards.add(TrickCard(
          id: suit.name + '-' + rank.name,
          suit: suit,
          rank: rank,
        ));
      }
    }
    return List.unmodifiable(cards);
  }
}

/// Shared dealing, bidding and trick-play rules. Title scoring is kept
/// separate as a [TrickScoringStrategy].
class TrickTakingRules {
  const TrickTakingRules({
    this.cardsPerPlayer,
    this.trumpSuit,
    this.mustFollowSuit = true,
    this.requireBids = false,
    this.minimumBid = 1,
    this.maximumBid,
    this.revealBids = false,
    this.passCards = 0,
    this.passDirection = HeartsPassDirection.hold,
    this.forbidHeartsLeadUntilBroken = false,
    this.forbidPointCardsOnFirstTrick = false,
    this.requireTwoOfClubsLead = false,
  })  : assert(cardsPerPlayer == null || cardsPerPlayer > 0),
        assert(minimumBid >= 0),
        assert(maximumBid == null || maximumBid >= minimumBid),
        assert(passCards >= 0);

  final int? cardsPerPlayer;
  final CardSuit? trumpSuit;
  final bool mustFollowSuit;
  final bool requireBids;
  final int minimumBid;
  final int? maximumBid;
  final bool revealBids;
  final int passCards;
  final HeartsPassDirection passDirection;
  final bool forbidHeartsLeadUntilBroken;
  final bool forbidPointCardsOnFirstTrick;
  final bool requireTwoOfClubsLead;
}

sealed class TrickTakingAction {
  const TrickTakingAction();
}

final class PlaceTrickBid extends TrickTakingAction {
  const PlaceTrickBid(this.tricks);
  final int tricks;
}

final class SubmitPassCards extends TrickTakingAction {
  SubmitPassCards(Iterable<String> cardIds) : cardIds = List.unmodifiable(cardIds);
  final List<String> cardIds;
}

final class PlayTrickCard extends TrickTakingAction {
  const PlayTrickCard(this.cardId);
  final String cardId;
}

/// Immutable authoritative state. Hands are exposed only through a
/// seat-specific private view.
final class TrickTakingState {
  TrickTakingState({
    required Iterable<SeatId> seats,
    required Map<SeatId, List<TrickCard>> hands,
    required Iterable<PlayedTrickCard> currentTrick,
    required this.currentPlayerIndex,
    required this.trickLeaderIndex,
    required Map<SeatId, int> tricksWon,
    required this.trumpSuit,
    required this.trickNumber,
    this.phase = TrickTakingPhase.playing,
    Map<SeatId, int> bids = const {},
    Map<SeatId, int> capturedHearts = const {},
    this.queenOfSpadesCapturedBy,
    this.cardsPerPlayer = 0,
    Map<SeatId, List<TrickCard>> passSelections = const {},
    this.passDirection = HeartsPassDirection.hold,
    this.heartsBroken = false,
    Iterable<SeatId> winners = const [],
  })  : seats = List.unmodifiable(seats),
        hands = Map.unmodifiable({
          for (final entry in hands.entries)
            entry.key: List<TrickCard>.unmodifiable(entry.value),
        }),
        currentTrick = List.unmodifiable(currentTrick),
        tricksWon = Map.unmodifiable(tricksWon),
        bids = Map.unmodifiable(bids),
        heartsCaptured = _completeNonNegativeCounts(seats, capturedHearts),
        passSelections = Map.unmodifiable({
          for (final entry in passSelections.entries)
            entry.key: List<TrickCard>.unmodifiable(entry.value),
        }),
        winners = List.unmodifiable(winners) {
    if (this.seats.length < 2 ||
        this.seats.toSet().length != this.seats.length) {
      throw ArgumentError('A trick-taking state needs unique seats.');
    }
    if (currentPlayerIndex < 0 ||
        currentPlayerIndex >= this.seats.length ||
        trickLeaderIndex < 0 ||
        trickLeaderIndex >= this.seats.length ||
        trickNumber < 0 ||
        cardsPerPlayer < 0) {
      throw ArgumentError('Invalid trick-taking state indexes or counters.');
    }
    if (this.hands.length != this.seats.length ||
        this.seats.any((seat) => !this.hands.containsKey(seat))) {
      throw ArgumentError('Every seat must have exactly one hand.');
    }
    if (this.tricksWon.length != this.seats.length ||
        this.seats.any((seat) => !this.tricksWon.containsKey(seat)) ||
        this.tricksWon.values.any((count) => count < 0)) {
      throw ArgumentError('Every seat must have a non-negative trick count.');
    }
    if (this.passSelections.keys.any((seat) => !this.seats.contains(seat))) {
      throw ArgumentError('Pass selections must belong to seated players.');
    }
    if (this.bids.keys.any((seat) => !this.seats.contains(seat)) ||
        this.bids.values.any((bid) => bid < 0)) {
      throw ArgumentError('Bids must belong to seated players and be non-negative.');
    }
    if (this.currentTrick.length > this.seats.length ||
        this.currentTrick.map((play) => play.seat).toSet().length !=
            this.currentTrick.length ||
        this.currentTrick.any((play) => !this.seats.contains(play.seat))) {
      throw ArgumentError('Current trick contains invalid or duplicate seats.');
    }
    if (this.winners.any((seat) => !this.seats.contains(seat))) {
      throw ArgumentError('Winners must belong to seated players.');
    }
    if (queenOfSpadesCapturedBy != null &&
        !this.seats.contains(queenOfSpadesCapturedBy)) {
      throw ArgumentError('Queen of Spades winner must be a seated player.');
    }
    if (phase == TrickTakingPhase.finished && this.winners.isEmpty) {
      throw ArgumentError('A finished game must have at least one winner.');
    }
  }

  final List<SeatId> seats;
  final Map<SeatId, List<TrickCard>> hands;
  final List<PlayedTrickCard> currentTrick;
  final int currentPlayerIndex;
  final int trickLeaderIndex;
  final Map<SeatId, int> tricksWon;
  final CardSuit? trumpSuit;
  final int trickNumber;
  final TrickTakingPhase phase;
  final Map<SeatId, int> bids;
  final Map<SeatId, int> heartsCaptured;
  final SeatId? queenOfSpadesCapturedBy;
  final int cardsPerPlayer;
  final Map<SeatId, List<TrickCard>> passSelections;
  final HeartsPassDirection passDirection;
  final bool heartsBroken;
  final List<SeatId> winners;

  SeatId get currentSeat => seats[currentPlayerIndex];
  SeatId get trickLeader => seats[trickLeaderIndex];
  bool get isFinished => phase == TrickTakingPhase.finished;
}

final class TrickTakingPublicView {
  TrickTakingPublicView({
    required Iterable<SeatId> seats,
    required Map<SeatId, int> handCounts,
    required Iterable<PlayedTrickCard> currentTrick,
    required this.currentSeat,
    required this.trickLeader,
    required Map<SeatId, int> tricksWon,
    required this.trumpSuit,
    required this.trickNumber,
    required this.phase,
    required Map<SeatId, int> bids,
    required Map<SeatId, int> heartsCaptured,
    required this.queenOfSpadesCapturedBy,
    required Iterable<SeatId> winners,
  })  : seats = List.unmodifiable(seats),
        handCounts = Map.unmodifiable(handCounts),
        currentTrick = List.unmodifiable(currentTrick),
        tricksWon = Map.unmodifiable(tricksWon),
        bids = Map.unmodifiable(bids),
        heartsCaptured = Map.unmodifiable(heartsCaptured),
        winners = List.unmodifiable(winners);

  final List<SeatId> seats;
  final Map<SeatId, int> handCounts;
  final List<PlayedTrickCard> currentTrick;
  final SeatId currentSeat;
  final SeatId trickLeader;
  final Map<SeatId, int> tricksWon;
  final CardSuit? trumpSuit;
  final int trickNumber;
  final TrickTakingPhase phase;
  final Map<SeatId, int> bids;
  final Map<SeatId, int> heartsCaptured;
  final SeatId? queenOfSpadesCapturedBy;
  final List<SeatId> winners;
}

final class TrickTakingPrivateView {
  TrickTakingPrivateView({
    required this.seat,
    required Iterable<TrickCard> hand,
    required this.bid,
    Iterable<TrickCard> selectedToPass = const [],
  }) : hand = List.unmodifiable(hand),
       selectedToPass = List.unmodifiable(selectedToPass);

  final SeatId seat;
  final List<TrickCard> hand;
  final int? bid;
  final List<TrickCard> selectedToPass;
}

/// One engine for titles that play cards into a trick. Deck, trump,
/// follow-suit and optional bidding are configured without forking this class.
final class TrickTakingGame
    implements GameDefinition<TrickTakingState, TrickTakingAction,
        TrickTakingPublicView, TrickTakingPrivateView> {
  TrickTakingGame({
    this.rules = const TrickTakingRules(),
    this.deck = const Standard52CardDeck(),
    GameInfo? gameInfo,
  }) : _gameInfo = gameInfo ??
            const GameInfo(
              id: 'trick-taking.family',
              name: 'Trick-taking Family',
              version: 1,
              minPlayers: 2,
              maxPlayers: 6,
              tags: {'cards', 'trick-taking', 'family-engine'},
            );

  final TrickTakingRules rules;
  final TrickDeckDefinition deck;
  final GameInfo _gameInfo;

  @override
  GameInfo get info => _gameInfo;

  @override
  TrickTakingState setup(GameConfig config, List<SeatId> seats, GameRng rng) {
    if (seats.length < info.minPlayers || seats.length > info.maxPlayers) {
      throw ArgumentError('Player count is outside this game family’s limits.');
    }
    if (seats.toSet().length != seats.length) {
      throw ArgumentError('Seat identifiers must be unique.');
    }

    final cards = CardDeck<TrickCard>(deck.createDeck());
    final count = config.value<int>(
      'cardsPerPlayer',
      fallback: rules.cardsPerPlayer ?? cards.length ~/ seats.length,
    );
    if (count < 1 || count * seats.length > cards.length) {
      throw ArgumentError('The selected deal exceeds the available deck.');
    }

    if (rules.passCards > count) throw ArgumentError('Cannot pass more cards than each player holds.');
    final maximumBid = rules.maximumBid ?? count;
    if (maximumBid > count ||
        (rules.requireBids && rules.minimumBid > maximumBid)) {
      throw ArgumentError('The configured bid range does not fit the dealt hand.');
    }

    final shuffled = cards.shuffled(rng).cards;
    var offset = 0;
    final hands = <SeatId, List<TrickCard>>{};
    for (final seat in seats) {
      hands[seat] = shuffled.skip(offset).take(count).toList(growable: false);
      offset += count;
    }

    final openingLeaderIndex = rules.requireTwoOfClubsLead
        ? seats.indexWhere((seat) => hands[seat]!.any((card) =>
            card.suit == CardSuit.clubs && card.rank == CardRank.two))
        : 0;
    if (openingLeaderIndex < 0) {
      throw StateError('The two of clubs must be dealt to enforce the Hearts opening lead.');
    }
    final startsWithPassing = !rules.requireBids &&
        rules.passCards > 0 &&
        rules.passDirection != HeartsPassDirection.hold;

    return TrickTakingState(
      seats: seats,
      hands: hands,
      currentTrick: const [],
      currentPlayerIndex: startsWithPassing ? 0 : openingLeaderIndex,
      trickLeaderIndex: openingLeaderIndex,
      tricksWon: {for (final seat in seats) seat: 0},
      trumpSuit: rules.trumpSuit,
      trickNumber: 0,
      phase: rules.requireBids
          ? TrickTakingPhase.bidding
          : (rules.passCards > 0 && rules.passDirection != HeartsPassDirection.hold
              ? TrickTakingPhase.passing : TrickTakingPhase.playing),
      cardsPerPlayer: count,
      passDirection: rules.passDirection,
    );
  }

  @override
  Stage stage(TrickTakingState state) => SequentialStage(state.currentSeat);

  @override
  List<TrickTakingAction> legalActions(TrickTakingState state, SeatId seat) {
    if (state.isFinished || seat != state.currentSeat) return const [];

    if (state.phase == TrickTakingPhase.passing) {
      if (state.passSelections.containsKey(seat)) return const [];
      return _cardCombinations(state.hands[seat]!, rules.passCards)
          .map((cards) => SubmitPassCards(cards.map((card) => card.id)))
          .toList(growable: false);
    }

    if (state.phase == TrickTakingPhase.bidding) {
      final maximum = rules.maximumBid ?? state.cardsPerPlayer;
      return List.unmodifiable([
        for (var bid = rules.minimumBid; bid <= maximum; bid++)
          PlaceTrickBid(bid),
      ]);
    }

    final hand = state.hands[seat]!;
    if (rules.requireTwoOfClubsLead &&
        state.trickNumber == 0 &&
        state.currentTrick.isEmpty) {
      final openingCard = hand.where((card) =>
          card.suit == CardSuit.clubs && card.rank == CardRank.two).toList();
      if (openingCard.isNotEmpty) {
        return List.unmodifiable(openingCard.map((card) => PlayTrickCard(card.id)));
      }
    }
    var playable = hand;
    if (rules.mustFollowSuit && state.currentTrick.isNotEmpty) {
      final leadSuit = state.currentTrick.first.card.suit;
      final following = hand.where((card) => card.suit == leadSuit).toList();
      playable = following.isEmpty ? hand : following;
    }
    if (state.currentTrick.isEmpty && rules.forbidHeartsLeadUntilBroken && !state.heartsBroken) {
      final nonHearts = playable.where((card) => card.suit != CardSuit.hearts).toList();
      if (nonHearts.isNotEmpty) playable = nonHearts;
    }
    if (state.trickNumber == 0 && rules.forbidPointCardsOnFirstTrick) {
      final nonPoints = playable.where((card) => card.suit != CardSuit.hearts &&
          !(card.suit == CardSuit.spades && card.rank == CardRank.queen)).toList();
      if (nonPoints.isNotEmpty) playable = nonPoints;
    }
    return List.unmodifiable(playable.map((card) => PlayTrickCard(card.id)));
  }

  @override
  Transition<TrickTakingState> apply(
    TrickTakingState state,
    SeatId seat,
    TrickTakingAction action,
    GameRng _,
  ) {
    if (state.isFinished) return const Rejected(RejectReason.stageClosed);
    if (seat != state.currentSeat) {
      return const Rejected(RejectReason.notYourTurn);
    }

    final legal = legalActions(state, seat);
    if (state.phase == TrickTakingPhase.passing) {
      if (action is! SubmitPassCards || state.passSelections.containsKey(seat) ||
          action.cardIds.toSet().length != rules.passCards ||
          action.cardIds.length != rules.passCards ||
          action.cardIds.any((id) => !state.hands[seat]!.any((card) => card.id == id))) {
        return const Rejected(RejectReason.illegalAction);
      }
      final selections = Map<SeatId, List<TrickCard>>.of(state.passSelections)
        ..[seat] = action.cardIds.map((id) => state.hands[seat]!.firstWhere((c) => c.id == id)).toList();
      if (selections.length != state.seats.length) {
        final next = TrickTakingState(
          seats: state.seats, hands: state.hands, currentTrick: state.currentTrick,
          currentPlayerIndex: (state.currentPlayerIndex + 1) % state.seats.length,
          trickLeaderIndex: state.trickLeaderIndex, tricksWon: state.tricksWon,
          trumpSuit: state.trumpSuit, trickNumber: state.trickNumber,
          phase: TrickTakingPhase.passing, bids: state.bids,
          capturedHearts: state.heartsCaptured,
          queenOfSpadesCapturedBy: state.queenOfSpadesCapturedBy,
          cardsPerPlayer: state.cardsPerPlayer, passSelections: selections,
          passDirection: state.passDirection, heartsBroken: state.heartsBroken,
        );
        return Applied(next, [GameEvent<Object?>(type: 'hearts-pass-submitted',
          payload: {'seat': seat}, audience: SeatsAudience([seat]))]);
      }
      final hands = {for (final entry in state.hands.entries) entry.key: List<TrickCard>.of(entry.value)};
      for (var i = 0; i < state.seats.length; i++) {
        final from = state.seats[i];
        final toIndex = switch (state.passDirection) {
          HeartsPassDirection.left => (i + 1) % state.seats.length,
          HeartsPassDirection.right => (i - 1 + state.seats.length) % state.seats.length,
          HeartsPassDirection.across => (i + state.seats.length ~/ 2) % state.seats.length,
          HeartsPassDirection.hold => i,
        };
        final to = state.seats[toIndex];
        if (to != from) {
          for (final card in selections[from]!) {
            hands[from]!.removeWhere((candidate) => candidate.id == card.id);
            hands[to]!.add(card);
          }
        }
      }
      final openingLeaderIndex = rules.requireTwoOfClubsLead
          ? state.seats.indexWhere((candidate) => hands[candidate]!.any((card) =>
              card.suit == CardSuit.clubs && card.rank == CardRank.two))
          : state.trickLeaderIndex;
      if (openingLeaderIndex < 0) {
        return const Rejected(RejectReason.illegalAction);
      }
      final next = TrickTakingState(
        seats: state.seats, hands: hands, currentTrick: const [],
        currentPlayerIndex: openingLeaderIndex, trickLeaderIndex: openingLeaderIndex,
        tricksWon: state.tricksWon, trumpSuit: state.trumpSuit, trickNumber: 0,
        phase: TrickTakingPhase.playing, bids: state.bids,
        capturedHearts: state.heartsCaptured,
        queenOfSpadesCapturedBy: state.queenOfSpadesCapturedBy,
        cardsPerPlayer: state.cardsPerPlayer, passDirection: state.passDirection,
        heartsBroken: state.heartsBroken,
      );
      return Applied(next, [GameEvent<Object?>(type: 'hearts-passing-completed',
        payload: {'direction': state.passDirection.name}, audience: const PublicAudience())]);
    }
    if (state.phase == TrickTakingPhase.bidding) {
      if (action is! PlaceTrickBid ||
          !legal.any((candidate) =>
              candidate is PlaceTrickBid && candidate.tricks == action.tricks)) {
        return const Rejected(RejectReason.illegalAction);
      }

      final bids = Map<SeatId, int>.of(state.bids)..[seat] = action.tricks;
      final allBidsPlaced = bids.length == state.seats.length;
      final events = <GameEvent<Object?>>[
        GameEvent<Object?>(
          type: 'trick-bid-placed',
          payload: {'seat': seat, 'tricks': action.tricks},
          audience: SeatsAudience([seat]),
        ),
      ];
      if (allBidsPlaced && rules.revealBids) {
        events.add(GameEvent<Object?>(
          type: 'trick-bids-revealed',
          payload: Map<SeatId, int>.unmodifiable(bids),
          audience: const PublicAudience(),
        ));
      }

      final next = TrickTakingState(
        seats: state.seats,
        hands: state.hands,
        currentTrick: state.currentTrick,
        currentPlayerIndex: allBidsPlaced
            ? state.trickLeaderIndex
            : (state.currentPlayerIndex + 1) % state.seats.length,
        trickLeaderIndex: state.trickLeaderIndex,
        tricksWon: state.tricksWon,
        trumpSuit: state.trumpSuit,
        trickNumber: state.trickNumber,
        phase: allBidsPlaced
            ? TrickTakingPhase.playing
            : TrickTakingPhase.bidding,
        bids: bids,
        capturedHearts: state.heartsCaptured,
        queenOfSpadesCapturedBy: state.queenOfSpadesCapturedBy,
        cardsPerPlayer: state.cardsPerPlayer,
        passDirection: state.passDirection,
        heartsBroken: state.heartsBroken,
      );
      return Applied(next, events);
    }

    if (state.phase != TrickTakingPhase.playing ||
        action is! PlayTrickCard ||
        !legal.any((candidate) =>
            candidate is PlayTrickCard && candidate.cardId == action.cardId)) {
      return const Rejected(RejectReason.illegalAction);
    }

    final hands = {
      for (final entry in state.hands.entries)
        entry.key: List<TrickCard>.of(entry.value),
    };
    final hand = hands[seat]!;
    final index = hand.indexWhere((card) => card.id == action.cardId);
    if (index < 0) return const Rejected(RejectReason.illegalAction);

    final card = hand.removeAt(index);
    final trick = [
      ...state.currentTrick,
      PlayedTrickCard(seat: seat, card: card),
    ];
    final events = <GameEvent<Object?>>[
      GameEvent<Object?>(
        type: 'trick-card-played',
        payload: {
          'seat': seat,
          'cardId': card.id,
          'suit': card.suit.name,
          'rank': card.rank.value,
        },
        audience: const PublicAudience(),
      ),
    ];

    var currentIndex = (state.currentPlayerIndex + 1) % state.seats.length;
    var leaderIndex = state.trickLeaderIndex;
    var trickNumber = state.trickNumber;
    final tricksWon = Map<SeatId, int>.of(state.tricksWon);
    final heartsCaptured = Map<SeatId, int>.of(state.heartsCaptured);
    var queenOfSpadesCapturedBy = state.queenOfSpadesCapturedBy;
    var heartsBroken = state.heartsBroken;
    if (card.suit == CardSuit.hearts) heartsBroken = true;
    var currentTrick = trick;
    var winners = <SeatId>[];
    var nextPhase = TrickTakingPhase.playing;

    if (trick.length == state.seats.length) {
      final winningPlay = _winningPlay(trick, state.trumpSuit);
      tricksWon[winningPlay.seat] = tricksWon[winningPlay.seat]! + 1;
      for (final played in trick) {
        if (played.card.suit == CardSuit.hearts) {
          heartsCaptured[winningPlay.seat] =
              heartsCaptured[winningPlay.seat]! + 1;
        }
        if (played.card.suit == CardSuit.spades &&
            played.card.rank == CardRank.queen) {
          queenOfSpadesCapturedBy = winningPlay.seat;
        }
      }
      leaderIndex = state.seats.indexOf(winningPlay.seat);
      currentIndex = leaderIndex;
      trickNumber++;
      currentTrick = const [];

      events.add(GameEvent<Object?>(
        type: 'trick-resolved',
        payload: {'winner': winningPlay.seat, 'trickNumber': trickNumber},
        audience: const PublicAudience(),
      ));

      if (hands.values.every((remaining) => remaining.isEmpty)) {
        final best = tricksWon.values.reduce((a, b) => a > b ? a : b);
        winners = state.seats
            .where((candidate) => tricksWon[candidate] == best)
            .toList(growable: false);
        nextPhase = TrickTakingPhase.finished;
        events.add(GameEvent<Object?>(
          type: 'trick-game-finished',
          payload: {'winners': winners, 'tricksWon': tricksWon},
          audience: const PublicAudience(),
        ));
      }
    }

    final next = TrickTakingState(
      seats: state.seats,
      hands: hands,
      currentTrick: currentTrick,
      currentPlayerIndex: currentIndex,
      trickLeaderIndex: leaderIndex,
      tricksWon: tricksWon,
      trumpSuit: state.trumpSuit,
      trickNumber: trickNumber,
      phase: nextPhase,
      bids: state.bids,
      capturedHearts: heartsCaptured,
      queenOfSpadesCapturedBy: queenOfSpadesCapturedBy,
      cardsPerPlayer: state.cardsPerPlayer,
      passDirection: state.passDirection,
      heartsBroken: heartsBroken,
      winners: winners,
    );
    return Applied(next, events);
  }

  @override
  TrickTakingPublicView publicView(TrickTakingState state) =>
      TrickTakingPublicView(
        seats: state.seats,
        handCounts: {
          for (final entry in state.hands.entries)
            entry.key: entry.value.length,
        },
        currentTrick: state.currentTrick,
        currentSeat: state.currentSeat,
        trickLeader: state.trickLeader,
        tricksWon: state.tricksWon,
        trumpSuit: state.trumpSuit,
        trickNumber: state.trickNumber,
        phase: state.phase,
        bids: rules.revealBids && state.phase != TrickTakingPhase.bidding
            ? state.bids
            : const {},
        heartsCaptured: state.heartsCaptured,
        queenOfSpadesCapturedBy: state.queenOfSpadesCapturedBy,
        winners: state.winners,
      );

  @override
  TrickTakingPrivateView privateView(TrickTakingState state, SeatId seat) {
    final hand = state.hands[seat];
    if (hand == null) throw ArgumentError('Unknown seat: $seat');
    return TrickTakingPrivateView(
      seat: seat,
      hand: hand,
      bid: state.bids[seat],
      selectedToPass: state.passSelections[seat] ?? const [],
    );
  }

  @override
  Outcome? outcome(TrickTakingState state) => state.isFinished
      ? Outcome(
          winners: state.winners,
          scores: {
            for (final entry in state.tricksWon.entries)
              entry.key: entry.value,
          },
          reason: 'Most tricks won.',
        )
      : null;

  PlayedTrickCard _winningPlay(
    List<PlayedTrickCard> trick,
    CardSuit? trumpSuit,
  ) {
    final leadSuit = trick.first.card.suit;
    final trumps = trumpSuit == null
        ? <PlayedTrickCard>[]
        : trick.where((play) => play.card.suit == trumpSuit).toList();
    final candidates = trumps.isNotEmpty
        ? trumps
        : trick.where((play) => play.card.suit == leadSuit).toList();

    return candidates.reduce((best, candidate) =>
        candidate.card.rank.value > best.card.rank.value ? candidate : best);
  }
}

Map<SeatId, int> _completeNonNegativeCounts(
  Iterable<SeatId> seats,
  Map<SeatId, int> values,
) {
  final seatList = seats.toList(growable: false);
  if (values.keys.any((seat) => !seatList.contains(seat)) ||
      values.values.any((count) => count < 0)) {
    throw ArgumentError('Captured-card counts must be non-negative and seated.');
  }
  return Map.unmodifiable({
    for (final seat in seatList) seat: values[seat] ?? 0,
  });
}

List<List<TrickCard>> _cardCombinations(List<TrickCard> cards, int count) {
  if (count == 0) return const [[]];
  if (count > cards.length) return const [];
  final result = <List<TrickCard>>[];
  void visit(int start, List<TrickCard> selected) {
    if (selected.length == count) {
      result.add(List.unmodifiable(selected));
      return;
    }
    final remaining = count - selected.length;
    for (var i = start; i <= cards.length - remaining; i++) {
      selected.add(cards[i]);
      visit(i + 1, selected);
      selected.removeLast();
    }
  }
  visit(0, []);
  return result;
}
