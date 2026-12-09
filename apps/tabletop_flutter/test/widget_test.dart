// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tabletop_flutter/main.dart';\nimport 'package:tabletop_flutter/shedding_host_runtime.dart';\nimport 'package:tt_catalogue/tt_catalogue.dart';\nimport 'package:tt_engine/tt_engine.dart';\nimport 'package:tt_shedding/tt_shedding.dart';

void main() {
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
