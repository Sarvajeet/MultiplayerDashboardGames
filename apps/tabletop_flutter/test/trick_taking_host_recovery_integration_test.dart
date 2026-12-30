import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tt_catalogue/tt_catalogue.dart';
import 'package:tt_protocol/tt_protocol.dart';
import 'package:tt_transport/tt_transport.dart';
import 'package:tt_trick_taking/tt_trick_taking.dart';

import 'package:tabletop_flutter/tabletop_checkpoint_protection.dart';
import 'package:tabletop_flutter/tabletop_host_identity_store.dart';
import 'package:tabletop_flutter/tabletop_host_security.dart';
import 'package:tabletop_flutter/trick_taking_host_runtime.dart';

final class _MemorySecureStore implements TabletopSecureKeyStore {
  final Map<String, String> values = {};

  @override
  Future<String?> read(String key) async => values[key];

  @override
  Future<void> write(String key, String value) async {
    values[key] = value;
  }
}

void main() {
  late String certificatePem;
  late String privateKeyPem;

  setUpAll(() async {
    certificatePem = await File(
      '../../packages/tt_protocol/test/fixtures/localhost-cert.pem',
    ).readAsString();
    privateKeyPem = await File(
      '../../packages/tt_protocol/test/fixtures/localhost-key.pem',
    ).readAsString();
  });

  test(
    'restores a hosted trick-taking table and replays an acknowledged move once',
    () async {
      final secureStore = _MemorySecureStore();
      final identityStore = TabletopHostIdentityStore(
        secureStore: secureStore,
      );
      await identityStore.save(
        certificatePem: certificatePem,
        privateKeyPem: privateKeyPem,
      );
      final identity = await identityStore.load();
      final fingerprint = identity!.certificateSha256;
      final launch = GameCatalogue.standard.createLaunch(
        gameId: 'hearts',
        playerCount: 4,
      ) as TrickTakingGameLaunch;

      final firstRuntime = await TrickTakingHostRuntime.start(
        launch: launch,
        playerCount: 4,
        securityContext: TabletopHostSecurity.securityContextFromPem(
          certificatePem: identity.certificatePem,
          privateKeyPem: identity.privateKeyPem,
        ),
        certificateSha256: fingerprint,
        advertisedHost: 'localhost',
        bindAddress: InternetAddress.loopbackIPv4,
        path: '/hearts/socket',
        seed: 42,
      );

      final invite = firstRuntime.createSeatInvites().first;
      final invitePayload = jsonDecode(invite.payload) as Map<String, dynamic>;
      final uri = firstRuntime.hostUri;
      bool validator(X509Certificate certificate) =>
          sha256.convert(certificate.der).toString() == fingerprint;
      final firstTransport = await WebSocketClient.connect(
        uri,
        certificateValidator: validator,
      );
      final firstPeer = ProtocolPeer(firstTransport);
      final firstIncoming = StreamIterator<Envelope>(firstPeer.messages);

      TrickTakingHostRuntime? restoredRuntime;
      ProtocolPeer? resumedPeer;
      StreamIterator<Envelope>? resumedIncoming;
      try {
        expect(firstTransport.isSecure, isTrue);
        expect(await firstIncoming.moveNext(), isTrue);
        final challenge = firstIncoming.current.body as Challenge;
        final ticketId = invitePayload['ticketId'] as String;
        final secret = base64Url.decode(
          base64Url.normalize(invitePayload['secret'] as String),
        );
        await firstPeer.send(Envelope(
          protocolMajor: 1,
          sequence: 1,
          acknowledgement: firstIncoming.current.sequence,
          body: Hello(
            clientVersion: '0.1.0',
            minProtocolMajor: 1,
            maxProtocolMajor: 1,
            pairingTicketId: ticketId,
            challengeId: challenge.challengeId,
            pairingProof: PairingAuthority.createProofFromQrPayload(
              ticketId: ticketId,
              secret: secret,
              challenge: challenge,
              protocolMajor: 1,
            ),
          ),
        ));

        expect(await firstIncoming.moveNext(), isTrue);
        final firstWelcome = firstIncoming.current.body as Welcome;
        expect(await firstIncoming.moveNext(), isTrue);
        final beforeMove = firstIncoming.current.body as Snapshot;
        expect(beforeMove.privateView, isNotEmpty);
        expect(beforeMove.legalActions, isNotEmpty);

        // Hearts opens in its simultaneous pass phase. Use an actual legal
        // encoded command from the authenticated controller snapshot.
        final actionBytes = List<int>.from(beforeMove.legalActions.first);
        const actionId = 'hearts-pass-before-host-restart';
        final request = ActionRequest(
          clientActionId: actionId,
          baseVersion: beforeMove.stateVersion,
          action: actionBytes,
        );
        await firstPeer.send(Envelope(
          protocolMajor: 1,
          sequence: 2,
          acknowledgement: firstIncoming.current.sequence,
          body: request,
        ));

        expect(await firstIncoming.moveNext(), isTrue);
        final firstReceipt = firstIncoming.current.body as ActionResult;
        expect(firstReceipt.clientActionId, actionId);
        expect(firstReceipt.accepted, isTrue);
        final checkpoint = firstRuntime.createCheckpoint();

        await firstIncoming.cancel();
        await firstPeer.close();
        await firstRuntime.close();

        // A new store instance models a fresh app process. The saved pin is
        // checked before the restored TLS identity is used to bind the host.
        final restoredIdentity = await TabletopHostIdentityStore(
          secureStore: secureStore,
        ).loadForFingerprint(
          expectedCertificateSha256: fingerprint,
        );
        expect(restoredIdentity, isNotNull);
        restoredRuntime = await TrickTakingHostRuntime.restoreFromCheckpoint(
          launch: launch,
          snapshot: checkpoint,
          securityContext: TabletopHostSecurity.securityContextFromPem(
            certificatePem: restoredIdentity!.certificatePem,
            privateKeyPem: restoredIdentity.privateKeyPem,
          ),
          certificateSha256: restoredIdentity.certificateSha256,
          advertisedHost: 'localhost',
          nowEpochMs: DateTime.now().millisecondsSinceEpoch,
          bindAddress: InternetAddress.loopbackIPv4,
        );
        expect(restoredRuntime.hostUri.port, uri.port);
        expect(restoredRuntime.hostUri.path, uri.path);
        expect(restoredRuntime.host.isSecure, isTrue);
        expect(restoredRuntime.session.stateVersion, firstReceipt.stateVersion);

        final resumedTransport = await WebSocketClient.connect(
          restoredRuntime.hostUri,
          certificateValidator: validator,
        );
        resumedPeer = ProtocolPeer(resumedTransport);
        resumedIncoming = StreamIterator<Envelope>(resumedPeer.messages);
        expect(await resumedIncoming.moveNext(), isTrue);
        expect(resumedIncoming.current.body, isA<Challenge>());
        await resumedPeer.send(Envelope(
          protocolMajor: 1,
          sequence: 1,
          acknowledgement: resumedIncoming.current.sequence,
          body: Hello(
            clientVersion: '0.1.0',
            minProtocolMajor: 1,
            maxProtocolMajor: 1,
            sessionToken: firstWelcome.sessionToken,
          ),
        ));

        expect(await resumedIncoming.moveNext(), isTrue);
        final resumedWelcome = resumedIncoming.current.body as Welcome;
        expect(resumedWelcome.sessionId, firstWelcome.sessionId);
        expect(resumedWelcome.seatId, firstWelcome.seatId);
        expect(resumedWelcome.sessionToken, isNot(firstWelcome.sessionToken));
        expect(await resumedIncoming.moveNext(), isTrue);
        final afterRestart = resumedIncoming.current.body as Snapshot;
        expect(afterRestart.stateVersion, firstReceipt.stateVersion);
        expect(afterRestart.privateView, isNotEmpty);

        // The phone did not receive the first receipt before the simulated
        // disconnect. Replaying the identical request must return that receipt
        // and must not apply the pass selection a second time.
        await resumedPeer.send(Envelope(
          protocolMajor: 1,
          sequence: 2,
          acknowledgement: resumedIncoming.current.sequence,
          body: request,
        ));
        expect(await resumedIncoming.moveNext(), isTrue);
        final replayedReceipt = resumedIncoming.current.body as ActionResult;
        expect(replayedReceipt.accepted, isTrue);
        expect(replayedReceipt.clientActionId, firstReceipt.clientActionId);
        expect(replayedReceipt.stateVersion, firstReceipt.stateVersion);
        expect(restoredRuntime.session.stateVersion, firstReceipt.stateVersion);
        expect(await resumedIncoming.moveNext(), isTrue);
        final replayedSnapshot = resumedIncoming.current.body as Snapshot;
        expect(replayedSnapshot.stateVersion, firstReceipt.stateVersion);
      } finally {
        await firstIncoming.cancel();
        await resumedIncoming?.cancel();
        await firstPeer.close();
        await resumedPeer?.close();
        await firstRuntime.close();
        await restoredRuntime?.close();
      }
    },
  );
}
