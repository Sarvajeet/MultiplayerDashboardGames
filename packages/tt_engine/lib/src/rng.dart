/// Deterministic random source used by game setup and state transitions.
///
/// The host must seed this from a cryptographically secure source. Never seed
/// it from wall-clock time inside a game. Keeping randomness explicit makes
/// simulations and replays reproducible.
abstract interface class GameRng {
  int nextInt(int max);

  double nextDouble();

  GameRng split();
}

/// Small deterministic 32-bit generator with stable cross-platform behaviour.
///
/// This is intended for reproducible game randomness, not cryptography.
final class SeededRng implements GameRng {
  SeededRng(int seed) : _state = seed & 0xffffffff {
    if (_state == 0) _state = 0x6d2b79f5;
  }

  int _state;

  int _nextUint32() {
    var x = _state;
    x ^= (x << 13) & 0xffffffff;
    x ^= x >> 17;
    x ^= (x << 5) & 0xffffffff;
    _state = x & 0xffffffff;
    return _state;
  }

  @override
  int nextInt(int max) {
    if (max <= 0 || max > 0x100000000) {
      throw ArgumentError.value(max, 'max', 'Must be between 1 and 2^32.');
    }
    // Rejection sampling avoids modulo bias.
    final limit = 0x100000000 - (0x100000000 % max);
    var value = _nextUint32();
    while (value >= limit) {
      value = _nextUint32();
    }
    return value % max;
  }

  @override
  double nextDouble() => _nextUint32() / 0x100000000;

  @override
  GameRng split() => SeededRng(_nextUint32());
}
