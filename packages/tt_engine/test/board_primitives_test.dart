import 'package:test/test.dart';
import 'package:tt_engine/tt_engine.dart';

void main() {
  group('Reusable board primitives', () {
    test('grid updates are immutable and neighbours stay in bounds', () {
      final board = GridBoard<int>(
        rows: 2,
        columns: 3,
        cells: [0, 1, 2, 3, 4, 5],
      );
      final updated = board.withCell(const BoardPoint(1, 1), 99);

      expect(board.cellAt(const BoardPoint(1, 1)), 4);
      expect(updated.cellAt(const BoardPoint(1, 1)), 99);
      expect(
        board.neighboursOf(const BoardPoint(0, 0)).toSet(),
        {const BoardPoint(1, 0), const BoardPoint(0, 1)},
      );
      expect(
        () => board.cellAt(const BoardPoint(3, 0)),
        throwsRangeError,
      );
    });

    test('hex board uses axial neighbours and distance', () {
      final origin = const HexPoint(0, 0);
      final east = const HexPoint(1, 0);
      final board = HexBoard<String>({
        origin: 'centre',
        east: 'east',
        const HexPoint(0, 1): 'south-east',
        const HexPoint(-1, 1): 'south-west',
      });

      expect(origin.distanceTo(east), 1);
      expect(
        board.neighboursOf(origin).toSet(),
        {east, const HexPoint(0, 1), const HexPoint(-1, 1)},
      );
      expect(board.withCell(east, 'new').cellAt(east), 'new');
      expect(board.cellAt(east), 'east');
    });

    test('track supports forward, backward and wraparound movement', () {
      final track = TrackBoard<String>(['a', 'b', 'c', 'd']);

      expect(track.advance(1, 2), 3);
      expect(track.advance(3, 1), 0);
      expect(track.advance(1, -2), 3);
      expect(track.advance(3, 1, wrap: false), isNull);
    });

    test('tokens keep stable identity when moving', () {
      const token = BoardToken<BoardPoint>(
        id: 'red-1',
        owner: 'seat-a',
        kind: 'pawn',
        position: BoardPoint(0, 0),
      );
      final moved = token.moveTo(const BoardPoint(1, 2));

      expect(moved.id, token.id);
      expect(moved.owner, token.owner);
      expect(moved.position, const BoardPoint(1, 2));
      expect(token.position, const BoardPoint(0, 0));
    });
  });

  group('Deterministic dice', () {
    test('same seed produces the same dice roll', () {
      final first = rollDice(rng: SeededRng(123), count: 5, sides: 8);
      final second = rollDice(rng: SeededRng(123), count: 5, sides: 8);

      expect(first.faces, second.faces);
      expect(first.total, second.total);
      expect(first.faces, everyElement(inInclusiveRange(1, 8)));
    });

    test('validates dice counts and side counts', () {
      expect(() => rollDice(rng: SeededRng(1), count: 0), throwsArgumentError);
      expect(() => rollDice(rng: SeededRng(1), sides: 1), throwsArgumentError);
    });
  });
}
