import 'package:tt_engine/tt_engine.dart';

import 'trick_taking_game.dart';

/// Completed trick-taking round inputs shared by every title scoring strategy.
final class TrickRoundResult {
  TrickRoundResult({
    required Iterable<SeatId> seats,
    required Map<SeatId, int> tricksWon,
    Map<SeatId, int> bids = const {},
    Map<SeatId, int> heartsCaptured = const {},
    Map<SeatId, int> existingBags = const {},
    this.queenOfSpadesCapturedBy,
  })  : seats = List.unmodifiable(seats),
        tricksWon = Map.unmodifiable(tricksWon),
        bids = Map.unmodifiable(bids),
        heartsCaptured = Map.unmodifiable(heartsCaptured),
        existingBags = Map.unmodifiable(existingBags) {
    if (this.seats.length < 2 || this.seats.toSet().length != this.seats.length) {
      throw ArgumentError('A round requires at least two unique seats.');
    }
    _validateSeatMap(this.seats, this.tricksWon, 'tricksWon', requireAll: true);
    _validateSeatMap(this.seats, this.bids, 'bids');
    _validateSeatMap(this.seats, this.heartsCaptured, 'heartsCaptured');
    _validateSeatMap(this.seats, this.existingBags, 'existingBags');
    if (queenOfSpadesCapturedBy != null &&
        !this.seats.contains(queenOfSpadesCapturedBy)) {
      throw ArgumentError('Queen of Spades must belong to a seated player.');
    }
  }

  final List<SeatId> seats;
  final Map<SeatId, int> tricksWon;
  final Map<SeatId, int> bids;
  final Map<SeatId, int> heartsCaptured;
  final Map<SeatId, int> existingBags;
  final SeatId? queenOfSpadesCapturedBy;

  factory TrickRoundResult.fromState(
    TrickTakingState state, {
    Map<SeatId, int> existingBags = const {},
  }) {
    if (!state.isFinished) {
      throw StateError('A round can be scored only after it has finished.');
    }
    return TrickRoundResult(
      seats: state.seats,
      tricksWon: state.tricksWon,
      bids: state.bids,
      heartsCaptured: state.heartsCaptured,
      existingBags: existingBags,
      queenOfSpadesCapturedBy: state.queenOfSpadesCapturedBy,
    );
  }
}

/// Immutable scoring output. Scores are deltas for this round.
final class TrickScoreResult {
  TrickScoreResult({
    required Map<SeatId, num> scores,
    Map<SeatId, int> bagsRemaining = const {},
    Map<SeatId, int> bagPenalties = const {},
    this.description = '',
  })  : scores = Map.unmodifiable(scores),
        bagsRemaining = Map.unmodifiable(bagsRemaining),
        bagPenalties = Map.unmodifiable(bagPenalties);

  final Map<SeatId, num> scores;
  final Map<SeatId, int> bagsRemaining;
  final Map<SeatId, int> bagPenalties;
  final String description;
}

/// Game title scoring is a strategy over a completed, game-agnostic round.
abstract interface class TrickScoringStrategy {
  TrickScoreResult score(TrickRoundResult round);
}

/// Contract scoring for bid-based titles.
///
/// A successful bid scores [pointsPerBid] per contracted trick plus optional
/// [pointsPerOvertrick] for each extra trick. A failed contract loses
/// [pointsPerBid] for each contracted trick.
final class ContractBidScoring implements TrickScoringStrategy {
  const ContractBidScoring({
    this.pointsPerBid = 10,
    this.pointsPerOvertrick = 0,
  })  : assert(pointsPerBid >= 0),
        assert(pointsPerOvertrick >= 0);

  final num pointsPerBid;
  final num pointsPerOvertrick;

  @override
  TrickScoreResult score(TrickRoundResult round) {
    if (round.seats.any((seat) => !round.bids.containsKey(seat))) {
      throw ArgumentError('Every player must have a bid for contract scoring.');
    }
    final scores = <SeatId, num>{};
    for (final seat in round.seats) {
      final bid = round.bids[seat]!;
      final tricks = round.tricksWon[seat]!;
      scores[seat] = tricks >= bid
          ? bid * pointsPerBid + (tricks - bid) * pointsPerOvertrick
          : -bid * pointsPerBid;
    }
    return TrickScoreResult(
      scores: scores,
      description: 'Contract bid scoring',
    );
  }
}

