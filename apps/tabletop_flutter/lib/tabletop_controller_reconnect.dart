import 'dart:async';

import 'tabletop_controller_client.dart';
import 'tabletop_controller_credentials.dart';

typedef TabletopReconnectDelay = Future<void> Function(Duration duration);
typedef TabletopReconnectObserver = void Function(
  int nextAttempt,
  Duration delay,
);

/// Bounded reconnect policy for a previously paired phone controller.
///
/// Transient transport failures are retried with exponential backoff. Pairing
/// failures are terminal because a resume token is one-use and may have been
/// revoked, expired, or consumed by another connection. A rotated token is
/// written to secure storage before the connected client is returned.
final class TabletopControllerReconnectManager {
  TabletopControllerReconnectManager({
    required TabletopControllerCredentialStore credentialStore,
    this.connector,
    this.maxAttempts = 5,
    this.initialDelay = const Duration(milliseconds: 400),
    this.maxDelay = const Duration(seconds: 6),
    TabletopReconnectDelay? delay,
    this.onRetry,
  })  : _credentialStore = credentialStore,
        _delay = delay ?? Future<void>.delayed {
    if (maxAttempts < 1) {
      throw ArgumentError.value(maxAttempts, 'maxAttempts');
    }
    if (initialDelay.isNegative ||
        maxDelay.isNegative ||
        maxDelay < initialDelay) {
      throw ArgumentError('Reconnect delays must be non-negative and ordered.');
    }
  }

  final TabletopControllerCredentialStore _credentialStore;
  final TabletopTransportConnector? connector;
  final int maxAttempts;
  final Duration initialDelay;
  final Duration maxDelay;
  final TabletopReconnectDelay _delay;
  final TabletopReconnectObserver? onRetry;

  /// Loads the saved seat and reconnects, optionally enforcing its game id.
  Future<TabletopControllerClient> reconnectSavedSeat({
    String? expectedGameId,
  }) async {
    final credential = await _credentialStore.read();
    if (credential == null) {
      throw StateError('No saved seat is available on this device.');
    }
    if (expectedGameId != null && credential.gameId != expectedGameId) {
      throw StateError(
        'The saved seat belongs to ${credential.gameId}, not $expectedGameId.',
      );
    }
    return reconnect(credential);
  }

  /// Reconnects to the exact saved session and seat.
  Future<TabletopControllerClient> reconnect(
    TabletopControllerCredential credential,
  ) async {
    Object? lastError;
    for (var attempt = 1; attempt <= maxAttempts; attempt++) {
      TabletopControllerClient? client;
      try {
        client = await TabletopControllerClient.connectWithResume(
          credential: credential,
          connector: connector,
        );
        final rotated = TabletopControllerCredential.fromWelcome(
          hostUri: credential.hostUri,
          certificateSha256: credential.certificateSha256,
          gameId: credential.gameId,
          welcome: client.welcome,
        );
        try {
          await _credentialStore.save(rotated);
        } catch (error) {
          await client.close();
          // The host has consumed the old token. Never retry it after a local
          // persistence failure, or the client could lock itself out.
          throw StateError(
            'Reconnected, but could not securely save the rotated seat token: $error',
          );
        }
        return client;
      } on TabletopControllerPairingException catch (error) {
        if (error.requiresNewInvite) {
          await _credentialStore.clear();
        }
        rethrow;
      } catch (error) {
        lastError = error;
        if (attempt == maxAttempts || !_isRetryable(error)) rethrow;
        final wait = _backoff(attempt);
        onRetry?.call(attempt + 1, wait);
        await _delay(wait);
      }
    }
    throw StateError('Reconnect attempts exhausted: $lastError');
  }

  bool _isRetryable(Object error) =>
      error is! ArgumentError &&
      error is! FormatException &&
      error is! TabletopControllerPairingException &&
      error is! StateError;

  Duration _backoff(int failedAttempt) {
    var milliseconds = initialDelay.inMilliseconds;
    for (var index = 1; index < failedAttempt; index++) {
      milliseconds = (milliseconds * 2).clamp(0, maxDelay.inMilliseconds).toInt();
    }
    return Duration(
      milliseconds: milliseconds.clamp(0, maxDelay.inMilliseconds).toInt(),
    );
  }
}
