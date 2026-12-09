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

  SeededRng._fromState(this._state);

  /// Restores the exact generator position from a versioned checkpoint.
  factory SeededRng.fromSnapshot(Map<String, Object?> snapshot) {
    if (snapshot['schemaVersion'] != 1 ||
        snapshot['algorithm'] != 'xorshift32') {
      throw const FormatException('Unsupported random generator snapshot.');
    }
    final state = snapshot['state'];
    if (state is! int || state <= 0 || state > 0xffffffff) {
      throw const FormatException('Invalid xorshift32 state.');
    }
    return SeededRng._fromState(state);
  }

  /// JSON-compatible checkpoint. This is deterministic state, not a secret.
  Map<String, Object?> toSnapshot() => {
        'schemaVersion': 1,
        'algorithm': 'xorshift32',
        'state': _state,
      };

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
