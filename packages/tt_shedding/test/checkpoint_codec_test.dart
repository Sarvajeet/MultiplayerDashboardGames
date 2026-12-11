import 'package:test/test.dart';
import 'package:tt_shedding/tt_shedding.dart';

void main() {
  group('SheddingCheckpointCodec', () {
    final seats = ['red-seat', 'blue-seat'];
    final redFive = SheddingCard(
      id: 'red-five',
      color: CardColor.red,
      kind: CardKind.number,
      number: 5,
    );
    final wild = SheddingCard(id: 'wild', kind: CardKind.wild);

    test('round-trips all private hands, piles and turn state', () {
      final state = SheddingState(
        seats: seats,
        hands: {
          'red-seat': [redFive],
          'blue-seat': [wild],
        },
        drawPile: [
          SheddingCard(
            id: 'blue-two',
            color: CardColor.blue,
            kind: CardKind.number,
            number: 2,
          ),
        ],
        discardPile: [
          SheddingCard(
            id: 'green-seven',
            color: CardColor.green,
            kind: CardKind.number,
            number: 7,
          ),
        ],
        currentPlayerIndex: 1,
        direction: -1,
        activeColor: CardColor.yellow,
        pendingDraw: 2,
        hasDrawnThisTurn: true,
      );

      final restored = SheddingCheckpointCodec.decodeState(
        SheddingCheckpointCodec.encodeState(state),
      );

      expect(
        SheddingCheckpointCodec.encodeState(restored),
        SheddingCheckpointCodec.encodeState(state),
      );
      expect(restored.hands['blue-seat']!.single.isWild, isTrue);
      expect(restored.direction, -1);
      expect(restored.pendingDraw, 2);
      expect(restored.currentSeat, 'blue-seat');
    });

    test('round-trips a completed game winner', () {
      final state = SheddingState(
        seats: seats,
        hands: {
          'red-seat': const [],
          'blue-seat': [wild],
        },
        drawPile: const [],
        discardPile: [redFive],
        currentPlayerIndex: 0,
        direction: 1,
        activeColor: CardColor.red,
        pendingDraw: 0,
        hasDrawnThisTurn: false,
        winner: 'red-seat',
      );

      final restored = SheddingCheckpointCodec.decodeState(
        SheddingCheckpointCodec.encodeState(state),
      );

      expect(restored.winner, 'red-seat');
      expect(restored.hands['red-seat'], isEmpty);
    });

    test('rejects unsupported versions, duplicate cards and invalid direction',
        () {
      expect(
        () => SheddingCheckpointCodec.decodeState({
          'schema': SheddingCheckpointCodec.schema,
          'version': 9,
        }),
        throwsFormatException,
      );

      final duplicateCard = {
        'id': 'same',
        'kind': 'number',
        'color': 'red',
        'number': 1,
      };
      final base = {
        'schema': SheddingCheckpointCodec.schema,
        'version': SheddingCheckpointCodec.schemaVersion,
        'seats': seats,
        'hands': {
          'red-seat': [duplicateCard],
          'blue-seat': [duplicateCard],
        },
        'drawPile': const [],
        'discardPile': [
          {'id': 'top', 'kind': 'number', 'color': 'blue', 'number': 3},
        ],
        'currentPlayerIndex': 0,
        'direction': 1,
        'activeColor': 'blue',
        'pendingDraw': 0,
        'hasDrawnThisTurn': false,
        'winner': null,
      };
      expect(
        () => SheddingCheckpointCodec.decodeState(base),
        throwsFormatException,
      );
      expect(
        () => SheddingCheckpointCodec.decodeState({
          ...base,
          'hands': {'red-seat': [], 'blue-seat': []},
          'direction': 0,
        }),
        throwsFormatException,
      );
    });
  });
}
