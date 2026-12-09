import 'dart:convert';

import 'package:test/test.dart';
import 'package:tt_engine/tt_engine.dart';
import 'package:tt_shedding/tt_shedding.dart';

void main() {
  test('encodes sequential stages and game events with schema metadata', () {
    final stage = jsonDecode(utf8.decode(
      SheddingWireCodec.encodeStage(const SequentialStage('seat-2')),
    )) as Map<String, dynamic>;
    expect(stage['schema'], SheddingWireCodec.schema);
    expect(stage['kind'], 'stage');
    expect(stage['type'], 'sequential');
    expect(stage['seat'], 'seat-2');

    final event = jsonDecode(utf8.decode(
      SheddingWireCodec.encodeEvent(const GameEvent<Object?>(
        type: 'score',
        payload: {'seat': 'seat-1', 'points': 10},
        audience: PublicAudience(),
      )),
    )) as Map<String, dynamic>;
    expect(event['kind'], 'event');
    expect(event['type'], 'score');
    expect(event['payload'], {'seat': 'seat-1', 'points': 10});
  });

  group('SheddingWireCodec', () {
    test('public view contains counts and table state, never private hands', () {
      final game = SheddingGame.colourClash();
      final state = game.setup(GameConfig(), ['seat-a', 'seat-b', 'seat-c'], SeededRng(2026));
      final publicBytes = SheddingWireCodec.encodePublicView(game.publicView(state));
      final publicJson = utf8.decode(publicBytes);
      final publicData = jsonDecode(publicJson) as Map<String, dynamic>;

      expect(publicData['kind'], 'public');
      expect(publicData['handCounts']['seat-a'], 7);
      expect(publicData.containsKey('hands'), isFalse);
      for (final hand in state.hands.values) {
        for (final card in hand) {
          expect(publicJson, isNot(contains('"id":"${card.id}"')));
        }
      }
      expect(publicData['topCard'], isA<Map<String, dynamic>>());
    });

    test('private view contains only the selected seat hand', () {
      final game = SheddingGame();
      final state = game.setup(GameConfig(), ['seat-a', 'seat-b', 'seat-c'], SeededRng(9));
      final bytes = SheddingWireCodec.encodePrivateView(game.privateView(state, 'seat-b'));
      final data = jsonDecode(utf8.decode(bytes)) as Map<String, dynamic>;

      expect(data['kind'], 'private');
      expect(data['seat'], 'seat-b');
      expect((data['hand'] as List).map((card) => card['id']).toSet(),
          state.hands['seat-b']!.map((card) => card.id).toSet());
      expect(data.containsKey('otherHands'), isFalse);
    });

    test('play, draw and pass actions round-trip through versioned codec', () {
      final actions = <SheddingAction>[
        const PlaySheddingCard('card-42', chosenColor: CardColor.blue),
        const PlaySheddingCard('card-9'),
        const DrawSheddingCard(),
        const PassSheddingTurn(),
      ];

      for (final action in actions) {
        final decoded = SheddingWireCodec.decodeAction( SheddingWireCodec.encodeAction(action));
        expect(decoded.runtimeType, action.runtimeType);
        if (action is PlaySheddingCard) {
          expect((decoded as PlaySheddingCard).cardId, action.cardId);
          expect(decoded.chosenColor, action.chosenColor);
        }
      }
    });

    test('rejects unsupported versions, wrong payload kinds and bad commands', () {
      expect(
        () => SheddingWireCodec.decodeAction(utf8.encode(
          '{"schema":"tabletop.shedding","version":2,"kind":"action","action":"draw"}')),
        throwsFormatException,
      );
      final game = SheddingGame();
      final state = game.setup(GameConfig(), ['a', 'b'], SeededRng(3));
      expect(
        () => SheddingWireCodec.decodeAction(SheddingWireCodec.encodePublicView(game.publicView(state))),
        throwsFormatException,
      );
      expect(
        () => SheddingWireCodec.decodeAction(utf8.encode(
          '{"schema":"tabletop.shedding","version":1,"kind":"action","action":"teleport"}')),
        throwsFormatException,
      );
    });
  });
}
