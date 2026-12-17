import 'dart:async';
import 'dart:convert';
import 'dart:io';

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'package:tt_catalogue/tt_catalogue.dart';
import 'package:tt_trick_taking/tt_trick_taking.dart';

import 'tabletop_host_security.dart';
import 'tabletop_host_identity_store.dart';
import 'tabletop_checkpoint_store.dart';
import 'saved_tables_panel.dart';
import 'trick_taking_host_runtime.dart';

/// TLS-first host setup, seat QR invites and public board for trick-taking.
class TrickTakingHostSetupScreen extends StatefulWidget {
  const TrickTakingHostSetupScreen({
    super.key,
    required this.launch,
    required this.players,
  });

  final TrickTakingGameLaunch launch;
  final int players;

  @override
  State<TrickTakingHostSetupScreen> createState() =>
      _TrickTakingHostSetupScreenState();
}

class _TrickTakingHostSetupScreenState
    extends State<TrickTakingHostSetupScreen> {
  final _certificate = TextEditingController();
  final _privateKey = TextEditingController();
  TrickTakingHostRuntime? _runtime;
  List<TrickTakingSeatInvite> _invites = const [];
  Timer? _refreshTimer;
  bool _starting = false;
  bool _resuming = false;
  String? _error;
  String? _checkpointStatus;
  FileTabletopCheckpointStore? _checkpointStore;
  bool _checkpointWriteInProgress = false;
  int? _lastCheckpointVersion;
  int? _lastCheckpointRoundsPlayed;
  bool? _lastCheckpointHasScore;
  int? _lastCheckpointPairingRevision;
  TrickScoreResult? _roundScore;
  TrickMatchState? _matchState;
  bool _advancingRound = false;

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
    TrickTakingHostRuntime runtime, {
    bool force = false,
  }) async {
    final store = _checkpointStore;
    if (store == null || _checkpointWriteInProgress) return;
    final version = runtime.session.stateVersion;
    final roundsPlayed = runtime.matchState.roundsPlayed;
    final hasScore = runtime.lastRoundScore != null;
    final pairingRevision = runtime.host.pairingAuthority.revision;
    if (!force &&
        version == _lastCheckpointVersion &&
        roundsPlayed == _lastCheckpointRoundsPlayed &&
        hasScore == _lastCheckpointHasScore &&
        pairingRevision == _lastCheckpointPairingRevision) {
      return;
    }

    _checkpointWriteInProgress = true;
    try {
      await runtime.persistCheckpoint(store);
      _lastCheckpointVersion = version;
      _lastCheckpointRoundsPlayed = roundsPlayed;
      _lastCheckpointHasScore = hasScore;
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

  void _startRuntimeRefreshTimer(TrickTakingHostRuntime runtime) {
    _refreshTimer?.cancel();
    _refreshTimer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (!mounted) return;
      setState(() {
        if (runtime.session.state.isFinished && _roundScore == null) {
          _roundScore = runtime.recordCompletedRound();
          _matchState = runtime.matchState;
        }
      });
      unawaited(_persistCheckpoint(runtime));
    });
  }

  void _refreshSeatInvites(TrickTakingHostRuntime runtime) {
    final invites = runtime.refreshSeatInvites();
    setState(() => _invites = invites);
    unawaited(_persistCheckpoint(runtime, force: true));
  }

  Future<void> _resumeSavedTable([String? requestedTableId]) async {
    setState(() {
      _resuming = true;
      _error = null;
    });
    TrickTakingHostRuntime? runtime;
    try {
      final store = await _ensureCheckpointStore();
      Map<String, Object?>? selectedSnapshot;
      final savedTableIds = await store.listTableIds();
      for (final tableId in savedTableIds) {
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
      runtime = await TrickTakingHostRuntime.restoreFromCheckpoint(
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
        _roundScore = restoredRuntime.lastRoundScore;
        _matchState = restoredRuntime.matchState;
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
          TabletopHostSecurity.certificateFingerprint(certificatePem);
      final securityContext = TabletopHostSecurity.securityContextFromPem(
        certificatePem: certificatePem,
        privateKeyPem: privateKeyPem,
      );
      await TabletopHostIdentityStore.secure().save(
        certificatePem: certificatePem,
        privateKeyPem: privateKeyPem,
      );
      final advertisedHost = await _discoverLanAddress();
      final checkpointStore = await _ensureCheckpointStore();
      final runtime = await TrickTakingHostRuntime.start(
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

  Future<void> _startNextRound() async {
    final runtime = _runtime;
    if (runtime == null || _advancingRound) return;
    setState(() {
      _advancingRound = true;
      _error = null;
    });
    try {
      await runtime.startNextRound();
      if (!mounted) return;
      setState(() {
        _roundScore = null;
        _matchState = runtime.matchState;
        _advancingRound = false;
      });
      await _persistCheckpoint(runtime, force: true);
    } catch (error) {
      if (mounted) {
        setState(() {
          _advancingRound = false;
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

  Map<String, dynamic> _publicData() => Map<String, dynamic>.from(
        jsonDecode(utf8.decode(
          TrickTakingWireCodec.encodePublicView(_runtime!.session.publicView),
        )) as Map,
      );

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
        title: Text(runtime == null
            ? 'Host ${widget.launch.info.name}'
            : 'Live table'),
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
                Text(
                  _checkpointStatus!,
                  style: const TextStyle(color: Color(0xFF52665B)),
                ),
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

  Widget _buildLiveTable(TrickTakingHostRuntime runtime) {
    final data = _publicData();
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
            _TrickTakingHostBoard(
              data: data,
              heartsMode: widget.launch.info.id == 'hearts',
            ),
            if (_roundScore == null)
              Padding(
                padding: const EdgeInsets.only(top: 10),
                child: Text(
                  'ROUND ${runtime.currentRoundNumber}',
                  style: const TextStyle(
                    color: Color(0xFF52665B),
                    fontWeight: FontWeight.w900,
                    letterSpacing: 1,
                  ),
                ),
              ),
            if (_roundScore != null && _matchState != null) ...[
              const SizedBox(height: 12),
              _RoundScorePanel(
                result: _roundScore!,
                matchState: _matchState!,
              ),
              if (!_matchState!.isComplete) ...[
                const SizedBox(height: 10),
                FilledButton.icon(
                  onPressed: _advancingRound ? null : _startNextRound,
                  icon: _advancingRound
                      ? const SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.skip_next_rounded),
                  label: Text(
                    _advancingRound
                        ? 'Starting next round…'
                        : 'Start round ${_matchState!.roundsPlayed + 1}',
                  ),
                ),
              ],
            ],
            if (_error != null) ...[
              const SizedBox(height: 8),
              Text(_error!,
                  style: const TextStyle(color: Color(0xFFB3261E))),
            ],
            const SizedBox(height: 22),
            const Text('INVITE PLAYERS',
                style: TextStyle(
                    fontWeight: FontWeight.w900,
                    fontSize: 18,
                    letterSpacing: 0.5)),
            const SizedBox(height: 6),
            const Text('Scan the individual seat QR with each phone.', 
                style: TextStyle(color: Color(0xFF68716C))),
            const SizedBox(height: 8),
            OutlinedButton.icon(
              onPressed: () => _refreshSeatInvites(runtime),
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
                  itemBuilder: (context, index) => _TrickTakingSeatInviteCard(
                    invite: _invites[index],
                    onCopy: _copy,
                  ),
                );
              },
            ),
          ],
        ),
      ),
    );
  }
}

class _TrickTakingSeatInviteCard extends StatelessWidget {
  const _TrickTakingSeatInviteCard({
    required this.invite,
    required this.onCopy,
  });

  final TrickTakingSeatInvite invite;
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
                      'Open the phone controller and paste the scanned invite payload.',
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

class _TrickTakingHostBoard extends StatelessWidget {
  const _TrickTakingHostBoard({
    required this.data,
    required this.heartsMode,
  });

  final Map<String, dynamic> data;
  final bool heartsMode;

  @override
  Widget build(BuildContext context) {
    final counts =
        Map<String, dynamic>.from(data['handCounts'] as Map? ?? const {});
    final tricks =
        Map<String, dynamic>.from(data['tricksWon'] as Map? ?? const {});
    final bids = Map<String, dynamic>.from(data['bids'] as Map? ?? const {});
    final hearts =
        Map<String, dynamic>.from(data['heartsCaptured'] as Map? ?? const {});
    final current = (data['currentTrick'] as List? ?? const [])
        .whereType<Map>()
        .toList(growable: false);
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
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              _HostMetric(label: 'PHASE', value: '${data['phase']}'),
              _HostMetric(
                  label: 'TRICK',
                  value: '${(data['trickNumber'] as int? ?? 0) + 1}'),
              _HostMetric(label: 'TURN', value: '${data['currentSeat']}'),
              _HostMetric(
                  label: 'TRUMP',
                  value: (data['trumpSuit'] as String? ?? 'none').toUpperCase()),
            ],
          ),
          const SizedBox(height: 16),
          const Text('CURRENT TRICK',
              style: TextStyle(color: Color(0xFFB7D5C5), fontSize: 11)),
          const SizedBox(height: 8),
          if (current.isEmpty)
            const Text('No cards played yet',
                style: TextStyle(color: Colors.white70))
          else
            Wrap(
              spacing: 12,
              children: current.map((raw) {
                final play = Map<String, dynamic>.from(raw);
                final card = Map<String, dynamic>.from(play['card'] as Map);
                return Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    _HostTrickCard(card: card),
                    const SizedBox(height: 3),
                    Text('${play['seat']}',
                        style: const TextStyle(
                            color: Colors.white70, fontSize: 11)),
                  ],
                );
              }).toList(growable: false),
            ),
          const Divider(color: Color(0xFF456B59), height: 24),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: counts.entries.map((entry) {
              final score = heartsMode
                  ? hearts[entry.key] ?? 0
                  : tricks[entry.key] ?? 0;
              final bid = bids[entry.key];
              return Chip(
                backgroundColor: const Color(0xFF29483D),
                label: Text(
                  '${entry.key} · ${entry.value} cards · $score'
                  '${bid == null ? '' : ' · bid $bid'}',
                  style: const TextStyle(color: Colors.white),
                ),
              );
            }).toList(growable: false),
          ),
          if ((data['winners'] as List? ?? const []).isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 12),
              child: Text(
                'Winner: ${(data['winners'] as List).join(', ')}',
                style: const TextStyle(
                    color: Color(0xFFB7D5C5), fontWeight: FontWeight.w900),
              ),
            ),
        ],
      ),
    );
  }
}

