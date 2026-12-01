import 'package:tt_engine/tt_engine.dart';
import 'package:tt_shedding/tt_shedding.dart';
import 'package:tt_trick_taking/tt_trick_taking.dart';

/// Broad family classification used by the lobby for filters and presentation.
enum GameFamily { shedding, trickTaking }

/// Supported setting value types. These describe lobby controls, not UI widgets.
enum GameOptionKind { integer, boolean, choice }

/// A single validated setting exposed by a catalogue entry.
final class GameOptionDefinition {
  GameOptionDefinition.integer({
    required this.key,
    required this.label,
    required this.defaultValue,
    required this.minimum,
    required this.maximum,
  })  : kind = GameOptionKind.integer,
        choices = const [];

  GameOptionDefinition.boolean({
    required this.key,
    required this.label,
    required this.defaultValue,
  })  : kind = GameOptionKind.boolean,
        minimum = null,
        maximum = null,
        choices = const [];

  GameOptionDefinition.choice({
    required this.key,
    required this.label,
    required this.defaultValue,
    required List<String> choices,
  })  : kind = GameOptionKind.choice,
        minimum = null,
        maximum = null,
        choices = List.unmodifiable(choices) {
    if (choices.isEmpty || !choices.contains(defaultValue)) {
      throw ArgumentError('A choice option must include its default value.');
    }
  }

  final String key;
  final String label;
  final GameOptionKind kind;
  final Object defaultValue;
  final int? minimum;
  final int? maximum;
  final List<String> choices;

  Object validate(Object? value) {
    final candidate = value ?? defaultValue;
    switch (kind) {
      case GameOptionKind.integer:
        if (candidate is! int ||
            candidate < minimum! ||
            candidate > maximum!) {
          throw ArgumentError.value(
            candidate,
            key,
            'Must be an integer between $minimum and $maximum.',
          );
        }
        break;
      case GameOptionKind.boolean:
        if (candidate is! bool) {
          throw ArgumentError.value(candidate, key, 'Must be true or false.');
        }
        break;
      case GameOptionKind.choice:
        if (candidate is! String || !choices.contains(candidate)) {
          throw ArgumentError.value(candidate, key, 'Choose a supported value.');
        }
        break;
    }
    return candidate;
  }
}

/// Normalised options and the game definition selected by the lobby.
sealed class GameLaunch {
  const GameLaunch({required this.info, required this.config});

  final GameInfo info;
  final GameConfig config;
}

/// A shedding title backed by the shared shedding-family engine.
final class SheddingGameLaunch extends GameLaunch {
  const SheddingGameLaunch({
    required super.info,
    required super.config,
    required this.game,
  });

  final SheddingGame game;
}

/// A trick-taking title backed by the shared trick-taking-family engine.
final class TrickTakingGameLaunch extends GameLaunch {
  const TrickTakingGameLaunch({
    required super.info,
    required super.config,
    required this.preset,
  });

  final TrickTakingTitlePreset preset;

  TrickTakingGame get game => preset.game;
  TrickScoringStrategy get scoring => preset.scoring;
}

/// Catalogue metadata plus a typed family factory.
final class GameCatalogEntry {
  GameCatalogEntry({
    required this.info,
    required this.family,
    required this.description,
    required List<GameOptionDefinition> options,
    required GameLaunch Function(GameConfig config) create,
  })  : options = List.unmodifiable(options),
        _create = create {
    final keys = this.options.map((option) => option.key).toSet();
    if (keys.length != this.options.length ||
        this.options.any((option) => option.key.trim().isEmpty)) {
      throw ArgumentError('Game option keys must be unique and non-empty.');
    }
  }

  final GameInfo info;
  final GameFamily family;
  final String description;
  final List<GameOptionDefinition> options;
  final GameLaunch Function(GameConfig config) _create;

  /// Applies defaults, rejects unknown settings, and validates player count.
  GameLaunch createLaunch({
    required int playerCount,
    GameConfig? config,
  }) {
    config ??= GameConfig();
    if (playerCount < info.minPlayers || playerCount > info.maxPlayers) {
      throw ArgumentError(
        '${info.name} supports ${info.minPlayers} to ${info.maxPlayers} players.',
      );
    }

    final knownKeys = options.map((option) => option.key).toSet();
    final unknownKeys = config.values.keys.toSet().difference(knownKeys);
    if (unknownKeys.isNotEmpty) {
      throw ArgumentError('Unknown game options: ${unknownKeys.join(', ')}');
    }

    final normalised = <String, Object>{
      for (final option in options)
        option.key: option.validate(config.values[option.key]),
    };
    return _create(GameConfig(normalised));
  }
}

