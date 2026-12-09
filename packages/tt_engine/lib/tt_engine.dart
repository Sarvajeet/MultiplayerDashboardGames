/// Shared contracts and primitives for every Tabletop game.
///
/// Game packages depend on this library. The app, networking layer and
/// individual games should not depend on one another.
library tt_engine;

export 'src/game_contract.dart';
export 'src/models.dart';
export 'src/rng.dart';

export 'src/card_primitives.dart';
export 'src/table_session.dart';
export 'src/table_session_snapshot.dart';
export 'src/board_primitives.dart';
