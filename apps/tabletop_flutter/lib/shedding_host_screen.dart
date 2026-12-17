import 'dart:async';
import 'dart:convert';
import 'dart:io';

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'package:tt_catalogue/tt_catalogue.dart';
import 'package:tt_shedding/tt_shedding.dart';

import 'shedding_host_runtime.dart';
import 'tabletop_host_security.dart';
import 'tabletop_host_identity_store.dart';
import 'tabletop_checkpoint_store.dart';
import 'saved_tables_panel.dart';

/// Secure host setup and live public board for shedding-family games.
class SheddingHostSetupScreen extends StatefulWidget {
  const SheddingHostSetupScreen({
    super.key,
    required this.launch,
    required this.players,
  });

  final SheddingGameLaunch launch;
  final int players;

  @override
  State<SheddingHostSetupScreen> createState() =>
      _SheddingHostSetupScreenState();
}

class _SheddingHostSetupScreenState extends State<SheddingHostSetupScreen> {
  final _certificate = TextEditingController();
  final _privateKey = TextEditingController();
  SheddingHostRuntime? _runtime;
  List<SheddingSeatInvite> _invites = const [];
  Timer? _refreshTimer;
  bool _starting = false;
  bool _resuming = false;
  bool _checkpointWriteInProgress = false;
  int? _lastCheckpointVersion;
  int? _lastCheckpointPairingRevision;
  FileTabletopCheckpointStore? _checkpointStore;
  String? _checkpointStatus;
  String? _error;

  @override
  void dispose() {
    _refreshTimer?.cancel();
    _certificate.dispose();
    _privateKey.dispose();
    final runtime = _runtime;
    if (runtime != null) unawaited(runtime.close());
    super.dispose();
  }

  Future<FileTabletopCheckpointStore> _ensureCheckpointStore() async {
    final existing = _checkpointStore;
    if (existing != null) return existing;
    final created =
        await FileTabletopCheckpointStore.inApplicationSupportDirectory();
    _checkpointStore = created;
    return created;
  }

  Future<void> _persistCheckpoint(
    SheddingHostRuntime runtime, {
    bool force = false,
  }) async {
    final store = _checkpointStore;
    if (store == null || _checkpointWriteInProgress) return;
    final version = runtime.session.stateVersion;
    final pairingRevision = runtime.host.pairingAuthority.revision;
    if (!force &&
        version == _lastCheckpointVersion &&
        pairingRevision == _lastCheckpointPairingRevision) {
      return;
    }
    _checkpointWriteInProgress = true;
    try {
      await runtime.persistCheckpoint(store);
      _lastCheckpointVersion = version;
      _lastCheckpointPairingRevision = pairingRevision;
      if (mounted) {
        setState(() => _checkpointStatus = 'Encrypted local recovery saved');
      }
    } catch (error) {
      if (mounted) {
        setState(() => _checkpointStatus = 'Local recovery save failed: $error');
      }
    } finally {
      _checkpointWriteInProgress = false;
    }
  }

