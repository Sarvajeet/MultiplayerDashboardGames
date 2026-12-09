// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tabletop_flutter/main.dart';
import 'package:tabletop_flutter/shedding_host_runtime.dart';
import 'package:tabletop_flutter/trick_taking_host_runtime.dart';
import 'package:tt_catalogue/tt_catalogue.dart';
import 'package:tt_engine/tt_engine.dart';
import 'package:tt_trick_taking/tt_trick_taking.dart';

void main() {
  test('trick-taking host creates a shared Call Break bidding session', () {
    final entry = GameCatalogue.standard.find('call-break')!;
    final launch = entry.createLaunch(playerCount: 4) as TrickTakingGameLaunch;

    final session = TrickTakingHostRuntime.createSession(
      launch: launch,
      playerCount: 4,
      seed: 17,
      nowEpochMs: 2000,
      sessionId: 'call-break-room',
    );

    expect(session.status, TableSessionStatus.playing);
    expect(session.table.id, 'call-break-room');
    expect(session.state.phase, TrickTakingPhase.bidding);
    expect(session.state.hands.values, everyElement(hasLength(13)));
    expect(session.legalActionsForSeat('seat-1'), hasLength(13));
    expect(session.legalActionsForSeat('seat-2'), isEmpty);
    expect(session.privateViewFor('seat-1').hand, hasLength(13));
  });

  test('trick-taking host creates Hearts card-passing phase on the same engine',
      () {
    final entry = GameCatalogue.standard.find('hearts')!;
    final launch = entry.createLaunch(playerCount: 4) as TrickTakingGameLaunch;

    final session = TrickTakingHostRuntime.createSession(
      launch: launch,
      playerCount: 4,
      seed: 23,
      nowEpochMs: 3000,
      sessionId: 'hearts-room',
    );

    expect(session.state.phase, TrickTakingPhase.passing);
    expect(session.state.hands.values, everyElement(hasLength(13)));
    final actions = session.legalActionsForSeat(session.table.seats.first.id);
    expect(actions, isNotEmpty);
    expect(actions.every((action) => action is SubmitPassCards), isTrue);
    expect(
      (actions.first as SubmitPassCards).cardIds,
      hasLength(3),
    );
  });

  test('host runtime creates a ready authoritative session from a launch', () {
    final entry = GameCatalogue.standard.find('colour-clash')!;
    final launch = entry.createLaunch(playerCount: 4) as SheddingGameLaunch;

    final session = SheddingHostRuntime.createSession(
      launch: launch,
      playerCount: 4,
      seed: 42,
      nowEpochMs: 1000,
      sessionId: 'test-room',
    );

    expect(session.status, TableSessionStatus.playing);
    expect(session.table.id, 'test-room');
    expect(session.table.seats.map((seat) => seat.id),
        ['seat-1', 'seat-2', 'seat-3', 'seat-4']);
    expect(session.table.seats.every((seat) => seat.isReady), isTrue);
    expect(session.publicView.handCounts.values, everyElement(7));
    expect(session.privateViewFor('seat-1').hand, hasLength(7));
    expect(session.legalActionsForSeat('seat-2'), isEmpty);
  });

  test('host runtime enforces the title player-count range', () {
    final entry = GameCatalogue.standard.find('eight-switch')!;
    final launch = entry.createLaunch(playerCount: 2) as SheddingGameLaunch;
    expect(
      () => SheddingHostRuntime.createSession(
        launch: launch,
        playerCount: 1,
        nowEpochMs: 1000,
      ),
      throwsArgumentError,
    );
  });

  testWidgets('lobby renders the shared-table introduction and game shelf',
      (tester) async {
    tester.view.physicalSize = const Size(1200, 1800);
    tester.view.devicePixelRatio = 1;
    await tester.pumpWidget(const TabletopApp());

    expect(find.text('tabletop'), findsOneWidget);
    expect(find.text('The game shelf'), findsOneWidget);
    expect(find.text('PICK A GAME.\nBRING EVERYONE IN.'), findsOneWidget);
  });
}
