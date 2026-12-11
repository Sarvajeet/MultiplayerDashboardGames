import 'package:flutter_test/flutter_test.dart';
import 'package:tabletop_flutter/tabletop_pending_action_store.dart';
import 'package:tabletop_flutter/tabletop_checkpoint_protection.dart';

final class _MemoryKeyStore implements TabletopSecureKeyStore {
  final values = <String, String>{};
  @override
  Future<String?> read(String key) async => values[key];
  @override
  Future<void> write(String key, String value) async {
    values[key] = value;
  }
}

void main() {
  test('pending action survives store recreation with the same id and payload',
      () async {
    final keyStore = _MemoryKeyStore();
    final firstStore = TabletopPendingActionStore(keyStore: keyStore);
    final action = TabletopPendingAction(
      gameId: 'hearts',
      sessionId: 'table-7',
      seatId: 'seat-a',
      clientActionId: 'phone-move-42',
      baseVersion: 19,
      encodedAction: [1, 2, 3, 255],
    );

    await firstStore.save(action);
    final recreatedStore = TabletopPendingActionStore(keyStore: keyStore);
    final restored = await recreatedStore.readFor(
      gameId: 'hearts',
      sessionId: 'table-7',
      seatId: 'seat-a',
    );

    expect(restored, isNotNull);
    expect(restored!.clientActionId, action.clientActionId);
    expect(restored.baseVersion, 19);
    expect(restored.encodedAction, [1, 2, 3, 255]);
  });

  test('does not replay a journal belonging to another seat or session',
      () async {
    final keyStore = _MemoryKeyStore();
    final store = TabletopPendingActionStore(keyStore: keyStore);
    await store.save(TabletopPendingAction(
      gameId: 'spades',
      sessionId: 'table-7',
      seatId: 'seat-a',
      clientActionId: 'move-1',
      baseVersion: 2,
      encodedAction: [7],
    ));

    expect(
      await store.readFor(
        gameId: 'spades',
        sessionId: 'table-7',
        seatId: 'seat-b',
      ),
      isNull,
    );
    expect(keyStore.values['tabletop.controller.pending-action.v1'], '');
  });

  test('clears the journal after a matching action result is handled',
      () async {
    final keyStore = _MemoryKeyStore();
    final store = TabletopPendingActionStore(keyStore: keyStore);
    await store.save(TabletopPendingAction(
      gameId: 'call-break',
      sessionId: 'table-9',
      seatId: 'seat-c',
      clientActionId: 'move-9',
      baseVersion: 10,
      encodedAction: [4, 5],
    ));

    await store.clear();

    expect(await store.readFor(
      gameId: 'call-break',
      sessionId: 'table-9',
      seatId: 'seat-c',
    ), isNull);
  });

  test('clears malformed journal data instead of replaying it', () async {
    final keyStore = _MemoryKeyStore()
      ..values['tabletop.controller.pending-action.v1'] = '{broken';
    final store = TabletopPendingActionStore(keyStore: keyStore);

    expect(await store.readFor(
      gameId: 'uno',
      sessionId: 'table',
      seatId: 'seat',
    ), isNull);
    expect(keyStore.values['tabletop.controller.pending-action.v1'], '');
  });
}