class _HostMetric extends StatelessWidget {
  const _HostMetric({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
        decoration: BoxDecoration(
          color: const Color(0xFF29483D),
          borderRadius: BorderRadius.circular(9),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(label,
                style: const TextStyle(
                    color: Color(0xFFB7D5C5),
                    fontSize: 9,
                    fontWeight: FontWeight.w800)),
            Text(value,
                style: const TextStyle(
                    color: Colors.white,
                    fontSize: 12,
                    fontWeight: FontWeight.w800)),
          ],
        ),
      );
}

class _HostTrickCard extends StatelessWidget {
  const _HostTrickCard({required this.card});

  final Map<String, dynamic> card;

  @override
  Widget build(BuildContext context) {
    final suit = card['suit'] as String? ?? 'clubs';
    final red = suit == 'hearts' || suit == 'diamonds';
    final glyph = switch (suit) {
      'hearts' => '♥',
      'diamonds' => '♦',
      'spades' => '♠',
      _ => '♣',
    };
    final rank = switch (card['rank'] as String?) {
      'jack' => 'J',
      'queen' => 'Q',
      'king' => 'K',
      'ace' => 'A',
      'ten' => '10',
      _ => '${card['rankValue']}',
    };
    final color = red ? const Color(0xFFBD3541) : const Color(0xFF24312B);
    return Container(
      width: 58,
      height: 82,
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(10),
      ),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Text(rank,
              style: TextStyle(
                  color: color, fontWeight: FontWeight.w900, fontSize: 16)),
          Text(glyph, style: TextStyle(color: color, fontSize: 27)),
        ],
      ),
    );
  }
}

