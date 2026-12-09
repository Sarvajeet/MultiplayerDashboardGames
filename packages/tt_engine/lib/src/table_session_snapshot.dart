import 'models.dart';
import 'table_session.dart';

/// Serialises game-agnostic table metadata for a host checkpoint.
///
/// Game state and random-generator state are stored by
/// [AuthoritativeGameSession], while this codec owns stable lobby/table data.
extension TableSessionSnapshot on TableSession {
  Map<String, Object?> toSnapshot() => {
        'schemaVersion': 1,
        'id': id,
        'gameId': gameId,
        'hostPlayerId': hostPlayerId,
        'config': Map<String, Object?>.from(config.values),
        'seats': seats
            .map((seat) => <String, Object?>{
                  'id': seat.id,
                  'playerId': seat.playerId,
                  'displayName': seat.displayName,
                  'isReady': seat.isReady,
                  'connectionStatus': seat.connectionStatus.name,
                })
            .toList(growable: false),
        'createdAtEpochMs': createdAtEpochMs,
        'updatedAtEpochMs': updatedAtEpochMs,
        'version': version,
        'status': status.name,
      };
}

/// Rebuilds a [TableSession] from a validated versioned checkpoint.
TableSession tableSessionFromSnapshot(Map<String, Object?> snapshot) {
  if (snapshot['schemaVersion'] != 1) {
    throw const FormatException('Unsupported table-session snapshot version.');
  }

  final rawSeats = snapshot['seats'];
  if (rawSeats is! List) {
    throw const FormatException('Table-session seats must be a list.');
  }
  final seats = rawSeats.map((rawSeat) {
    final seat = _snapshotMap(rawSeat, 'seat');
    return SessionSeat(
      id: _snapshotString(seat, 'id'),
      playerId: _snapshotString(seat, 'playerId'),
      displayName: _snapshotString(seat, 'displayName'),
      isReady: _snapshotBool(seat, 'isReady'),
      connectionStatus: _enumValue(
        PlayerConnectionStatus.values,
        _snapshotString(seat, 'connectionStatus'),
        'connection status',
      ),
    );
  }).toList(growable: false);

  final rawConfig = snapshot['config'];
  final config = rawConfig == null
      ? <String, Object?>{}
      : _snapshotMap(rawConfig, 'config');
  return TableSession(
    id: _snapshotString(snapshot, 'id'),
    gameId: _snapshotString(snapshot, 'gameId'),
    hostPlayerId: _snapshotString(snapshot, 'hostPlayerId'),
    config: GameConfig(config),
    seats: seats,
    createdAtEpochMs: _snapshotInt(snapshot, 'createdAtEpochMs'),
    updatedAtEpochMs: _snapshotInt(snapshot, 'updatedAtEpochMs'),
    version: _snapshotInt(snapshot, 'version'),
    status: _enumValue(
      TableSessionStatus.values,
      _snapshotString(snapshot, 'status'),
      'table status',
    ),
  );
}

Map<String, Object?> _snapshotMap(Object? value, String field) {
  if (value is! Map) {
    throw FormatException('Snapshot $field must be an object.');
  }
  final result = <String, Object?>{};
  for (final entry in value.entries) {
    if (entry.key is! String) {
      throw FormatException('Snapshot $field keys must be strings.');
    }
    result[entry.key as String] = entry.value;
  }
  return result;
}

String _snapshotString(Map<String, Object?> value, String field) {
  final result = value[field];
  if (result is! String || result.isEmpty) {
    throw FormatException('Snapshot $field must be a non-empty string.');
  }
  return result;
}

int _snapshotInt(Map<String, Object?> value, String field) {
  final result = value[field];
  if (result is! int || result < 0) {
    throw FormatException('Snapshot $field must be a non-negative integer.');
  }
  return result;
}

bool _snapshotBool(Map<String, Object?> value, String field) {
  final result = value[field];
  if (result is! bool) {
    throw FormatException('Snapshot $field must be a boolean.');
  }
  return result;
}

T _enumValue<T extends Enum>(Iterable<T> values, String name, String field) {
  for (final value in values) {
    if (value.name == name) return value;
  }
  throw FormatException('Snapshot contains an unknown $field: $name.');
}
