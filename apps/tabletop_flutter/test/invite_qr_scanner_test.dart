import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:tabletop_flutter/invite_qr_scanner.dart';

void main() {
  String validPayload({
    String hostUri = 'wss://192.168.1.20:44321/ws',
    String fingerprint = 'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa'
        'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa',
    String? secret,
  }) =>
      jsonEncode({
        'ticketId': 'ticket-123',
        'secret': secret ?? base64Url.encode(List<int>.filled(32, 7)),
        'hostUri': hostUri,
        'certificateSha256': fingerprint,
      });

  test('parses a secure seat invite and normalizes its certificate pin', () {
    final invite = TabletopInviteQrPayload.parse(validPayload(
      fingerprint: 'AA:AA:AA:AA:AA:AA:AA:AA:AA:AA:AA:AA:AA:AA:AA:AA:'
          'AA:AA:AA:AA:AA:AA:AA:AA:AA:AA:AA:AA:AA:AA:AA:AA',
    ));

    expect(invite.ticketId, 'ticket-123');
    expect(invite.hostUri.toString(), 'wss://192.168.1.20:44321/ws');
    expect(invite.certificateSha256, 'a' * 64);
    expect(
      base64Url.decode(base64Url.normalize(invite.secret)),
      List<int>.filled(32, 7),
    );
  });

  test('rejects an insecure host URL', () {
    expect(
      () => TabletopInviteQrPayload.parse(
        validPayload(hostUri: 'ws://192.168.1.20:44321/ws'),
      ),
      throwsFormatException,
    );
  });

  test('rejects a malformed certificate pin', () {
    expect(
      () => TabletopInviteQrPayload.parse(validPayload(fingerprint: '1234')),
      throwsFormatException,
    );
  });

  test('rejects an invite secret with the wrong length', () {
    expect(
      () => TabletopInviteQrPayload.parse(
        validPayload(secret: base64Url.encode([1, 2, 3])),
      ),
      throwsFormatException,
    );
  });
}
