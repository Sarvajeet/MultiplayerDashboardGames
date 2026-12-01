import 'package:tt_engine/tt_engine.dart';

import 'scoring.dart';

/// Partnership Spades scoring with nil bids.
///
/// Four seats are assigned to two teams, with exactly two seats per team.
/// A bid of zero is treated as nil. Team contract tricks include tricks won
/// by either partner; nil success/failure bonuses are added to the shared
/// team score. Each teammate receives the same team total and bag balance,
/// which keeps the existing seat-based match state compatible.
final class SpadesPartnershipScoring implements TrickScoringStrategy {
  SpadesPartnershipScoring({
    required Map<SeatId, String> teams,
    this.pointsPerBid = 10,
    this.pointsPerBag = 1,
    this.nilBonus = 100,
    this.bagLimit = 10,
    this.bagPenalty = 100,
  }) : teams = Map.unmodifiable(teams) {
    final grouped = <String, int>{};
    for (final team in this.teams.values) {
      if (team.trim().isEmpty) throw ArgumentError('Team names cannot be empty.');
      grouped[team] = (grouped[team] ?? 0) + 1;
    }
    if (this.teams.length != 4 ||
        grouped.length != 2 ||
        grouped.values.any((count) => count != 2) ||
        pointsPerBid < 0 ||
        pointsPerBag < 0 ||
        nilBonus < 0 ||
        bagLimit < 1 ||
        bagPenalty < 0) {
      throw ArgumentError('Spades partnership scoring requires two pairs and valid scoring values.');
    }
  }

  final Map<SeatId, String> teams;
  final int pointsPerBid;
  final int pointsPerBag;
  final int nilBonus;
  final int bagLimit;
  final int bagPenalty;

  @override
  TrickScoreResult score(TrickRoundResult round) {
    if (round.seats.length != 4 ||
        round.seats.any((seat) => !teams.containsKey(seat)) ||
        round.seats.any((seat) => !round.bids.containsKey(seat))) {
      throw ArgumentError('Partnership Spades requires bids and team assignments for four seats.');
    }

    final scores = <SeatId, num>{};
    final bagsRemaining = <SeatId, int>{};
    final penalties = <SeatId, int>{};
    final teamNames = teams.values.toSet();

    for (final team in teamNames) {
      final members = round.seats.where((seat) => teams[seat] == team).toList();
      final oldBags = members.map((seat) => round.existingBags[seat] ?? 0).toSet();
      if (oldBags.length != 1 || oldBags.single < 0) {
        throw ArgumentError('Partners must share the same non-negative bag balance.');
      }

      final teamBid = members
          .where((seat) => round.bids[seat]! > 0)
          .fold<int>(0, (sum, seat) => sum + round.bids[seat]!);
      final teamTricks = members.fold<int>(
        0,
        (sum, seat) => sum + round.tricksWon[seat]!,
      );
      final nilScore = members
          .where((seat) => round.bids[seat] == 0)
          .fold<int>(0, (sum, seat) =>
              sum + (round.tricksWon[seat] == 0 ? nilBonus : -nilBonus));

      final overtricks = teamTricks - teamBid;
      final madeContract = teamTricks >= teamBid;
      final rawBags = oldBags.single + (madeContract ? overtricks : 0);
      final bagPenalties = rawBags ~/ bagLimit;
      final teamScore = (madeContract
              ? teamBid * pointsPerBid + overtricks * pointsPerBag
              : -teamBid * pointsPerBid) +
          nilScore -
          bagPenalties * bagPenalty;
      final remaining = madeContract ? rawBags % bagLimit : oldBags.single;

      for (final seat in members) {
        scores[seat] = teamScore;
        bagsRemaining[seat] = remaining;
        penalties[seat] = bagPenalties;
      }
    }

    return TrickScoreResult(
      scores: scores,
      bagsRemaining: bagsRemaining,
      bagPenalties: penalties,
      description: 'Spades partnership, nil and bag scoring',
    );
  }
}