  void _startRuntimeRefreshTimer(SheddingHostRuntime runtime) {
    _refreshTimer?.cancel();
    _refreshTimer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (!mounted) return;
      setState(() {});
      unawaited(_persistCheckpoint(runtime));
    });
  }

  Future<void> _resumeSavedTable([String? requestedTableId]) async {
    setState(() {
      _resuming = true;
      _error = null;
    });
    SheddingHostRuntime? runtime;
    try {
      final store = await _ensureCheckpointStore();
      Map<String, Object?>? selectedSnapshot;
      for (final tableId in await store.listTableIds()) {
        if (requestedTableId != null && tableId != requestedTableId) continue;
        final candidate = await store.load(tableId);
        if (candidate == null) continue;
        final rawMetadata = candidate['metadata'];
        if (rawMetadata is Map &&
            rawMetadata['titleId'] == widget.launch.info.id) {
          selectedSnapshot = candidate;
          break;
        }
      }
      if (selectedSnapshot == null) {
        throw StateError(
          'No saved ${widget.launch.info.name} table was found on this device.',
        );
      }
      final metadata = Map<String, Object?>.from(
        selectedSnapshot['metadata'] as Map,
      );
      final savedFingerprint = metadata['certificateSha256'];
      if (savedFingerprint is! String) {
        throw const FormatException(
          'Saved table does not contain its TLS certificate fingerprint.',
        );
      }
      var certificatePem = _certificate.text.trim();
      var privateKeyPem = _privateKey.text.trim();
      if (certificatePem.isEmpty || privateKeyPem.isEmpty) {
        final identity = await TabletopHostIdentityStore.secure()
            .loadForFingerprint(
          expectedCertificateSha256: savedFingerprint,
        );
        if (identity == null) {
          throw StateError(
            'No saved TLS host identity. Enter the certificate and private key once to enable automatic recovery.',
          );
        }
        certificatePem = identity.certificatePem;
        privateKeyPem = identity.privateKeyPem;
        _certificate.text = certificatePem;
        _privateKey.text = privateKeyPem;
      }
      final fingerprint =
          TabletopHostSecurity.certificateFingerprint(certificatePem);
      if (fingerprint !=
          TabletopHostSecurity.normalizeFingerprint(savedFingerprint)) {
        throw StateError(
          'The supplied TLS certificate does not match this table\'s saved pin.',
        );
      }
      final securityContext = TabletopHostSecurity.securityContextFromPem(
        certificatePem: certificatePem,
        privateKeyPem: privateKeyPem,
      );
      final advertisedHost = await _discoverLanAddress();
      final savedHostUri = Uri.parse(metadata['hostUri'] as String);
      runtime = await SheddingHostRuntime.restoreFromCheckpoint(
        launch: widget.launch,
        snapshot: selectedSnapshot,
        securityContext: securityContext,
        certificateSha256: fingerprint,
        advertisedHost: advertisedHost,
        nowEpochMs: DateTime.now().millisecondsSinceEpoch,
        checkpointStore: store,
        port: savedHostUri.port,
        path: savedHostUri.path.isEmpty ? '/ws' : savedHostUri.path,
      );
      final restoredRuntime = runtime;
      final invites = restoredRuntime.createSeatInvites();
      if (!mounted) {
        await restoredRuntime.close();
        return;
      }
      setState(() {
        _runtime = restoredRuntime;
        _invites = invites;
        _resuming = false;
      });
      await _persistCheckpoint(restoredRuntime, force: true);
      _startRuntimeRefreshTimer(restoredRuntime);
    } catch (error) {
      if (runtime != null) await runtime.close();
      if (mounted) {
        setState(() {
          _resuming = false;
          _error = error.toString();
        });
      }
    }
  }

  Future<void> _startHosting() async {
    setState(() {
      _starting = true;
      _error = null;
    });
    try {
      final certificatePem = _certificate.text.trim();
      final privateKeyPem = _privateKey.text.trim();
      final fingerprint =
          SheddingHostRuntime.certificateFingerprint(certificatePem);
      final securityContext = SheddingHostRuntime.securityContextFromPem(
        certificatePem: certificatePem,
        privateKeyPem: privateKeyPem,
      );
      await TabletopHostIdentityStore.secure().save(
        certificatePem: certificatePem,
        privateKeyPem: privateKeyPem,
      );
      final advertisedHost = await _discoverLanAddress();
      final checkpointStore = await _ensureCheckpointStore();
      final runtime = await SheddingHostRuntime.start(
        launch: widget.launch,
        playerCount: widget.players,
        securityContext: securityContext,
        certificateSha256: fingerprint,
        advertisedHost: advertisedHost,
        checkpointStore: checkpointStore,
      );
      final invites = runtime.createSeatInvites();
      if (!mounted) {
        await runtime.close();
        return;
      }
      setState(() {
        _runtime = runtime;
        _invites = invites;
        _starting = false;
      });
      try {
        await _persistCheckpoint(runtime, force: true);
      } catch (checkpointError) {
        if (mounted) {
          setState(() {
            _checkpointStatus = 'Local recovery unavailable: $checkpointError';
          });
        }
      }
      _startRuntimeRefreshTimer(runtime);
    } catch (error) {
      if (mounted) {
        setState(() {
          _starting = false;
          _error = error.toString();
        });
      }
    }
  }

  Future<String> _discoverLanAddress() async {
    final interfaces = await NetworkInterface.list(
      type: InternetAddressType.IPv4,
      includeLoopback: false,
    );
    for (final interface in interfaces) {
      for (final address in interface.addresses) {
        if (address.type == InternetAddressType.IPv4 &&
            !address.isLoopback &&
            !address.isLinkLocal) {
          return address.address;
        }
      }
    }
    throw StateError(
      'No LAN IPv4 address found. Connect this device to the same Wi-Fi '
      'network as the player phones and try again.',
    );
  }

  Map<String, dynamic> _publicData() {
    final bytes =
        SheddingWireCodec.encodePublicView(_runtime!.session.publicView);
    return Map<String, dynamic>.from(
      jsonDecode(utf8.decode(bytes)) as Map,
    );
  }

  Future<void> _copy(String value, String label) async {
    await Clipboard.setData(ClipboardData(text: value));
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('$label copied')),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final runtime = _runtime;
    return Scaffold(
      appBar: AppBar(
        title: Text(runtime == null ? 'Host ${widget.launch.info.name}' : 'Live table'),
        backgroundColor: const Color(0xFF172E28),
        foregroundColor: Colors.white,
      ),
      body: runtime == null ? _buildCertificateSetup() : _buildLiveTable(runtime),
    );
  }

  Widget _buildCertificateSetup() => Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 760),
          child: ListView(
            padding: const EdgeInsets.all(22),
            children: [
              const Icon(Icons.shield_outlined,
                  size: 48, color: Color(0xFF176B55)),
              const SizedBox(height: 12),
              Text(
                'Start an encrypted ${widget.launch.info.name} table',
                textAlign: TextAlign.center,
                style: const TextStyle(
                    fontSize: 25, fontWeight: FontWeight.w900),
              ),
              const SizedBox(height: 8),
              Text(
                '${widget.players} seats · host and phones must be on the same Wi-Fi network',
                textAlign: TextAlign.center,
                style: const TextStyle(color: Color(0xFF68716C)),
              ),
              const SizedBox(height: 22),
              const Text('1. Create a local TLS certificate',
                  style: TextStyle(fontWeight: FontWeight.w800)),
              const SizedBox(height: 8),
              const Text(
                'Run this on the device hosting the table. The QR invite pins '
                'the certificate fingerprint, so a self-signed certificate is okay.',
                style: TextStyle(height: 1.4),
              ),
              const SizedBox(height: 8),
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: const Color(0xFFE8EEE8),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: const SelectableText(
                  'openssl req -x509 -newkey rsa:2048 -keyout tabletop-host.key '
                  '-out tabletop-host.crt -days 365 -nodes -subj "/CN=tabletop-host"',
                  style: TextStyle(fontFamily: 'monospace', fontSize: 12),
                ),
              ),
              const SizedBox(height: 18),
              const Text('2. Paste the certificate PEM',
                  style: TextStyle(fontWeight: FontWeight.w800)),
              const SizedBox(height: 8),
              TextField(
                controller: _certificate,
                minLines: 5,
                maxLines: 7,
                autocorrect: false,
                enableSuggestions: false,
                decoration: const InputDecoration(
                  hintText: '-----BEGIN CERTIFICATE-----',
                  border: OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 14),
              const Text('3. Paste the matching private key PEM',
                  style: TextStyle(fontWeight: FontWeight.w800)),
              const SizedBox(height: 8),
              TextField(
                controller: _privateKey,
                minLines: 5,
                maxLines: 7,
                autocorrect: false,
                enableSuggestions: false,
                decoration: const InputDecoration(
                  hintText: '-----BEGIN PRIVATE KEY-----',
                  border: OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 18),
              FilledButton.icon(
                onPressed: _starting || _resuming ? null : _startHosting,
                icon: _starting
                    ? const SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.wifi_tethering_rounded),
                label: Text(_starting ? 'Starting host…' : 'Start secure table'),
              ),
              const SizedBox(height: 8),
              OutlinedButton.icon(
                onPressed: _starting || _resuming ? null : _resumeSavedTable,
                icon: _resuming
                    ? const SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.restore_rounded),
                label: Text(
                  _resuming ? 'Restoring saved table…' : 'Restore saved table',
                ),
              ),
              if (_checkpointStatus != null) ...[
                const SizedBox(height: 8),
                Text(_checkpointStatus!,
                    style: const TextStyle(color: Color(0xFF52665B))),
              ],
              if (_error != null) ...[
                const SizedBox(height: 12),
                Text(_error!,
                    style: const TextStyle(color: Color(0xFFB3261E))),
              ],
              const SizedBox(height: 10),
              SavedTablesPanel(
                titleId: widget.launch.info.id,
                enabled: !_starting && !_resuming,
                onResume: _resumeSavedTable,
              ),
              const SizedBox(height: 12),
              const Text(
                'The private key is used only in memory to start this host. '
                'It is not added to the QR invite or sent to player phones.',
                style: TextStyle(fontSize: 12, color: Color(0xFF68716C)),
              ),
            ],
          ),
        ),
      );

  Widget _buildLiveTable(SheddingHostRuntime runtime) {
    final data = _publicData();
    final expiry = _invites.isEmpty
        ? null
        : DateTime.fromMillisecondsSinceEpoch(
            _invites.first.expiresAtEpochMs,
          );
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 1100),
        child: ListView(
          padding: const EdgeInsets.all(20),
          children: [
            Container(
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                color: const Color(0xFFE8EEE8),
                borderRadius: BorderRadius.circular(18),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text('SECURE HOST ADDRESS',
                      style: TextStyle(
                          fontWeight: FontWeight.w900, letterSpacing: 1)),
                  const SizedBox(height: 6),
                  SelectableText(runtime.hostUri.toString(),
                      style: const TextStyle(
                          fontWeight: FontWeight.w700, fontSize: 16)),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 8,
                    children: [
                      OutlinedButton.icon(
                        onPressed: () =>
                            _copy(runtime.hostUri.toString(), 'Host address'),
                        icon: const Icon(Icons.copy),
                        label: const Text('Copy address'),
                      ),
                      Chip(
                        avatar: const Icon(Icons.lock, size: 16),
                        label: Text(
                            '${runtime.host.activeConnections} active connections'),
                      ),
                    ],
                  ),
                  const Text(
                    'Phones must be on the same Wi-Fi. Each invite is one-use '
                    'and expires after five minutes.',
                    style: TextStyle(fontSize: 12, color: Color(0xFF52665B)),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 18),
            _HostPublicBoard(data: data),
            const SizedBox(height: 22),
            const Text('INVITE PLAYERS',
                style: TextStyle(
                    fontWeight: FontWeight.w900,
                    fontSize: 18,
                    letterSpacing: 0.5)),
            const SizedBox(height: 6),
            Text(
              expiry == null
                  ? 'Invite tickets are ready.'
                  : 'QR tickets expire at ${TimeOfDay.fromDateTime(expiry).format(context)}.',
              style: const TextStyle(color: Color(0xFF68716C)),
            ),
            const SizedBox(height: 8),
            OutlinedButton.icon(
              onPressed: () {
                setState(() {
                  _invites = runtime.refreshSeatInvites();
                });
                unawaited(_persistCheckpoint(runtime, force: true));
              },
              icon: const Icon(Icons.refresh),
              label: const Text('Refresh all seat QR codes'),
            ),
            const SizedBox(height: 12),
            LayoutBuilder(
              builder: (context, constraints) {
                final columns = constraints.maxWidth >= 740 ? 2 : 1;
                return GridView.builder(
                  shrinkWrap: true,
                  physics: const NeverScrollableScrollPhysics(),
                  gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                    crossAxisCount: columns,
                    mainAxisExtent: 290,
                    crossAxisSpacing: 12,
                    mainAxisSpacing: 12,
                  ),
                  itemCount: _invites.length,
                  itemBuilder: (context, index) =>
                      _SeatInviteCard(invite: _invites[index], onCopy: _copy),
                );
              },
            ),
          ],
        ),
      ),
    );
  }
}

