import 'package:tt_engine/tt_engine.dart';

import 'scoring.dart';
import 'spades_partnership_scoring.dart';

/// Immutable cumulative state for a multi-round trick-taking match.
final class TrickMatchState {
  TrickMatchState({
    required Iterable<SeatId> seats,
    required Map<SeatId, num> totals,
    required this.roundsPlayed,
    Map<SeatId, int> bags = const {},
    required this.isComplete,
    Iterable<SeatId> winners = const [],
  })  : seats = List.unmodifiable(seats),
        totals = Map.unmodifiable(totals),
        bags = Map.unmodifiable({
          for (final seat in seats) seat: bags[seat] ?? 0,
        }),
        winners = List.unmodifiable(winners) {
    if (this.seats.length < 2 ||
        this.seats.toSet().length != this.seats.length ||
        this.totals.length != this.seats.length ||
        this.seats.any((seat) => !this.totals.containsKey(seat)) ||
        this.bags.values.any((value) => value < 0) ||
        roundsPlayed < 0 ||
        (isComplete && this.winners.isEmpty) ||
        this.winners.any((seat) => !this.seats.contains(seat))) {
      throw ArgumentError('Invalid trick-taking match state.');
    }
  }

  final List<SeatId> seats;
  final Map<SeatId, num> totals;
  final Map<SeatId, int> bags;
  final int roundsPlayed;
  final bool isComplete;
  final List<SeatId> winners;
}

/// Applies a title's round-scoring strategy and carries totals between rounds.
///
/// [highestScoreWins] is false for penalty-based titles such as Hearts.
/// A match ends after [maximumRounds], or as soon as [targetScore] is reached.
final class TrickMatch {
  TrickMatch({
    required Iterable<SeatId> seats,
    required this.scoring,
    this.maximumRounds,
    this.targetScore,
    this.highestScoreWins = true,
  })  : seats = List.unmodifiable(seats) {
    if (this.seats.length < 2 ||
        this.seats.toSet().length != this.seats.length ||
        (maximumRounds != null && maximumRounds! < 1) ||
        (targetScore != null && targetScore! <= 0)) {
      throw ArgumentError('Invalid trick-taking match configuration.');
    }
  }

  final List<SeatId> seats;
  final TrickScoringStrategy scoring;
  final int? maximumRounds;
  final num? targetScore;
  final bool highestScoreWins;

  TrickMatchState get initialState => TrickMatchState(
        seats: seats,
        totals: {for (final seat in seats) seat: 0},
        roundsPlayed: 0,
        isComplete: false,
      );

  TrickMatchState recordRound(
    TrickMatchState state,
    TrickRoundResult round,
  ) {
    if (state.isComplete) throw StateError('The match is already complete.');
    if (state.seats.length != seats.length ||
        state.seats.toSet().difference(seats.toSet()).isNotEmpty ||
        round.seats.length != seats.length ||
        round.seats.toSet().difference(seats.toSet()).isNotEmpty) {
      throw ArgumentError('Match and round must use the configured seats.');
    }
    if (state.roundsPlayed != 0 &&
        (state.seats.toSet().difference(seats.toSet()).isNotEmpty)) {
      throw ArgumentError('Match state belongs to a different match.');
    }

    final input = TrickRoundResult(
      seats: seats,
      tricksWon: round.tricksWon,
      bids: round.bids,
      heartsCaptured: round.heartsCaptured,
      queenOfSpadesCapturedBy: round.queenOfSpadesCapturedBy,
      existingBags: scoring is SpadesBidScoring ||
              scoring is SpadesPartnershipScoring
          ? state.bags
          : round.existingBags,
    );
    final result = scoring.score(input);
    final totals = {
      for (final seat in seats)
        seat: state.totals[seat]! + (result.scores[seat] ?? 0),
    };
    final nextRound = state.roundsPlayed + 1;
    // Both contract targets and penalty limits are reached by crossing the
    // configured positive threshold. The win direction only affects ranking.
    final reachedTarget = targetScore != null &&
        totals.values.any((score) => score >= targetScore!);
    final complete = (maximumRounds != null && nextRound >= maximumRounds!) ||
        reachedTarget;
    final best = highestScoreWins
        ? totals.values.reduce((a, b) => a > b ? a : b)
        : totals.values.reduce((a, b) => a < b ? a : b);

    return TrickMatchState(
      seats: seats,
      totals: totals,
      bags: scoring is SpadesBidScoring ||
              scoring is SpadesPartnershipScoring
          ? result.bagsRemaining
          : state.bags,
      roundsPlayed: nextRound,
      isComplete: complete,
      winners: complete
          ? seats.where((seat) => totals[seat] == best).toList()
          : const [],
    );
  }
}
