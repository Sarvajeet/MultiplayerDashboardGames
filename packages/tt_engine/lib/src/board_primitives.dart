import 'rng.dart';
import 'models.dart';

/// Row/column coordinate for rectangular boards.
final class BoardPoint {
  const BoardPoint(this.row, this.column);

  final int row;
  final int column;

  @override
  bool operator ==(Object other) =>
      other is BoardPoint &&
      other.row == row &&
      other.column == column;

  @override
  int get hashCode => Object.hash(row, column);
}

/// Immutable rectangular board using row-major cell storage.
final class GridBoard<T> {
  GridBoard({
    required this.rows,
    required this.columns,
    required Iterable<T> cells,
  }) : cells = List.unmodifiable(cells) {
    if (rows < 1 || columns < 1) {
      throw ArgumentError('Grid dimensions must be positive.');
    }
    if (this.cells.length != rows * columns) {
      throw ArgumentError(
        'Expected ${rows * columns} cells, got ${this.cells.length}.',
      );
    }
  }

  final int rows;
  final int columns;
  final List<T> cells;

  bool contains(BoardPoint point) =>
      point.row >= 0 &&
      point.row < rows &&
      point.column >= 0 &&
      point.column < columns;

  T cellAt(BoardPoint point) {
    if (!contains(point)) throw RangeError('Point is outside the grid: $point');
    return cells[point.row * columns + point.column];
  }

  GridBoard<T> withCell(BoardPoint point, T value) {
    if (!contains(point)) throw RangeError('Point is outside the grid: $point');
    final next = List<T>.of(cells);
    next[point.row * columns + point.column] = value;
    return GridBoard<T>(rows: rows, columns: columns, cells: next);
  }

  List<BoardPoint> neighboursOf(BoardPoint point) {
    if (!contains(point)) throw RangeError('Point is outside the grid: $point');
    final candidates = [
      BoardPoint(point.row - 1, point.column),
      BoardPoint(point.row + 1, point.column),
      BoardPoint(point.row, point.column - 1),
      BoardPoint(point.row, point.column + 1),
    ];
    return List.unmodifiable(candidates.where(contains));
  }
}

/// Axial coordinate for a hexagonal board.
final class HexPoint {
  const HexPoint(this.q, this.r);

  final int q;
  final int r;

  int distanceTo(HexPoint other) {
    final dq = (q - other.q).abs();
    final dr = (r - other.r).abs();
    final ds = (q + r - other.q - other.r).abs();
    final largestPair = dq > dr ? dq : dr;
    return largestPair > ds ? largestPair : ds;
  }

  List<HexPoint> get neighbours => const [
        HexPoint(1, 0),
        HexPoint(1, -1),
        HexPoint(0, -1),
        HexPoint(-1, 0),
        HexPoint(-1, 1),
        HexPoint(0, 1),
      ].map((offset) => HexPoint(q + offset.q, r + offset.r)).toList();

  @override
  bool operator ==(Object other) =>
      other is HexPoint && other.q == q && other.r == r;

  @override
  int get hashCode => Object.hash(q, r);
}

/// Sparse immutable hex board. Coordinates absent from [cells] are not tiles.
final class HexBoard<T> {
  HexBoard(Map<HexPoint, T> cells) : cells = Map.unmodifiable(cells) {
    if (this.cells.isEmpty) throw ArgumentError('Hex board cannot be empty.');
  }

  final Map<HexPoint, T> cells;

  bool contains(HexPoint point) => cells.containsKey(point);

  T cellAt(HexPoint point) {
    final value = cells[point];
    if (value == null && !cells.containsKey(point)) {
      throw RangeError('Point is outside the hex board.');
    }
    return value as T;
  }

  HexBoard<T> withCell(HexPoint point, T value) {
    if (!contains(point)) throw RangeError('Point is outside the hex board.');
    return HexBoard<T>({...cells, point: value});
  }

  List<HexPoint> neighboursOf(HexPoint point) {
    if (!contains(point)) throw RangeError('Point is outside the hex board.');
    return List.unmodifiable(point.neighbours.where(contains));
  }
}

/// A reusable linear track, such as a race track or score track.
final class TrackBoard<T> {
  TrackBoard(Iterable<T> spaces) : spaces = List.unmodifiable(spaces) {
    if (this.spaces.isEmpty) throw ArgumentError('Track must contain a space.');
  }

  final List<T> spaces;

  int get length => spaces.length;

  T spaceAt(int index) {
    if (index < 0 || index >= length) {
      throw RangeError.index(index, spaces, 'index');
    }
    return spaces[index];
  }

  /// Returns null when a non-wrapping move would leave the track.
  int? advance(int from, int steps, {bool wrap = true}) {
    if (from < 0 || from >= length) {
      throw RangeError.index(from, spaces, 'from');
    }
    final destination = from + steps;
    if (wrap) return ((destination % length) + length) % length;
    if (destination < 0 || destination >= length) return null;
    return destination;
  }
}

/// Game-agnostic token that can occupy a grid, hex or track position.
final class BoardToken<P> {
  const BoardToken({
    required this.id,
    required this.owner,
    required this.kind,
    required this.position,
  }) : assert(id != '', 'Token id must not be empty.'),
       assert(owner != '', 'Token owner must not be empty.'),
       assert(kind != '', 'Token kind must not be empty.');

  final StableId id;
  final SeatId owner;
  final String kind;
  final P position;

  BoardToken<P> moveTo(P nextPosition) => BoardToken<P>(
        id: id,
        owner: owner,
        kind: kind,
        position: nextPosition,
      );
}

/// One deterministic roll of one or more standard polyhedral dice.
final class DiceRoll {
  DiceRoll(Iterable<int> faces)
      : faces = List.unmodifiable(faces),
        total = faces.fold<int>(0, (sum, face) => sum + face);

  final List<int> faces;
  final int total;
}

DiceRoll rollDice({
  required GameRng rng,
  int count = 1,
  int sides = 6,
}) {
  if (count < 1) throw ArgumentError.value(count, 'count');
  if (sides < 2) throw ArgumentError.value(sides, 'sides');
  return DiceRoll(
    List<int>.generate(count, (_) => rng.nextInt(sides) + 1),
  );
}
