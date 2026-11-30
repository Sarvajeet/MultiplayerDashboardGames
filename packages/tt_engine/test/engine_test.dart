import 'package:test/test.dart';
import 'package:tt_engine/tt_engine.dart';

void main() {
  group('SeededRng', () {
    test('same seed produces the same sequence', () {
      final a = SeededRng(123456);
      final b = SeededRng(123456);

      for (var i = 0; i < 100; i++) {
        expect(a.nextInt(100000), b.nextInt(100000));
      }
    });

    test('nextInt stays inside the requested range', () {
      final rng = SeededRng(42);

      for (var i = 0; i < 1000; i++) {
        final value = rng.nextInt(7);
        expect(value, inInclusiveRange(0, 6));
      }
    });

    test('split creates a deterministic independent stream', () {
      final a = SeededRng(99);
      final b = SeededRng(99);

      final childA = a.split();
      final childB = b.split();

      for (var i = 0; i < 20; i++) {
        expect(childA.nextInt(1000), childB.nextInt(1000));
      }
    });

    test('rejects invalid bounds', () {
      final rng = SeededRng(1);
      expect(() => rng.nextInt(0), throwsArgumentError);
      expect(() => rng.nextInt(0x100000001), throwsArgumentError);
    });
  });

  test('reaction window validates its time range', () {
    expect(
      () => ReactionWindowStage(
        eligibleSeats: const ['a', 'b'],
        opensAtEpochMs: 20,
        closesAtEpochMs: 10,
      ),
      throwsArgumentError,
    );
  });

  test('audience seat sets cannot be mutated by the caller', () {
    final source = <SeatId>{'seat-a'};
    final audience = SeatsAudience(source);
    source.add('seat-b');

    expect(audience.seats, {'seat-a'});
  });
}
