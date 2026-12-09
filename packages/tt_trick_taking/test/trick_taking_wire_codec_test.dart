import 'dart:convert';

import 'package:test/test.dart';
import 'package:tt_engine/tt_engine.dart';
import 'package:tt_trick_taking/tt_trick_taking.dart';

void main() {
  group('TrickTakingWireCodec', () {
    test('public view omits every private hand while private view is seat-only',
        () {
      final game = TrickTakingGame();
      const seats = ['north', 'east', 'south', 'west'];
      final state = game.setup(GameConfig(), seats, SeededRng(91));
      final publicData = jsonDecode(utf8.decode(
        TrickTakingWireCodec.encodePublicView(game.publicView(state)),
      )) as Map<String, dynamic>;
      final privateData = jsonDecode(utf8.decode(
        TrickTakingWireCodec.encodePrivateView(
          game.privateView(state, 'north'),
        ),
      )) as Map<String, dynamic>;

      expect(publicData['schema'], TrickTakingWireCodec.schema);
      expect(publicData['kind'], 'public');
      expect(publicData['handCounts'], {
        for (final seat in seats) seat: 13,
      });
      expect(publicData.containsKey('hands'), isFalse);
      expect(publicData.containsKey('hand'), isFalse);
      expect(privateData['kind'], 'private');
      expect(privateData['seat'], 'north');
      expect(privateData['hand'], hasLength(13));
      expect(
        (privateData['hand'] as List).map((card) => card['id']).toSet(),
        hasLength(13),
      );
    });

    test('bid, pass and play actions round-trip', () {
      final actions = <TrickTakingAction>[
        const PlaceTrickBid(4),
        SubmitPassCards(['hearts-two', 'spades-queen', 'clubs-ace']),
        const PlayTrickCard('diamonds-ace'),
      ];

      for (final action in actions) {
        final decoded = TrickTakingWireCodec.decodeAction(
          TrickTakingWireCodec.encodeAction(action),
        );
        expect(decoded.runtimeType, action.runtimeType);
        if (action is PlaceTrickBid) {
          expect((decoded as PlaceTrickBid).tricks, action.tricks);
        } else if (action is SubmitPassCards) {
          expect((decoded as SubmitPassCards).cardIds, action.cardIds);
        } else if (action is PlayTrickCard) {
          expect((decoded as PlayTrickCard).cardId, action.cardId);
        }
      }
    });

    test('encodes stage and event with schema metadata', () {
      final stage = jsonDecode(utf8.decode(
        TrickTakingWireCodec.encodeStage(
          const SequentialStage('seat-east'),
        ),
      )) as Map<String, dynamic>;
      expect(stage['schema'], TrickTakingWireCodec.schema);
      expect(stage['kind'], 'stage');
      expect(stage['type'], 'sequential');
      expect(stage['seat'], 'seat-east');

      final event = jsonDecode(utf8.decode(
        TrickTakingWireCodec.encodeEvent(const GameEvent<Object?>(
          type: 'trick-card-played',
          payload: {'seat': 'east', 'rank': 14},
          audience: PublicAudience(),
        )),
      )) as Map<String, dynamic>;
      expect(event['kind'], 'event');
      expect(event['type'], 'trick-card-played');
      expect(event['payload'], {'seat': 'east', 'rank': 14});
    });

    test('rejects malformed schema, unknown actions and duplicate pass ids',
        () {
      final wrongVersion = utf8.encode(jsonEncode({
        'schema': TrickTakingWireCodec.schema,
        'version': 99,
        'kind': 'action',
        'action': 'play',
        'cardId': 'card-1',
      }));
      expect(
        () => TrickTakingWireCodec.decodeAction(wrongVersion),
        throwsFormatException,
      );

      final unknown = utf8.encode(jsonEncode({
        'schema': TrickTakingWireCodec.schema,
        'version': TrickTakingWireCodec.schemaVersion,
        'kind': 'action',
        'action': 'teleport',
      }));
      expect(
        () => TrickTakingWireCodec.decodeAction(unknown),
        throwsFormatException,
      );

      final duplicatePass = utf8.encode(jsonEncode({
        'schema': TrickTakingWireCodec.schema,
        'version': TrickTakingWireCodec.schemaVersion,
        'kind': 'action',
        'action': 'pass',
        'cardIds': ['same', 'same'],
      }));
      expect(
        () => TrickTakingWireCodec.decodeAction(duplicatePass),
        throwsFormatException,
      );
    });
  });
}
