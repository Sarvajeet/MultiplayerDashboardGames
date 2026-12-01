import 'package:tt_engine/tt_engine.dart';

import 'match_scoring.dart';
import 'scoring.dart';
import 'title_presets.dart';
import 'trick_taking_game.dart';

/// Supported starter match flows. Each round is still played by the same
/// [TrickTakingGame]; this class only selects its title configuration and
/// carries the title's cumulative score into the next round.
enum TrickTakingTitleKind { callBreak, spades, hearts }

/// Coordinates setup and scoring across rounds for the built-in titles.
///
/// For Hearts, pass direction is selected automatically from the one-based
/// round number. For Call Break and Spades, the same title preset is reused
/// each round. The caller remains responsible for hosting the returned game
/// in the authoritative session and persisting [state] between sessions.
final class TrickTakingTitleMatch {
  TrickTakingTitleMatch._({
    required this.kind,
    required Iterable<SeatId> seats,
    required this.scoring,
    this.maximumRounds,
    this.targetScore,
    required this.highestScoreWins,
  })  : seats = List.unmodifiable(seats),
        match = TrickMatch(
          seats: seats,
          scoring: scoring,
          maximumRounds: maximumRounds,
          targetScore: targetScore,
          highestScoreWins: highestScoreWins,
        );

  factory TrickTakingTitleMatch.callBreak({
    required Iterable<SeatId> seats,
    int maximumRounds = 5,
  }) {
    final preset = TrickTakingTitlePreset.callBreak();
    return TrickTakingTitleMatch._(
      kind: TrickTakingTitleKind.callBreak,
      seats: seats,
      scoring: preset.scoring,
      maximumRounds: maximumRounds,
      highestScoreWins: true,
    );
  }

  factory TrickTakingTitleMatch.spades({
    required Iterable<SeatId> seats,
    num targetScore = 500,
  }) {
    final preset = TrickTakingTitlePreset.spades();
    return TrickTakingTitleMatch._(
      kind: TrickTakingTitleKind.spades,
      seats: seats,
      scoring: preset.scoring,
      targetScore: targetScore,
      highestScoreWins: true,
    );
  }

  factory TrickTakingTitleMatch.hearts({
    required Iterable<SeatId> seats,
    num penaltyLimit = 100,
  }) {
    final preset = TrickTakingTitlePreset.hearts();
    return TrickTakingTitleMatch._(
      kind: TrickTakingTitleKind.hearts,
      seats: seats,
      scoring: preset.scoring,
      targetScore: penaltyLimit,
      highestScoreWins: false,
    );
  }

  final TrickTakingTitleKind kind;
  final List<SeatId> seats;
  final TrickScoringStrategy scoring;
  final int? maximumRounds;
  final num? targetScore;
  final bool highestScoreWins;
  final TrickMatch match;

  TrickMatchState get initialState => match.initialState;

  /// Builds the shared engine configuration for the next round.
  TrickTakingTitlePreset presetForRound(TrickMatchState state) {
    _validateMatchState(state);
    if (state.isComplete) {
      throw StateError('The match is complete; no further round can start.');
    }
    final roundNumber = state.roundsPlayed + 1;
    return switch (kind) {
      TrickTakingTitleKind.callBreak => TrickTakingTitlePreset.callBreak(),
      TrickTakingTitleKind.spades => TrickTakingTitlePreset.spades(),
      TrickTakingTitleKind.hearts =>
        TrickTakingTitlePreset.hearts(roundNumber: roundNumber),
    };
  }

  /// Creates a fresh authoritative round state using the next round's rules.
  TrickTakingState startNextRound(
    TrickMatchState state,
    GameConfig config,
    GameRng rng,
  ) =>
      presetForRound(state).game.setup(config, seats, rng);

  /// Applies the finished round's title scoring and advances match totals.
  TrickMatchState recordCompletedRound(
    TrickMatchState matchState,
    TrickTakingState roundState,
  ) {
    _validateMatchState(matchState);
    if (!roundState.isFinished) {
      throw StateError('Only a completed trick-taking round can be scored.');
    }
    if (roundState.seats.length != seats.length ||
        roundState.seats.toSet().difference(seats.toSet()).isNotEmpty) {
      throw ArgumentError('Round seats do not match the configured match.');
    }
    final preset = kind == TrickTakingTitleKind.hearts
        ? TrickTakingTitlePreset.hearts(roundNumber: matchState.roundsPlayed + 1)
        : presetForRound(matchState);
    return match.recordRound(
      matchState,
      TrickRoundResult.fromState(roundState, existingBags: matchState.bags),
    );
  }

  void _validateMatchState(TrickMatchState state) {
    if (state.seats.length != seats.length ||
        state.seats.toSet().difference(seats.toSet()).isNotEmpty) {
      throw ArgumentError('Match state belongs to a different set of seats.');
    }
  }
}