/// Spades-style contract scoring with accumulated bags and a configurable
/// penalty when a player's overtricks reach [bagLimit].
final class SpadesBidScoring implements TrickScoringStrategy {
  const SpadesBidScoring({
    this.pointsPerBid = 10,
    this.pointsPerBag = 1,
    this.bagLimit = 10,
    this.bagPenalty = 100,
  })  : assert(pointsPerBid >= 0),
        assert(pointsPerBag >= 0),
        assert(bagLimit >= 1),
        assert(bagPenalty >= 0);

  final int pointsPerBid;
  final int pointsPerBag;
  final int bagLimit;
  final int bagPenalty;

  @override
  TrickScoreResult score(TrickRoundResult round) {
    if (round.seats.any((seat) => !round.bids.containsKey(seat))) {
      throw ArgumentError('Every player must have a bid for Spades scoring.');
    }
    final scores = <SeatId, num>{};
    final bagsRemaining = <SeatId, int>{};
    final bagPenalties = <SeatId, int>{};

    for (final seat in round.seats) {
      final bid = round.bids[seat]!;
      final tricks = round.tricksWon[seat]!;
      final oldBags = round.existingBags[seat] ?? 0;
      if (oldBags < 0) throw ArgumentError('Existing bags cannot be negative.');

      if (tricks < bid) {
        scores[seat] = -bid * pointsPerBid;
        bagsRemaining[seat] = oldBags;
        bagPenalties[seat] = 0;
        continue;
      }

      final overtricks = tricks - bid;
      final totalBags = oldBags + overtricks;
      final penalties = totalBags ~/ bagLimit;
      scores[seat] = bid * pointsPerBid +
          overtricks * pointsPerBag -
          penalties * bagPenalty;
      bagsRemaining[seat] = totalBags % bagLimit;
      bagPenalties[seat] = penalties;
    }

    return TrickScoreResult(
      scores: scores,
      bagsRemaining: bagsRemaining,
      bagPenalties: bagPenalties,
      description: 'Spades contract and bag scoring',
    );
  }
}

/// Hearts-style penalty scoring. Each heart is one penalty point and the
/// Queen of Spades is thirteen. Shooting the moon transfers [moonPenalty]
/// points to every opponent and gives the shooter zero penalty for the round.
final class HeartsPenaltyScoring implements TrickScoringStrategy {
  const HeartsPenaltyScoring({
    this.pointsPerHeart = 1,
    this.queenOfSpadesPenalty = 13,
    this.moonPenalty = 26,
    this.allowShootTheMoon = true,
  })  : assert(pointsPerHeart >= 0),
        assert(queenOfSpadesPenalty >= 0),
        assert(moonPenalty >= 0);

  final int pointsPerHeart;
  final int queenOfSpadesPenalty;
  final int moonPenalty;
  final bool allowShootTheMoon;

  @override
  TrickScoreResult score(TrickRoundResult round) {
    if (round.heartsCaptured.values.any((count) => count > 13) ||
        round.heartsCaptured.values.fold<int>(0, (sum, count) => sum + count) > 13) {
      throw ArgumentError('A Hearts round cannot capture more than thirteen hearts.');
    }
    final shooter = allowShootTheMoon
        ? round.seats.cast<SeatId?>().firstWhere(
              (seat) =>
                  seat != null &&
                  (round.heartsCaptured[seat] ?? 0) == 13 &&
                  round.queenOfSpadesCapturedBy == seat,
              orElse: () => null,
            )
        : null;

    final scores = <SeatId, num>{};
    for (final seat in round.seats) {
      if (shooter != null) {
        scores[seat] = seat == shooter ? 0 : -moonPenalty;
        continue;
      }
      final hearts = round.heartsCaptured[seat] ?? 0;
      if (hearts > 13) {
        throw ArgumentError('A player cannot capture more than thirteen hearts.');
      }
      final queenPenalty =
          round.queenOfSpadesCapturedBy == seat ? queenOfSpadesPenalty : 0;
      scores[seat] = -(hearts * pointsPerHeart + queenPenalty);
    }

    return TrickScoreResult(
      scores: scores,
      description: shooter == null ? 'Hearts penalty scoring' : 'Shoot the moon',
    );
  }
}

void _validateSeatMap(
  List<SeatId> seats,
  Map<SeatId, int> values,
  String name, {
  bool requireAll = false,
}) {
  if (values.keys.any((seat) => !seats.contains(seat)) ||
      (requireAll && seats.any((seat) => !values.containsKey(seat))) ||
      values.values.any((value) => value < 0)) {
    throw ArgumentError('$name must contain non-negative values for seated players.');
  }
}
