import 'package:tt_engine/tt_engine.dart';

import 'scoring.dart';
import 'spades_partnership_scoring.dart';
import 'trick_taking_game.dart';

/// A named title configuration composed from the shared trick-taking engine
/// and a scoring strategy. It is not a separate game implementation.
final class TrickTakingTitlePreset {
  const TrickTakingTitlePreset({
    required this.info,
    required this.game,
    required this.scoring,
  });

  final GameInfo info;
  final TrickTakingGame game;
  final TrickScoringStrategy scoring;

  /// Scores a completed round using the configured title strategy.
  ///
  /// [existingBags] carries Spades bag state across rounds.
  TrickScoreResult scoreCompletedRound(
    TrickTakingState state, {
    Map<SeatId, int> existingBags = const {},
  }) {
    if (!state.isFinished) {
      throw StateError('The round must be finished before it can be scored.');
    }
    if (state.seats.length < info.minPlayers ||
        state.seats.length > info.maxPlayers) {
      throw ArgumentError('The round player count does not match this title.');
    }
    return scoring.score(
      TrickRoundResult.fromState(
        state,
        existingBags: existingBags,
      ),
    );
  }

  /// Four-player Call Break starter configuration. Spades are trump,
  /// bids remain hidden, and successful overtricks score 0.1 each.
  factory TrickTakingTitlePreset.callBreak() {
    const info = GameInfo(
      id: 'call-break',
      name: 'Call Break',
      version: 1,
      minPlayers: 4,
      maxPlayers: 4,
      tags: {'cards', 'trick-taking', 'bidding'},
    );
    return TrickTakingTitlePreset(
      info: info,
      game: TrickTakingGame(
        gameInfo: info,
        rules: const TrickTakingRules(
          trumpSuit: CardSuit.spades,
          mustFollowSuit: true,
          requireBids: true,
          minimumBid: 1,
          maximumBid: 13,
          revealBids: false,
        ),
      ),
      scoring: const ContractBidScoring(
        pointsPerBid: 1,
        pointsPerOvertrick: 0.1,
      ),
    );
  }

  /// Four-player individual-contract Spades starter configuration.
  /// Use [spadesPartnership] for team contracts and nil scoring.
  factory TrickTakingTitlePreset.spades() {
    const info = GameInfo(
      id: 'spades',
      name: 'Spades',
      version: 1,
      minPlayers: 4,
      maxPlayers: 4,
      tags: {'cards', 'trick-taking', 'bidding', 'trump'},
    );
    return TrickTakingTitlePreset(
      info: info,
      game: TrickTakingGame(
        gameInfo: info,
        rules: const TrickTakingRules(
          trumpSuit: CardSuit.spades,
          mustFollowSuit: true,
          requireBids: true,
          minimumBid: 0,
          maximumBid: 13,
          revealBids: true,
        ),
      ),
      scoring: const SpadesBidScoring(),
    );
  }

  /// Four-player partnership Spades configuration with nil bids.
  ///
  /// [teams] maps each seat to one of exactly two team identifiers, with
  /// two seats per team. A bid of zero is scored as nil.
  factory TrickTakingTitlePreset.spadesPartnership({
    required Map<SeatId, String> teams,
    int nilBonus = 100,
    int bagLimit = 10,
    int bagPenalty = 100,
  }) {
    const info = GameInfo(
      id: 'spades-partnership',
      name: 'Spades Partnerships',
      version: 1,
      minPlayers: 4,
      maxPlayers: 4,
      tags: {'cards', 'trick-taking', 'bidding', 'trump', 'partnership'},
    );
    return TrickTakingTitlePreset(
      info: info,
      game: TrickTakingGame(
        gameInfo: info,
        rules: const TrickTakingRules(
          trumpSuit: CardSuit.spades,
          mustFollowSuit: true,
          requireBids: true,
          minimumBid: 0,
          maximumBid: 13,
          revealBids: true,
        ),
      ),
      scoring: SpadesPartnershipScoring(
        teams: teams,
        nilBonus: nilBonus,
        bagLimit: bagLimit,
        bagPenalty: bagPenalty,
      ),
    );
  }

  /// Hearts pass direction rotates left, right, across, then hold.
  /// [roundNumber] is one-based and repeats this four-round cycle.
  static HeartsPassDirection heartsPassDirectionForRound(int roundNumber) {
    if (roundNumber < 1) {
      throw ArgumentError.value(roundNumber, 'roundNumber', 'Must be at least 1.');
    }
    return switch ((roundNumber - 1) % 4) {
      0 => HeartsPassDirection.left,
      1 => HeartsPassDirection.right,
      2 => HeartsPassDirection.across,
      _ => HeartsPassDirection.hold,
    };
  }

  /// Four-player Hearts configuration with rotating passing and classic lead restrictions.
  factory TrickTakingTitlePreset.hearts({int roundNumber = 1}) {
    const info = GameInfo(
      id: 'hearts',
      name: 'Hearts',
      version: 1,
      minPlayers: 4,
      maxPlayers: 4,
      tags: {'cards', 'trick-taking', 'penalty-scoring'},
    );
    return TrickTakingTitlePreset(
      info: info,
      game: TrickTakingGame(
        gameInfo: info,
        rules: const TrickTakingRules(
          mustFollowSuit: true,
          requireBids: false,
          passCards: 3,
          passDirection: heartsPassDirectionForRound(roundNumber),
          forbidHeartsLeadUntilBroken: true,
          forbidPointCardsOnFirstTrick: true,
          requireTwoOfClubsLead: true,
        ),
      ),
      scoring: const HeartsPenaltyScoring(),
    );
  }
}
