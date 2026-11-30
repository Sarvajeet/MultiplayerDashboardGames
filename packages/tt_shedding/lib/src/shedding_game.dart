import 'package:tt_engine/tt_engine.dart';

enum CardColor { red, yellow, green, blue }

enum CardKind {
  number,
  skip,
  reverse,
  drawTwo,
  wild,
  wildDrawFour,
  wildNumber,
}

class SheddingCard {
  const SheddingCard({
    required this.id,
    required this.kind,
    this.color,
    this.number,
  }) : assert(
          kind == CardKind.wild || kind == CardKind.wildDrawFour
              ? color == null
              : color != null,
        );

  final String id;
  final CardColor? color;
  final CardKind kind;
  final int? number;

  bool get isWild =>
      kind == CardKind.wild ||
      kind == CardKind.wildDrawFour ||
      kind == CardKind.wildNumber;

  bool get isDrawCard =>
      kind == CardKind.drawTwo || kind == CardKind.wildDrawFour;

  int get drawValue {
    switch (kind) {
      case CardKind.drawTwo:
        return 2;
      case CardKind.wildDrawFour:
        return 4;
      default:
        return 0;
    }
  }
}

/// A deck recipe lets a family variant change its cards without changing
/// turn progression, privacy, action validation or scoring infrastructure.
abstract interface class SheddingDeckDefinition {
  List<SheddingCard> createDeck();
}

/// 108-card, four-colour action-card deck for sUNO-style games.
final class UnoStyleDeck implements SheddingDeckDefinition {
  const UnoStyleDeck();

  @override
  List<SheddingCard> createDeck() {
    final cards = <SheddingCard>[];
    var id = 0;
    for (final color in CardColor.values) {
      cards.add(SheddingCard(
        id: 'c${id++}',
        color: color,
        kind: CardKind.number,
        number: 0,
      ));
      for (var number = 1; number <= 9; number++) {
        for (var copy = 0; copy < 2; copy++) {
          cards.add(SheddingCard(
            id: 'c${id++}',
            color: color,
            kind: CardKind.number,
            number: number,
          ));
        }
      }
      for (final kind in [
        CardKind.skip,
        CardKind.reverse,
        CardKind.drawTwo,
      ]) {
        for (var copy = 0; copy < 2; copy++) {
          cards.add(SheddingCard(
            id: 'c${id++}',
            color: color,
            kind: kind,
          ));
        }
      }
    }
    for (var copy = 0; copy < 4; copy++) {
      cards.add(SheddingCard(id: 'c${id++}', kind: CardKind.wild));
      cards.add(SheddingCard(
        id: 'c${id++}',
        kind: CardKind.wildDrawFour,
      ));
    }
    return cards;
  }
}

/// Standard 52-card deck where eights are wild and let a player choose suit.
final class ClassicEightsDeck implements SheddingDeckDefinition {
  const ClassicEightsDeck();

  @override
  List<SheddingCard> createDeck() {
    final cards = <SheddingCard>[];
    var id = 0;
    for (final color in CardColor.values) {
      for (var rank = 1; rank <= 13; rank++) {
        cards.add(SheddingCard(
          id: 'e${id++}',
          color: color,
          kind: rank == 8 ? CardKind.wildNumber : CardKind.number,
          number: rank,
        ));
      }
    }
    return cards;
  }
}

class SheddingRules {
  const SheddingRules({
    this.cardsPerPlayer = 7,
    this.allowStacking = false,
    this.allowWildDrawFourAtAnyTime = true,
    this.reverseActsAsSkipInDuel = true,
  }) : assert(cardsPerPlayer >= 1);

  final int cardsPerPlayer;
  final bool allowStacking;
  final bool allowWildDrawFourAtAnyTime;
  final bool reverseActsAsSkipInDuel;
}

sealed class SheddingAction {
  const SheddingAction();
}

final class PlaySheddingCard extends SheddingAction {
  const PlaySheddingCard(this.cardId, {this.chosenColor});

  final String cardId;
  final CardColor? chosenColor;
}

final class DrawSheddingCard extends SheddingAction {
  const DrawSheddingCard();
}

final class PassSheddingTurn extends SheddingAction {
  const PassSheddingTurn();
}