class _SeatInviteCard extends StatelessWidget {
  const _SeatInviteCard({required this.invite, required this.onCopy});

  final SheddingSeatInvite invite;
  final Future<void> Function(String value, String label) onCopy;

  @override
  Widget build(BuildContext context) => Card(
        margin: EdgeInsets.zero,
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Row(
            children: [
              QrImageView(
                data: invite.payload,
                version: QrVersions.auto,
                size: 178,
                backgroundColor: Colors.white,
                padding: const EdgeInsets.all(8),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(invite.seat.displayName,
                        style: const TextStyle(
                            fontWeight: FontWeight.w900, fontSize: 17)),
                    const SizedBox(height: 4),
                    Text(invite.seat.id,
                        style: const TextStyle(
                            fontSize: 12, color: Color(0xFF68716C))),
                    const SizedBox(height: 10),
                    const Text(
                      'Scan this QR with the phone, then paste the invite payload in the controller screen.',
                      style: TextStyle(fontSize: 12, height: 1.35),
                    ),
                    const SizedBox(height: 8),
                    TextButton.icon(
                      onPressed: () => onCopy(
                        invite.payload,
                        '${invite.seat.displayName} invite',
                      ),
                      icon: const Icon(Icons.copy, size: 16),
                      label: const Text('Copy invite'),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      );
}

class _HostPublicBoard extends StatelessWidget {
  const _HostPublicBoard({required this.data});

  final Map<String, dynamic> data;

  @override
  Widget build(BuildContext context) {
    final top = Map<String, dynamic>.from(data['topCard'] as Map);
    final counts = Map<String, dynamic>.from(data['handCounts'] as Map);
    return Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: const Color(0xFF172E28),
        borderRadius: BorderRadius.circular(20),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text('LIVE PUBLIC BOARD',
              style: TextStyle(
                  color: Color(0xFFB7D5C5),
                  fontWeight: FontWeight.w900,
                  letterSpacing: 1)),
          const SizedBox(height: 14),
          Row(
            children: [
              _HostCardFace(card: top),
              const SizedBox(width: 16),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('Active colour: ${data['activeColor']}',
                        style: TextStyle(
                            color: _hostCardColor(data['activeColor'] as String?),
                            fontWeight: FontWeight.w900,
                            fontSize: 16)),
                    Text('Current turn: ${data['currentSeat']}',
                        style: const TextStyle(color: Colors.white)),
                    Text(data['direction'] == 1 ? 'Clockwise' : 'Reverse',
                        style: const TextStyle(color: Colors.white)),
                    if ((data['pendingDraw'] as int? ?? 0) > 0)
                      Text('Pending draw: ${data['pendingDraw']}',
                          style: const TextStyle(color: Colors.white)),
                    if (data['winner'] != null)
                      Text('Winner: ${data['winner']}',
                          style: const TextStyle(
                              color: Color(0xFFB7D5C5),
                              fontWeight: FontWeight.w900)),
                  ],
                ),
              ),
            ],
          ),
          const Divider(color: Color(0xFF456B59), height: 24),
          Wrap(
            spacing: 8,
            children: counts.entries
                .map((entry) => Chip(
                      backgroundColor: const Color(0xFF29483D),
                      label: Text('${entry.key}: ${entry.value}',
                          style: const TextStyle(color: Colors.white)),
                    ))
                .toList(),
          ),
        ],
      ),
    );
  }
}

class _HostCardFace extends StatelessWidget {
  const _HostCardFace({required this.card});

  final Map<String, dynamic> card;

  @override
  Widget build(BuildContext context) {
    final kind = card['kind'] as String? ?? '';
    final label = card['number']?.toString() ??
        switch (kind) {
          'skip' => 'SKIP',
          'reverse' => 'REV',
          'drawTwo' => '+2',
          'wild' => 'WILD',
          'wildDrawFour' => '+4',
          'wildNumber' => '8',
          _ => '?',
        };
    return Container(
      width: 76,
      height: 110,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: _hostCardColor(card['color'] as String?),
        borderRadius: BorderRadius.circular(13),
        border: Border.all(color: Colors.white, width: 2),
      ),
      child: Text(label,
          textAlign: TextAlign.center,
          style: const TextStyle(
              color: Colors.white, fontWeight: FontWeight.w900, fontSize: 17)),
    );
  }
}

Color _hostCardColor(String? name) => switch (name) {
      'red' => const Color(0xFFC83C42),
      'yellow' => const Color(0xFFE0B32C),
      'green' => const Color(0xFF23845A),
      'blue' => const Color(0xFF2874B9),
      _ => const Color(0xFF343B40),
    };
