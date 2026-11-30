import 'models.dart';
import 'rng.dart';

/// The only contract an individual game or configurable game family needs.
///
/// S = authoritative state; A = player action; PV = public board view;
/// IV = private view for one seat. Keep this package pure Dart: no Flutter,
/// sockets, storage, clocks, or global randomness.
abstract interface class GameDefinition<S, A, PV, IV> {
  GameInfo get info;

  S setup(GameConfig config, List<SeatId> seats, GameRng rng);

  Stage stage(S state);

  List<A> legalActions(S state, SeatId seat);

  Transition<S> apply(S state, SeatId seat, A action, GameRng rng);

  PV publicView(S state);

  IV privateView(S state, SeatId seat);

  Outcome? outcome(S state);
}

/// Optional bot interface. A bot receives only the same private information
/// that would be sent to the corresponding human controller.
abstract interface class GameBot<S, A, PV, IV> {
  A? chooseAction({
    required S state,
    required SeatId seat,
    required PV publicView,
    required IV privateView,
    required List<A> legalActions,
    required GameRng rng,
  });
}