class SheddingState {
  SheddingState({
    required List<SeatId> seats,
    required Map<SeatId, List<SheddingCard>> hands,
    required List<SheddingCard> drawPile,
    required List<SheddingCard> discardPile,
    required this.currentPlayerIndex,
    required this.direction,
    required this.activeColor,
    required this.pendingDraw,
    required this.hasDrawnThisTurn,
    this.winner,
  })  : seats = List.unmodifiable(seats),
        hands = Map.unmodifiable({
          for (final entry in hands.entries)
            entry.key: List<SheddingCard>.unmodifiable(entry.value),
        }),
        drawPile = List.unmodifiable(drawPile),
        discardPile = List.unmodifiable(discardPile);

  final List<SeatId> seats;
  final Map<SeatId, List<SheddingCard>> hands;
  final List<SheddingCard> drawPile;
  final List<SheddingCard> discardPile;
  final int currentPlayerIndex;
  final int direction;
  final CardColor activeColor;
  final int pendingDraw;
  final bool hasDrawnThisTurn;
  final SeatId? winner;

  SeatId get currentSeat => seats[currentPlayerIndex];
  SheddingCard get topCard => discardPile.last;
}

class SheddingPublicView {
  SheddingPublicView({
    required this.seats,
    required this.handCounts,
    required this.topCard,
    required this.activeColor,
    required this.currentSeat,
    required this.pendingDraw,
    required this.direction,
    required this.winner,
  });

  final List<SeatId> seats;
  final Map<SeatId, int> handCounts;
  final SheddingCard topCard;
  final CardColor activeColor;
  final SeatId currentSeat;
  final int pendingDraw;
  final int direction;
  final SeatId? winner;
}

class SheddingPrivateView {
  SheddingPrivateView({
    required this.seat,
    required this.hand,
    required this.hasDrawnThisTurn,
  });

  final SeatId seat;
  final List<SheddingCard> hand;
  final bool hasDrawnThisTurn;
}