class _RoundScorePanel extends StatelessWidget {
  const _RoundScorePanel({
    required this.result,
    required this.matchState,
  });

  final TrickScoreResult result;
  final TrickMatchState matchState;

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          color: const Color(0xFFE8EEE8),
          borderRadius: BorderRadius.circular(16),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              matchState.isComplete
                  ? 'MATCH COMPLETE · ${result.description}'
                  : 'ROUND ${matchState.roundsPlayed} · ${result.description}',
              style: const TextStyle(fontWeight: FontWeight.w900),
            ),
            const SizedBox(height: 8),
            const Text('ROUND SCORE',
                style: TextStyle(fontSize: 11, fontWeight: FontWeight.w800)),
            Wrap(
              spacing: 10,
              runSpacing: 8,
              children: result.scores.entries
                  .map((entry) => Chip(
                        label: Text('${entry.key}: ${entry.value}'),
                      ))
                  .toList(growable: false),
            ),
            const Divider(height: 22),
            const Text('MATCH TOTALS',
                style: TextStyle(fontSize: 11, fontWeight: FontWeight.w800)),
            Wrap(
              spacing: 10,
              runSpacing: 8,
              children: matchState.totals.entries
                  .map((entry) => Chip(
                        label: Text('${entry.key}: ${entry.value}'),
                      ))
                  .toList(growable: false),
            ),
            if (matchState.bags.values.any((value) => value > 0)) ...[
              const SizedBox(height: 4),
              const Text('SPADES BAGS',
                  style: TextStyle(fontSize: 11, fontWeight: FontWeight.w800)),
              Wrap(
                spacing: 10,
                runSpacing: 8,
                children: matchState.bags.entries
                    .map((entry) => Chip(
                          label: Text('${entry.key}: ${entry.value}'),
                        ))
                    .toList(growable: false),
              ),
            ],
            if (matchState.isComplete) ...[
              const SizedBox(height: 8),
              Text(
                'Winner${matchState.winners.length == 1 ? '' : 's'}: ${matchState.winners.join(', ')}',
                style: const TextStyle(
                  fontWeight: FontWeight.w900,
                  color: Color(0xFF176B55),
                ),
              ),
            ],
          ],
        ),
      );
}