/// Read-only game directory used by the lobby and game-selection screens.
///
/// New titles should be added here by composing a family engine, not by
/// introducing another game runtime.
final class GameCatalogue {
  GameCatalogue._();

  static final GameCatalogue standard = GameCatalogue._()
    .._registerBuiltIns();

  final Map<String, GameCatalogEntry> _entries = {};

  List<GameCatalogEntry> get entries =>
      List.unmodifiable(_entries.values.toList()
        ..sort((a, b) => a.info.name.compareTo(b.info.name)));

  GameCatalogEntry? find(String gameId) => _entries[gameId];

  List<GameCatalogEntry> search({
    String query = '',
    int? playerCount,
    GameFamily? family,
    Set<String> requiredTags = const {},
  }) {
    final needle = query.trim().toLowerCase();
    return entries.where((entry) {
      final matchesQuery = needle.isEmpty ||
          entry.info.name.toLowerCase().contains(needle) ||
          entry.description.toLowerCase().contains(needle) ||
          entry.info.tags.any((tag) => tag.toLowerCase().contains(needle));
      final matchesPlayers = playerCount == null ||
          (playerCount >= entry.info.minPlayers &&
              playerCount <= entry.info.maxPlayers);
      final matchesFamily = family == null || entry.family == family;
      final matchesTags = entry.info.tags.containsAll(requiredTags);
      return matchesQuery && matchesPlayers && matchesFamily && matchesTags;
    }).toList(growable: false);
  }

  GameLaunch createLaunch({
    required String gameId,
    required int playerCount,
    GameConfig? config,
  }) {
    final entry = _entries[gameId];
    if (entry == null) throw ArgumentError.value(gameId, 'gameId', 'Unknown game.');
    return entry.createLaunch(playerCount: playerCount, config: config ?? GameConfig());
  }

  void _register(GameCatalogEntry entry) {
    if (_entries.containsKey(entry.info.id)) {
      throw StateError('Duplicate game id: ${entry.info.id}');
    }
    _entries[entry.info.id] = entry;
  }

  void _registerBuiltIns() {
    _register(GameCatalogEntry(
      info: SheddingGame.colourClash().info,
      family: GameFamily.shedding,
      description: 'A fast colour-and-action shedding card game.',
      options: [
        GameOptionDefinition.integer(
          key: 'cardsPerPlayer',
          label: 'Starting hand size',
          defaultValue: 7,
          minimum: 3,
          maximum: 13,
        ),
      ],
      create: (config) => SheddingGameLaunch(
        info: SheddingGame.colourClash().info,
        config: config,
        game: SheddingGame.colourClash(
          rules: SheddingRules(
            cardsPerPlayer: config.value<int>('cardsPerPlayer', fallback: 7),
          ),
        ),
      ),
    ));

    _register(GameCatalogEntry(
      info: SheddingGame.eightSwitch().info,
      family: GameFamily.shedding,
      description: 'A classic 52-card shedding game where eights change suit.',
      options: [
        GameOptionDefinition.integer(
          key: 'cardsPerPlayer',
          label: 'Starting hand size',
          defaultValue: 5,
          minimum: 3,
          maximum: 6,
        ),
      ],
      create: (config) => SheddingGameLaunch(
        info: SheddingGame.eightSwitch().info,
        config: config,
        game: SheddingGame.eightSwitch(
          rules: SheddingRules(
            cardsPerPlayer: config.value<int>('cardsPerPlayer', fallback: 5),
          ),
        ),
      ),
    ));

    _register(_trickEntry(
      TrickTakingTitlePreset.callBreak(),
      'Four-player contract trick-taking with hidden bids.',
    ));
    _register(_trickEntry(
      TrickTakingTitlePreset.spades(),
      'Four-player Spades with public bids and accumulating bags.',
    ));
    _register(_trickEntry(
      TrickTakingTitlePreset.hearts(),
      'Four-player penalty trick-taking with passing and broken-Hearts rules.',
    ));
  }

  GameCatalogEntry _trickEntry(
    TrickTakingTitlePreset preset,
    String description,
  ) =>
      GameCatalogEntry(
        info: preset.info,
        family: GameFamily.trickTaking,
        description: description,
        options: const [],
        create: (config) => TrickTakingGameLaunch(
          info: preset.info,
          config: config,
          preset: preset,
        ),
      );
}
