import 'package:test/test.dart';
import 'package:tt_catalogue/tt_catalogue.dart';
import 'package:tt_engine/tt_engine.dart';
import 'package:tt_shedding/tt_shedding.dart';
import 'package:tt_trick_taking/tt_trick_taking.dart';

void main() {
  group('GameCatalogue', () {
    final catalogue = GameCatalogue.standard;

    test('registers built-in titles from shared game families', () {
      expect(
        catalogue.entries.map((entry) => entry.info.id),
        containsAll([
          'colour-clash',
          'eight-switch',
          'call-break',
          'spades',
          'hearts',
        ]),
      );
    });

    test('filters games by family, player count and tags', () {
      final results = catalogue.search(
        playerCount: 4,
        family: GameFamily.trickTaking,
        requiredTags: {'cards', 'trick-taking'},
      );

      expect(results.map((entry) => entry.info.id), ['call-break', 'hearts', 'spades']);
    });

    test('supports text search over title and description', () {
      expect(
        catalogue.search(query: 'hidden bids').single.info.id,
        'call-break',
      );
      expect(
        catalogue.search(query: 'eights').single.info.id,
        'eight-switch',
      );
    });

    test('builds typed shedding launch with default settings', () {
      final launch = catalogue.createLaunch(
        gameId: 'colour-clash',
        playerCount: 4,
      );

      expect(launch, isA<SheddingGameLaunch>());
      final shedding = launch as SheddingGameLaunch;
      expect(shedding.game, isA<SheddingGame>());
      expect(shedding.config.values['cardsPerPlayer'], 7);
    });

    test('applies and validates lobby options', () {
      final launch = catalogue.createLaunch(
        gameId: 'eight-switch',
        playerCount: 4,
        config: GameConfig({'cardsPerPlayer': 6}),
      ) as SheddingGameLaunch;

      expect(launch.game.rules.cardsPerPlayer, 6);
      expect(
        () => catalogue.createLaunch(
          gameId: 'eight-switch',
          playerCount: 4,
          config: GameConfig({'cardsPerPlayer': 7}),
        ),
        throwsArgumentError,
      );
      expect(
        () => catalogue.createLaunch(
          gameId: 'colour-clash',
          playerCount: 4,
          config: GameConfig({'unknownOption': true}),
        ),
        throwsArgumentError,
      );
    });

    test('builds a typed trick-taking launch', () {
      final launch = catalogue.createLaunch(
        gameId: 'hearts',
        playerCount: 4,
      );

      expect(launch, isA<TrickTakingGameLaunch>());
      final trickTaking = launch as TrickTakingGameLaunch;
      expect(trickTaking.preset.info.id, 'hearts');
      expect(trickTaking.game, isA<TrickTakingGame>());
    });

    test('rejects unknown games and invalid player counts', () {
      expect(
        () => catalogue.createLaunch(gameId: 'not-a-game', playerCount: 4),
        throwsArgumentError,
      );
      expect(
        () => catalogue.createLaunch(gameId: 'hearts', playerCount: 3),
        throwsArgumentError,
      );
    });
  });
}
