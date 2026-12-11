import 'dart:convert';
import 'dart:typed_data';

import 'tabletop_checkpoint_protection.dart';

/// One unacknowledged controller move, persisted before it is sent.
final class TabletopPendingAction {
  TabletopPendingAction({
    required this.gameId,
    required this.sessionId,
    required this.seatId,
    required this.clientActionId,
    required this.baseVersion,
    required List<int> encodedAction,
  }) : encodedAction = Uint8List.fromList(encodedAction) {
    if (gameId.isEmpty ||
        sessionId.isEmpty ||
        seatId.isEmpty ||
        clientActionId.isEmpty ||
        baseVersion < 0 ||
        this.encodedAction.isEmpty ||
        this.encodedAction.length > 65536) {
      throw ArgumentError('Invalid pending controller action.');
    }
  }

  final String gameId;
  final String sessionId;
  final String seatId;
  final String clientActionId;
  final int baseVersion;
  final Uint8List encodedAction;

  Map<String, Object?> toJson() => {
        'version': 1,
        'gameId': gameId,
        'sessionId': sessionId,
        'seatId': seatId,
        'clientActionId': clientActionId,
        'baseVersion': baseVersion,
        'encodedAction': base64Url.encode(encodedAction).replaceAll('=', ''),
      };

  factory TabletopPendingAction.fromJson(Map<String, Object?> json) {
    if (json['version'] != 1 ||
        json['gameId'] is! String ||
        json['sessionId'] is! String ||
        json['seatId'] is! String ||
        json['clientActionId'] is! String ||
        json['baseVersion'] is! int ||
        json['encodedAction'] is! String) {
      throw const FormatException('Stored pending action is invalid.');
    }
    try {
      return TabletopPendingAction(
        gameId: json['gameId']! as String,
        sessionId: json['sessionId']! as String,
        seatId: json['seatId']! as String,
        clientActionId: json['clientActionId']! as String,
        baseVersion: json['baseVersion']! as int,
        encodedAction: base64Url.decode(
          base64Url.normalize(json['encodedAction']! as String),
        ),
      );
    } on ArgumentError {
      throw const FormatException('Stored pending action values are invalid.');
    }
  }

  bool belongsTo({
    required String gameId,
    required String sessionId,
    required String seatId,
  }) =>
      this.gameId == gameId &&
      this.sessionId == sessionId &&
      this.seatId == seatId;
}

/// Securely journals the single in-flight action for this phone controller.
final class TabletopPendingActionStore {
  TabletopPendingActionStore({
    required TabletopSecureKeyStore keyStore,
    this.storageKey = 'tabletop.controller.pending-action.v1',
  }) : _keyStore = keyStore;

  final TabletopSecureKeyStore _keyStore;
  final String storageKey;

  Future<void> save(TabletopPendingAction action) =>
      _keyStore.write(storageKey, jsonEncode(action.toJson()));

  /// Returns null for another seat and clears malformed or stale journal data.
  Future<TabletopPendingAction?> readFor({
    required String gameId,
    required String sessionId,
    required String seatId,
  }) async {
    final raw = await _keyStore.read(storageKey);
    if (raw == null || raw.isEmpty) return null;
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map) throw const FormatException();
      final action = TabletopPendingAction.fromJson(
        Map<String, Object?>.from(decoded),
      );
      if (!action.belongsTo(
        gameId: gameId,
        sessionId: sessionId,
        seatId: seatId,
      )) {
        await clear();
        return null;
      }
      return action;
    } on FormatException {
      await clear();
      return null;
    } on ArgumentError {
      await clear();
      return null;
    }
  }

  Future<void> clear() => _keyStore.write(storageKey, '');
}