/// One configurable engine for sUNO-style, Crazy Eights-style and other
/// match-and-shed games. Variants should configure rules, not fork this engine.
final class SheddingGame
    implements
        GameDefinition<SheddingState, SheddingAction, SheddingPublicView,
            SheddingPrivateView> {
  SheddingGame({
    this.rules = const SheddingRules(),
    this.deck = const UnoStyleDeck(),
    GameInfo? gameInfo,
  }) : _gameInfo = gameInfo ??
            const GameInfo(
              id: 'shedding.family',
              name: 'Shedding Family',
              version: 1,
              minPlayers: 2,
              maxPlayers: 8,
              tags: {'cards', 'turn-based', 'family-engine'},
            );

  /// A named title configuration backed by the shared shedding engine.
  factory SheddingGame.colourClash({
    SheddingRules rules = const SheddingRules(),
  }) =>
      SheddingGame(
        rules: rules,
        deck: const UnoStyleDeck(),
        gameInfo: const GameInfo(
          id: 'colour-clash',
          name: 'Colour Clash',
          version: 1,
          minPlayers: 2,
          maxPlayers: 8,
          tags: {'cards', 'shedding', 'family'},
        ),
      );

  /// A classic 52-card shedding variant where eights change the active suit.
  factory SheddingGame.eightSwitch({
    SheddingRules rules = const SheddingRules(cardsPerPlayer: 5),
  }) =>
      SheddingGame(
        rules: rules,
        deck: const ClassicEightsDeck(),
        gameInfo: const GameInfo(
          id: 'eight-switch',
          name: 'Eight Switch',
          version: 1,
          minPlayers: 2,
          maxPlayers: 8,
          tags: {'cards', 'shedding', 'family'},
        ),
      );

  final SheddingRules rules;
  final SheddingDeckDefinition deck;
  final GameInfo _gameInfo;

  @override
  GameInfo get info => _gameInfo;

  @override
  SheddingState setup(
    GameConfig config,
    List<SeatId> seats,
    GameRng rng,
  ) {
    if (seats.length < info.minPlayers || seats.length > info.maxPlayers) {
      throw ArgumentError('Shedding games require 2 to 8 players.');
    }
    if (seats.toSet().length != seats.length) {
      throw ArgumentError('Seat identifiers must be unique.');
    }

    final cardsPerPlayer = config.value<int>(
      'cardsPerPlayer',
      fallback: rules.cardsPerPlayer,
    );
    if (cardsPerPlayer < 1) {
      throw ArgumentError('cardsPerPlayer must be at least one.');
    }
    final cards = deck.createDeck();
    if (cardsPerPlayer * seats.length >= cards.length) {
      throw ArgumentError('Not enough cards in this deck for the selected seats.');
    }
    _shuffle(cards, rng);
    final hands = <SeatId, List<SheddingCard>>{
      for (final seat in seats)
        seat: List<SheddingCard>.generate(
          cardsPerPlayer,
          (_) => cards.removeLast(),
        ),
    };

    // A wild opening card would require an extra colour choice. Keep setup
    // deterministic and simple by moving it to the bottom of the draw pile.
    while (cards.isNotEmpty && cards.last.kind != CardKind.number) {
      cards.insert(0, cards.removeLast());
    }
    final opening = cards.removeLast();

    return SheddingState(
      seats: seats,
      hands: hands,
      drawPile: cards,
      discardPile: [opening],
      currentPlayerIndex: 0,
      direction: 1,
      activeColor: opening.color!,
      pendingDraw: 0,
      hasDrawnThisTurn: false,
    );
  }

  @override
  Stage stage(SheddingState state) =>
      SequentialStage(state.currentSeat);

  @override
  List<SheddingAction> legalActions(SheddingState state, SeatId seat) {
    if (state.winner != null || seat != state.currentSeat) return const [];

    final hand = state.hands[seat]!;
    if (state.pendingDraw > 0) {
      final stackers = rules.allowStacking
          ? hand.where((card) =>
              card.isDrawCard &&
              (card.kind == state.topCard.kind ||
                  card.kind == CardKind.wildDrawFour))
          : const <SheddingCard>[];
      return [
        ...stackers.map((card) => PlaySheddingCard(
              card.id,
              chosenColor: card.isWild ? CardColor.red : null,
            )),
        const DrawSheddingCard(),
      ];
    }

    final playable = hand.where((card) => _isPlayable(card, state)).toList();
    if (state.hasDrawnThisTurn) {
      return [
        ...playable.map((card) => PlaySheddingCard(
              card.id,
              chosenColor: card.isWild ? CardColor.red : null,
            )),
        const PassSheddingTurn(),
      ];
    }
    if (playable.isNotEmpty) {
      return playable
          .map((card) => PlaySheddingCard(
                card.id,
                chosenColor: card.isWild ? CardColor.red : null,
              ))
          .toList();
    }
    return const [DrawSheddingCard()];
  }

  @override
  Transition<SheddingState> apply(
    SheddingState state,
    SeatId seat,
    SheddingAction action,
    GameRng rng,
  ) {
    if (state.winner != null) {
      return const Rejected(RejectReason.stageClosed);
    }
    if (seat != state.currentSeat) {
      return const Rejected(RejectReason.notYourTurn);
    }
    final legal = legalActions(state, seat);
    if (!_matchesLegal(action, legal)) {
      return const Rejected(RejectReason.illegalAction);
    }

    final hands = {
      for (final entry in state.hands.entries)
        entry.key: List<SheddingCard>.of(entry.value),
    };
    final drawPile = List<SheddingCard>.of(state.drawPile);
    final discardPile = List<SheddingCard>.of(state.discardPile);
    var nextIndex = state.currentPlayerIndex;
    var direction = state.direction;
    var activeColor = state.activeColor;
    var pendingDraw = state.pendingDraw;
    var hasDrawn = false;
    SeatId? winner;

    if (action is DrawSheddingCard) {
      _refillDrawPile(drawPile, discardPile, rng);
      final card = drawPile.isEmpty ? null : drawPile.removeLast();
      if (card != null) hands[seat]!.add(card);
      if (pendingDraw > 0) {
        pendingDraw = 0;
        nextIndex = _advance(nextIndex, direction, state.seats.length);
      } else {
        hasDrawn = true;
      }
    } else if (action is PassSheddingTurn) {
      nextIndex = _advance(nextIndex, direction, state.seats.length);
    } else if (action is PlaySheddingCard) {
      final hand = hands[seat]!;
      final cardIndex = hand.indexWhere((card) => card.id == action.cardId);
      if (cardIndex < 0) {
        return const Rejected(RejectReason.illegalAction);
      }
      final card = hand.removeAt(cardIndex);
      discardPile.add(card);
      activeColor = card.isWild ? action.chosenColor! : card.color!;

      if (card.isDrawCard) pendingDraw += card.drawValue;
      if (card.kind == CardKind.reverse) {
        if (state.seats.length == 2 && rules.reverseActsAsSkipInDuel) {
          nextIndex = _advance(nextIndex, direction, state.seats.length, steps: 2);
        } else {
          direction *= -1;
          nextIndex = _advance(nextIndex, direction, state.seats.length);
        }
      } else if (card.kind == CardKind.skip) {
        nextIndex = _advance(nextIndex, direction, state.seats.length, steps: 2);
      } else if (card.isDrawCard || pendingDraw == 0) {
        nextIndex = _advance(nextIndex, direction, state.seats.length);
      }

      if (hand.isEmpty) winner = seat;
    }

    final next = SheddingState(
      seats: state.seats,
      hands: hands,
      drawPile: drawPile,
      discardPile: discardPile,
      currentPlayerIndex: nextIndex,
      direction: direction,
      activeColor: activeColor,
      pendingDraw: pendingDraw,
      hasDrawnThisTurn: hasDrawn,
      winner: winner,
    );
    return Applied(next, [
      GameEvent<Object?>(
        type: action.runtimeType.toString(),
        payload: {'seat': seat},
        audience: const PublicAudience(),
      ),
    ]);
  }

  @override
  SheddingPublicView publicView(SheddingState state) => SheddingPublicView(
        seats: state.seats,
        handCounts: {
          for (final entry in state.hands.entries)
            entry.key: entry.value.length,
        },
        topCard: state.topCard,
        activeColor: state.activeColor,
        currentSeat: state.currentSeat,
        pendingDraw: state.pendingDraw,
        direction: state.direction,
        winner: state.winner,
      );

  @override
  SheddingPrivateView privateView(SheddingState state, SeatId seat) {
    final hand = state.hands[seat];
    if (hand == null) throw ArgumentError('Unknown seat: $seat');
    return SheddingPrivateView(
      seat: seat,
      hand: hand,
      hasDrawnThisTurn: state.hasDrawnThisTurn && seat == state.currentSeat,
    );
  }

  @override
  Outcome? outcome(SheddingState state) {
    final winner = state.winner;
    return winner == null ? null : Outcome(winners: [winner]);
  }

  bool _isPlayable(SheddingCard card, SheddingState state) {
    if (card.isWild) {
      if (card.kind == CardKind.wildDrawFour &&
          !rules.allowWildDrawFourAtAnyTime &&
          state.hands[state.currentSeat]!
              .any((c) => c.color == state.activeColor)) {
        return false;
      }
      return true;
    }
    if (card.color == state.activeColor) return true;
    if (card.kind == CardKind.number &&
        state.topCard.kind == CardKind.number) {
      return card.number == state.topCard.number;
    }
    return card.kind != CardKind.number &&
        card.kind == state.topCard.kind;
  }

  bool _matchesLegal(
    SheddingAction action,
    List<SheddingAction> legal,
  ) {
    if (action is DrawSheddingCard) {
      return legal.any((a) => a is DrawSheddingCard);
    }
    if (action is PassSheddingTurn) {
      return legal.any((a) => a is PassSheddingTurn);
    }
    if (action is PlaySheddingCard) {
      final card = legal.whereType<PlaySheddingCard>().firstWhere(
            (candidate) => candidate.cardId == action.cardId,
            orElse: () => const PlaySheddingCard(''),
          );
      return card.cardId.isNotEmpty &&
          (card.chosenColor == null
              ? action.chosenColor == null
              : action.chosenColor != null);
    }
    return false;
  }

  int _advance(int index, int direction, int count, {int steps = 1}) =>
      (index + direction * steps) % count < 0
          ? (index + direction * steps) % count + count
          : (index + direction * steps) % count;

  void _refillDrawPile(
    List<SheddingCard> drawPile,
    List<SheddingCard> discardPile,
    GameRng rng,
  ) {
    if (drawPile.isNotEmpty || discardPile.length <= 1) return;
    final top = discardPile.removeLast();
    drawPile.addAll(discardPile);
    _shuffle(drawPile, rng);
    discardPile
      ..clear()
      ..add(top);
  }

  void _shuffle(List<SheddingCard> cards, GameRng rng) {
    for (var i = cards.length - 1; i > 0; i--) {
      final j = rng.nextInt(i + 1);
      final temp = cards[i];
      cards[i] = cards[j];
      cards[j] = temp;
    }
  }

}
