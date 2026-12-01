import 'package:test/test.dart';
import 'package:tt_trick_taking/tt_trick_taking.dart';

void main() {
  test('partnership Spades preset composes the shared trick engine and strategy', () {
    final preset = TrickTakingTitlePreset.spadesPartnership(
      teams: const {
        'north': 'north-south',
        'south': 'north-south',
        'east': 'east-west',
        'west': 'east-west',
      },
    );

    expect(preset.info.id, 'spades-partnership');
    expect(preset.game.rules.trumpSuit, CardSuit.spades);
    expect(preset.game.rules.minimumBid, 0);
    expect(preset.scoring, isA<SpadesPartnershipScoring>());
  });
}
