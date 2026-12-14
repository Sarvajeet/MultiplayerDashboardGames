import 'dart:async';
import 'dart:convert';
import 'package:tt_protocol/tt_protocol.dart';
import 'tabletop_controller_client.dart';
import 'shedding_host_screen.dart';
import 'trick_taking_host_screen.dart';
import 'invite_qr_scanner.dart';
import 'tabletop_checkpoint_protection.dart';
import 'tabletop_controller_credentials.dart';
import 'tabletop_controller_reconnect.dart';
import 'tabletop_pending_action_store.dart';

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:tt_catalogue/tt_catalogue.dart';
import 'package:tt_shedding/tt_shedding.dart';
import 'package:tt_trick_taking/tt_trick_taking.dart';
import 'trick_taking_controller_view.dart';

void main() => runApp(const TabletopApp());

class TabletopApp extends StatelessWidget {
  const TabletopApp({super.key});

  @override
  Widget build(BuildContext context) {
    const ink = Color(0xFF17221F);
    const canvas = Color(0xFFF4F2EA);
    return MaterialApp(
      title: 'Tabletop',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        useMaterial3: true,
        scaffoldBackgroundColor: canvas,
        colorScheme: ColorScheme.fromSeed(
          seedColor: const Color(0xFF176B55),
          brightness: Brightness.light,
          surface: canvas,
        ),
        textTheme: ThemeData.light().textTheme.apply(
          bodyColor: ink,
          displayColor: ink,
        ),
      ),
      home: const LobbyScreen(),
    );
  }
}

class LobbyScreen extends StatefulWidget {
  const LobbyScreen({super.key});

  @override
  State<LobbyScreen> createState() => _LobbyScreenState();
}

class _LobbyScreenState extends State<LobbyScreen> {
  final _catalogue = GameCatalogue.standard;
  String _query = '';
  int _players = 4;
  GameFamily? _family;
  GameCatalogEntry? _selected;

  List<GameCatalogEntry> get _games => _catalogue.search(
        query: _query,
        playerCount: _players,
        family: _family,
      );

  @override
  Widget build(BuildContext context) {
    final width = MediaQuery.sizeOf(context).width;
    final columns = width >= 1100 ? 3 : width >= 700 ? 2 : 1;
    return Scaffold(
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 1240),
            child: CustomScrollView(
              slivers: [
                SliverPadding(
                  padding: EdgeInsets.fromLTRB(width >= 700 ? 36 : 20, 28,
                      width >= 700 ? 36 : 20, 16),
                  sliver: SliverToBoxAdapter(child: _header()),
                ),
                SliverPadding(
                  padding: EdgeInsets.symmetric(horizontal: width >= 700 ? 36 : 20),
                  sliver: SliverToBoxAdapter(child: _hero()),
                ),
                SliverPadding(
                  padding: EdgeInsets.fromLTRB(width >= 700 ? 36 : 20, 28,
                      width >= 700 ? 36 : 20, 12),
                  sliver: SliverToBoxAdapter(child: _filters()),
                ),
                SliverPadding(
                  padding: EdgeInsets.symmetric(horizontal: width >= 700 ? 36 : 20),
                  sliver: _games.isEmpty
                      ? const SliverToBoxAdapter(
                          child: Padding(
                            padding: EdgeInsets.all(32),
                            child: Text('No games match those filters. Try another player count or search.'),
                          ),
                        )
                      : SliverGrid(
                          gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                            crossAxisCount: columns,
                            crossAxisSpacing: 14,
                            mainAxisSpacing: 14,
                            mainAxisExtent: 196,
                          ),
                          delegate: SliverChildBuilderDelegate(
                            (context, index) => _gameCard(_games[index]),
                            childCount: _games.length,
                          ),
                        ),
                ),
                SliverPadding(
                  padding: EdgeInsets.fromLTRB(width >= 700 ? 36 : 20, 24,
                      width >= 700 ? 36 : 20, 36),
                  sliver: SliverToBoxAdapter(child: _selectedPanel()),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _header() => Row(
        children: [
          Container(
            width: 42,
            height: 42,
            decoration: BoxDecoration(
              color: const Color(0xFF176B55),
              borderRadius: BorderRadius.circular(14),
            ),
            child: const Icon(Icons.grid_view_rounded, color: Colors.white),
          ),
          const SizedBox(width: 12),
          const Text('tabletop', style: TextStyle(fontSize: 22, fontWeight: FontWeight.w800, letterSpacing: -0.8)),
          const Spacer(),
          const Chip(
            avatar: Icon(Icons.hub_outlined, size: 16),
            label: Text('Shared table'),
            side: BorderSide.none,
            backgroundColor: Color(0xFFE7EDE7),
          ),
        ],
      );

  Widget _hero() => Container(
        padding: const EdgeInsets.all(28),
        decoration: BoxDecoration(
          color: const Color(0xFF172E28),
          borderRadius: BorderRadius.circular(28),
        ),
        child: const Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('PICK A GAME.\nBRING EVERYONE IN.',
                style: TextStyle(color: Colors.white, fontSize: 30, height: 1.05, fontWeight: FontWeight.w900, letterSpacing: -1)),
            SizedBox(height: 12),
            Text('The big screen is the table. Your phone is your hand.',
                style: TextStyle(color: Color(0xFFD4E2D9), fontSize: 15)),
            SizedBox(height: 22),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                _HeroTag(icon: Icons.tv_rounded, label: 'Public board'),
                _HeroTag(icon: Icons.phone_iphone_rounded, label: 'Private hands'),
                _HeroTag(icon: Icons.people_alt_outlined, label: 'Play together'),
              ],
            ),
          ],
        ),
      );

  Widget _filters() => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text('The game shelf', style: TextStyle(fontSize: 23, fontWeight: FontWeight.w800, letterSpacing: -0.6)),
          const SizedBox(height: 14),
          TextField(
            onChanged: (value) => setState(() => _query = value),
            decoration: InputDecoration(
              hintText: 'Search games or mechanics',
              prefixIcon: const Icon(Icons.search),
              filled: true,
              fillColor: Colors.white,
              border: OutlineInputBorder(borderRadius: BorderRadius.circular(16), borderSide: BorderSide.none),
              contentPadding: const EdgeInsets.symmetric(vertical: 14),
            ),
          ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              _FilterChip(label: 'All families', selected: _family == null, onTap: () => setState(() => _family = null)),
              _FilterChip(label: 'Shedding', selected: _family == GameFamily.shedding, onTap: () => setState(() => _family = GameFamily.shedding)),
              _FilterChip(label: 'Trick-taking', selected: _family == GameFamily.trickTaking, onTap: () => setState(() => _family = GameFamily.trickTaking)),
              const SizedBox(width: 8),
              const Padding(padding: EdgeInsets.symmetric(vertical: 9), child: Text('Players')),
              IconButton(onPressed: _players > 2 ? () => setState(() => _players--) : null, icon: const Icon(Icons.remove_circle_outline)),
              Text('$_players', style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 16)),
              IconButton(onPressed: _players < 8 ? () => setState(() => _players++) : null, icon: const Icon(Icons.add_circle_outline)),
            ],
          ),
        ],
      );

  Widget _gameCard(GameCatalogEntry entry) {
    final isSelected = _selected?.info.id == entry.info.id;
    final isShedding = entry.family == GameFamily.shedding;
    return InkWell(
      borderRadius: BorderRadius.circular(22),
      onTap: () => setState(() => _selected = entry),
      child: Card(
        margin: EdgeInsets.zero,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(22),
          side: BorderSide(color: isSelected ? const Color(0xFF176B55) : const Color(0xFFE7E6DE), width: isSelected ? 2 : 1),
        ),
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Container(
                    width: 42,
                    height: 42,
                    decoration: BoxDecoration(color: isShedding ? const Color(0xFFFFE9D5) : const Color(0xFFE2EBF8), borderRadius: BorderRadius.circular(13)),
                    child: Icon(isShedding ? Icons.style_rounded : Icons.auto_awesome, color: isShedding ? const Color(0xFFB45B21) : const Color(0xFF315C91)),
                  ),
                  const Spacer(),
                  if (isSelected) const Icon(Icons.check_circle, color: Color(0xFF176B55)),
                  Text('${entry.info.minPlayers}-${entry.info.maxPlayers} players', style: const TextStyle(fontSize: 12, color: Color(0xFF68716C))),
                ],
              ),
              const Spacer(),
              Text(entry.info.name, style: const TextStyle(fontSize: 19, fontWeight: FontWeight.w800)),
              const SizedBox(height: 6),
              Text(entry.description, maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(color: Color(0xFF68716C), height: 1.35, fontSize: 13)),
            ],
          ),
        ),
      ),
    );
  }

  Widget _selectedPanel() {
    final entry = _selected;
    if (entry == null) {
      return Container(
        padding: const EdgeInsets.all(20),
        decoration: BoxDecoration(color: const Color(0xFFEAE9E1), borderRadius: BorderRadius.circular(20)),
        child: const Row(children: [Icon(Icons.touch_app_outlined), SizedBox(width: 12), Expanded(child: Text('Choose a game to prepare your table.'))]),
      );
    }
    return Container(
      padding: const EdgeInsets.all(22),
      decoration: BoxDecoration(color: const Color(0xFFE4ECE5), borderRadius: BorderRadius.circular(22)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text('READY WHEN YOU ARE', style: TextStyle(fontSize: 11, letterSpacing: 1.2, fontWeight: FontWeight.w800, color: Color(0xFF426052))),
          const SizedBox(height: 6),
          Text(entry.info.name, style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w900)),
          const SizedBox(height: 4),
          Text('$_players players · shared engine: ${entry.family.name}', style: const TextStyle(color: Color(0xFF52665B))),
          const SizedBox(height: 16),
          Wrap(
            spacing: 10,
            runSpacing: 10,
            children: [
              FilledButton.icon(
                onPressed: () => _openLaunch(entry, board: true),
                icon: const Icon(Icons.tv),
                label: const Text('Open table display'),
              ),
              OutlinedButton.icon(
                onPressed: () => _openLaunch(entry, board: false),
                icon: const Icon(Icons.phone_iphone),
                label: const Text('Open player controller'),
              ),
            ],
          ),
        ],
      ),
    );
  }

  void _openLaunch(GameCatalogEntry entry, {required bool board}) {
    try {
      final launch = _catalogue.createLaunch(gameId: entry.info.id, playerCount: _players);
      Navigator.of(context).push(MaterialPageRoute<void>(
        builder: (_) {
          if (board && launch is SheddingGameLaunch) {
            return SheddingHostSetupScreen(
              launch: launch,
              players: _players,
            );
          }
          if (board && launch is TrickTakingGameLaunch) {
            return TrickTakingHostSetupScreen(
              launch: launch,
              players: _players,
            );
          }
          if (board) {
            return BoardPreviewScreen(launch: launch, players: _players);
          }
          return ControllerJoinScreen(launch: launch, players: _players);
        },
      ));
    } on ArgumentError catch (error) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(error.message?.toString() ?? 'Unable to launch game')));
    }
  }
}

class BoardPreviewScreen extends StatelessWidget {
  const BoardPreviewScreen({super.key, required this.launch, required this.players});
  final GameLaunch launch;
  final int players;

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('Table display'), backgroundColor: const Color(0xFF172E28), foregroundColor: Colors.white),
        backgroundColor: const Color(0xFF172E28),
        body: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 900),
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  const Icon(Icons.grid_view_rounded, size: 42, color: Color(0xFFB7D5C5)),
                  const SizedBox(height: 18),
                  Text(launch.info.name, textAlign: TextAlign.center, style: const TextStyle(color: Colors.white, fontSize: 36, fontWeight: FontWeight.w900)),
                  const SizedBox(height: 8),
                  Text('$players seats · public table view', style: const TextStyle(color: Color(0xFFD4E2D9), fontSize: 16)),
                  const SizedBox(height: 32),
                  Expanded(
                    child: GridView.builder(
                      shrinkWrap: true,
                      gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(crossAxisCount: players > 4 ? 4 : 2, crossAxisSpacing: 12, mainAxisSpacing: 12),
                      itemCount: players,
                      itemBuilder: (context, index) => Container(
                        decoration: BoxDecoration(color: const Color(0xFF25463A), borderRadius: BorderRadius.circular(20), border: Border.all(color: const Color(0xFF456B59))),
                        child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
                          const Icon(Icons.person_outline, color: Color(0xFFB7D5C5), size: 32),
                          const SizedBox(height: 8),
                          Text('Seat ${index + 1}', style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w700)),
                          const Text('Waiting to join', style: TextStyle(color: Color(0xFFB7D5C5), fontSize: 12)),
                        ]),
                      ),
                    ),
                  ),
                  const SizedBox(height: 16),
                  const Text('Preview shell only · connect a host session to make this a live table', textAlign: TextAlign.center, style: TextStyle(color: Color(0xFFB7D5C5), fontSize: 12)),
                ],
              ),
            ),
          ),
        ),
      );
}

class ControllerJoinScreen extends StatefulWidget {
  const ControllerJoinScreen({super.key, required this.launch, required this.players});
  final GameLaunch launch;
  final int players;
  @override
  State<ControllerJoinScreen> createState() => _ControllerJoinScreenState();
}

final class _PendingTabletopAction {
  _PendingTabletopAction({
    required this.clientActionId,
    required this.baseVersion,
    required List<int> encodedAction,
  }) : encodedAction = List<int>.unmodifiable(encodedAction);

  final String clientActionId;
  final int baseVersion;
  final List<int> encodedAction;
  bool replayedOnCurrentConnection = false;
}

class _ControllerJoinScreenState extends State<ControllerJoinScreen> {
  final _host = TextEditingController();
  final _invite = TextEditingController();
  late final _credentialStore = TabletopControllerCredentialStore(
    keyStore: FlutterSecureTabletopKeyStore(),
  );
  late final _pendingStore = TabletopPendingActionStore(
    keyStore: FlutterSecureTabletopKeyStore(),
  );
  TabletopControllerClient? _client;
  StreamSubscription<Envelope>? _subscription;
  Snapshot? _snapshot;
  String? _status;
  String? _error;
  bool _connecting = false;
  bool _submitting = false;
  Set<String> _selectedPassCardIds = {};
  _PendingTabletopAction? _pendingAction;
  int _actionSequence = 0;

  Map<String, dynamic>? _view(List<int> bytes, {required String schema}) {
    if (bytes.isEmpty) return null;
    try {
      final value = jsonDecode(utf8.decode(bytes));
      if (value is Map<String, dynamic> &&
          value['schema'] == schema &&
          value['version'] == 1) {
        return value;
      }
    } catch (_) {}
    return null;
  }

  List<SheddingAction> get _legalActions {
    try {
      return (_snapshot?.legalActions ?? const <List<int>>[])
          .map(SheddingWireCodec.decodeAction).toList();
    } catch (_) { return const []; }
  }

  List<TrickTakingAction> get _trickLegalActions {
    try {
      return (_snapshot?.legalActions ?? const <List<int>>[])
          .map(TrickTakingWireCodec.decodeAction)
          .toList(growable: false);
    } catch (_) {
      return const [];
    }
  }

  @override
  void dispose() {
    _subscription?.cancel();
    _client?.close();
    _host.dispose();
    _invite.dispose();
    super.dispose();
  }

  Future<void> _scanInvite() async {
    final scanned = await Navigator.of(context).push<String>(
      MaterialPageRoute(builder: (_) => const InviteQrScannerScreen()),
    );
    if (scanned == null || !mounted) return;
    try {
      final invite = TabletopInviteQrPayload.parse(scanned);
      setState(() {
        _invite.text = scanned;
        _host.text = invite.hostUri.toString();
        _status = 'Invite loaded · ready to connect';
        _error = null;
      });
    } on FormatException catch (error) {
      setState(() => _error = error.message);
    }
  }

  void _attachClient(
    TabletopControllerClient client, {
    required String connectedLabel,
  }) {
    _subscription?.cancel();
    _client = client;
    _subscription = client.messages.listen((envelope) {
      if (!mounted) return;
      _PendingTabletopAction? replay;
      setState(() {
        final body = envelope.body;
        if (body is Snapshot) {
          if (_snapshot == null ||
              body.stateVersion >= _snapshot!.stateVersion) {
            _snapshot = body;
          }
          _status = 'Live · state version ${body.stateVersion}';
          _submitting = _pendingAction != null;
          _error = null;
          final pending = _pendingAction;
          if (pending != null && !pending.replayedOnCurrentConnection) {
            pending.replayedOnCurrentConnection = true;
            replay = pending;
          }
        } else if (body is EventBatch) {
          if (_snapshot != null &&
              body.stateVersion > _snapshot!.stateVersion + 1) {
            _status = 'State gap detected · refreshing table…';
          } else {
            _status = 'Table updated · state version ${body.stateVersion}';
          }
        } else if (body is ActionResult) {
          final pending = _pendingAction;
          if (pending != null &&
              body.clientActionId == pending.clientActionId) {
            _pendingAction = null;
            _submitting = false;
            unawaited(_pendingStore.clear());
          }
          _status = body.accepted
              ? 'Move accepted'
              : 'Move rejected: ${body.message.isEmpty ? body.reasonCode : body.message}';
          if (!body.accepted) _submitting = false;
        } else if (body is Notice) {
          _status = body.localizationKey;
        }
      });
      if (replay != null) {
        unawaited(_replayPendingAction(client, replay!));
      }
      final body = envelope.body;
      if (body is EventBatch &&
          _snapshot != null &&
          body.stateVersion > _snapshot!.stateVersion + 1) {
        unawaited(client.requestSnapshot());
      }
    }, onError: (Object error) {
      if (mounted) {
        setState(() {
          _error = error.toString();
          _submitting = _pendingAction != null;
        });
      }
    }, onDone: () {
      if (mounted) {
        setState(() {
          _status = 'Connection lost · trying to restore your seat…';
          _submitting = _pendingAction != null;
        });
        // Keep any unacknowledged action. Its stable id lets the host dedupe
        // a replay if the original move was applied before the socket dropped.
        unawaited(_resumeSavedSeat());
      }
    });
    if (mounted) {
      setState(() {
        _connecting = false;
        _status = connectedLabel;
      });
    }
  }

  Future<void> _replayPendingAction(
    TabletopControllerClient client,
    _PendingTabletopAction pending,
  ) async {
    try {
      await client.submitAction(
        baseVersion: pending.baseVersion,
        encodedAction: pending.encodedAction,
        clientActionId: pending.clientActionId,
      );
      if (mounted && identical(_pendingAction, pending)) {
        setState(() {
          _status = 'Checking whether your previous move was received…';
          _submitting = true;
        });
      }
    } catch (error) {
      if (mounted) {
        setState(() {
          _status = 'Move not confirmed · restoring connection…';
          _error = error.toString();
        });
      }
      unawaited(client.close());
    }
  }

  Future<void> _queueAction(List<int> encodedAction) async {
    final client = _client;
    final snapshot = _snapshot;
    if (client == null ||
        snapshot == null ||
        _submitting ||
        _pendingAction != null) {
      return;
    }

    // Lock the action surface before the first await so rapid taps cannot
    // queue more than one move while the secure journal is being written.
    setState(() {
      _submitting = true;
      _status = 'Securing move…';
      _error = null;
    });

    _PendingTabletopAction? pending;
    var journaled = false;
    try {
      final credential = await _credentialStore.read();
      if (credential == null || credential.sessionId.isEmpty) {
        throw StateError(
          'Secure seat credentials are unavailable. Reconnect before sending a move.',
        );
      }
      final queued = _PendingTabletopAction(
        clientActionId:
            'phone-${DateTime.now().microsecondsSinceEpoch}-${++_actionSequence}',
        baseVersion: snapshot.stateVersion,
        encodedAction: encodedAction,
      );
      pending = queued;
      await _pendingStore.save(TabletopPendingAction(
        gameId: credential.gameId,
        sessionId: credential.sessionId,
        seatId: credential.seatId,
        clientActionId: queued.clientActionId,
        baseVersion: queued.baseVersion,
        encodedAction: queued.encodedAction,
      ));
      journaled = true;
      if (!mounted) return;

      setState(() {
        _pendingAction = queued;
        _status = 'Sending move…';
      });
      await client.submitAction(
        baseVersion: queued.baseVersion,
        encodedAction: queued.encodedAction,
        clientActionId: queued.clientActionId,
      );
    } catch (error) {
      if (mounted) {
        setState(() {
          if (journaled && pending != null) {
            _pendingAction = pending;
            _submitting = true;
            _status = 'Move not confirmed · reconnecting…';
          } else {
            _submitting = false;
            _status = null;
          }
          _error = error.toString();
        });
      }
      if (journaled) unawaited(client.close());
    }
  }

  Future<void> _connect() async {
    setState(() {
      _connecting = true;
      _error = null;
      _status = 'Connecting to host…';
    });
    TabletopControllerClient? client;
    try {
      final invitePayload = _invite.text.trim();
      final enteredHost = _host.text.trim();
      final invite = TabletopInviteQrPayload.parse(invitePayload);
      final hostUri =
          enteredHost.isNotEmpty ? Uri.parse(enteredHost) : invite.hostUri;
      client = await TabletopControllerClient.connect(
        hostUri: hostUri,
        invitePayload: invitePayload,
      );
      final credential = TabletopControllerCredential.fromWelcome(
        hostUri: hostUri,
        certificateSha256: invite.certificateSha256,
        gameId: widget.launch.info.id,
        welcome: client.welcome,
      );
      await _credentialStore.save(credential);
      if (!mounted) {
        await client.close();
        return;
      }
      _attachClient(
        client,
        connectedLabel: 'Paired · seat ${client.welcome.seatId}',
      );
    } catch (error) {
      if (client != null) await client.close();
      if (mounted) {
        setState(() {
          _connecting = false;
          _error = error.toString();
          _status = null;
        });
      }
    }
  }

  Future<void> _resumeSavedSeat() async {
    if (!mounted || _connecting) return;
    setState(() {
      _connecting = true;
      _error = null;
      _status = 'Reconnecting to saved seat…';
    });
    TabletopControllerClient? client;
    try {
      final credential = await _credentialStore.read();
      if (credential == null) {
        throw StateError('No saved seat is available on this device.');
      }
      if (credential.gameId != widget.launch.info.id) {
        throw StateError(
          'The saved seat belongs to ${credential.gameId}, not ${widget.launch.info.id}.',
        );
      }
      final restoredPending = await _pendingStore.readFor(
        gameId: credential.gameId,
        sessionId: credential.sessionId,
        seatId: credential.seatId,
      );
      if (_pendingAction == null && restoredPending != null) {
        _pendingAction = _PendingTabletopAction(
          clientActionId: restoredPending.clientActionId,
          baseVersion: restoredPending.baseVersion,
          encodedAction: restoredPending.encodedAction,
        );
        _submitting = true;
      }
      client = await TabletopControllerReconnectManager(
        credentialStore: _credentialStore,
        onRetry: (attempt, delay) {
          if (mounted) {
            setState(() {
              _status = 'Connection interrupted · retry $attempt in ${delay.inMilliseconds} ms…';
            });
          }
        },
      ).reconnect(credential);
      if (!mounted) {
        await client.close();
        return;
      }
      _host.text = credential.hostUri.toString();
      _attachClient(
        client,
        connectedLabel: 'Resumed · seat ${client.welcome.seatId}',
      );
    } catch (error) {
      if (client != null) await client.close();
      if (mounted) {
        setState(() {
          _connecting = false;
          _error = error.toString();
          _status = null;
        });
      }
    }
  }

  Future<void> _forgetSavedSeat() async {
    await _credentialStore.clear();
    await _pendingStore.clear();
    if (mounted) {
      setState(() {
        _status = 'Saved seat credential forgotten on this device';
        _error = null;
      });
    }
  }

  Future<void> _sendAction(SheddingAction action) =>
      _queueAction(SheddingWireCodec.encodeAction(action));

  Future<void> _sendTrickAction(TrickTakingAction action) =>
      _queueAction(TrickTakingWireCodec.encodeAction(action));

  Future<void> _submitPassSelection() async {
    final selected = Set<String>.of(_selectedPassCardIds);
    SubmitPassCards? legalSelection;
    for (final action in _trickLegalActions.whereType<SubmitPassCards>()) {
      if (action.cardIds.length == selected.length &&
          action.cardIds.toSet().containsAll(selected)) {
        legalSelection = action;
        break;
      }
    }
    if (legalSelection == null) {
      setState(() => _error = 'That card combination is not a legal pass.');
      return;
    }
    await _sendTrickAction(legalSelection);
    if (mounted) setState(() => _selectedPassCardIds = {});
  }

  Future<void> _playCard(Map<String, dynamic> card) async {
    final id = card['id'];
    if (id is! String) return;
    CardColor? chosen;
    if (['wild', 'wildDrawFour', 'wildNumber'].contains(card['kind'])) {
      chosen = await showDialog<CardColor>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('Choose the next colour'),
          content: Wrap(spacing: 10, children: CardColor.values.map((color) =>
            InkWell(onTap: () => Navigator.pop(context, color),
              child: Container(width: 48, height: 48,
                decoration: BoxDecoration(color: _sheddingColor(color.name), shape: BoxShape.circle))))
            .toList()),
        ));
      if (chosen == null) return;
    }
    await _sendAction(PlaySheddingCard(id, chosenColor: chosen));
  }

  @override
  Widget build(BuildContext context) {
    final pub = _snapshot == null
        ? null
        : _view(_snapshot!.publicView, schema: SheddingWireCodec.schema);
    final priv = _snapshot == null
        ? null
        : _view(_snapshot!.privateView, schema: SheddingWireCodec.schema);
    final trickPub = _snapshot == null
        ? null
        : _view(_snapshot!.publicView, schema: TrickTakingWireCodec.schema);
    final trickPriv = _snapshot == null
        ? null
        : _view(_snapshot!.privateView, schema: TrickTakingWireCodec.schema);
    final isShedding = widget.launch is SheddingGameLaunch;
    final isTrickTaking = widget.launch is TrickTakingGameLaunch;
    final actions = _legalActions;
    final playable = actions.whereType<PlaySheddingCard>().map((a) => a.cardId).toSet();
    final canDraw = actions.any((a) => a is DrawSheddingCard);
    final canPass = actions.any((a) => a is PassSheddingTurn);

    return Scaffold(
      appBar: AppBar(title: const Text('Join a table')),
      body: Center(child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 720),
        child: ListView(padding: const EdgeInsets.all(22), children: [
          const Icon(Icons.phonelink_ring_rounded, size: 44, color: Color(0xFF176B55)),
          const SizedBox(height: 12),
          Text(widget.launch.info.name, textAlign: TextAlign.center,
            style: const TextStyle(fontSize: 25, fontWeight: FontWeight.w900)),
          const SizedBox(height: 20),
          TextField(controller: _host, autocorrect: false,
            decoration: const InputDecoration(labelText: 'Host WebSocket address (optional)',
              hintText: 'Filled automatically from the invite when available', border: OutlineInputBorder())),
          const SizedBox(height: 12),
          TextField(controller: _invite, minLines: 3, maxLines: 5, autocorrect: false,
            decoration: const InputDecoration(labelText: 'Invite QR payload',
              hintText: 'Scan the seat QR or paste its payload', border: OutlineInputBorder())),
          const SizedBox(height: 10),
          OutlinedButton.icon(
            onPressed: _connecting ? null : _scanInvite,
            icon: const Icon(Icons.qr_code_scanner),
            label: const Text('Scan seat QR'),
          ),
          const SizedBox(height: 12),
          FilledButton.icon(
            onPressed: _connecting || _client != null ? null : _connect,
            icon: _connecting ? const SizedBox(width: 18, height: 18,
              child: CircularProgressIndicator(strokeWidth: 2)) : const Icon(Icons.link),
            label: Text(_connecting ? 'Connecting…' : 'Connect securely')),
          const SizedBox(height: 8),
          OutlinedButton.icon(
            onPressed: _connecting || _client != null ? null : _resumeSavedSeat,
            icon: const Icon(Icons.restart_alt_rounded),
            label: const Text('Reconnect saved seat'),
          ),
          TextButton.icon(
            onPressed: _connecting ? null : _forgetSavedSeat,
            icon: const Icon(Icons.delete_outline, size: 18),
            label: const Text('Forget saved seat'),
          ),
          if (_status != null) Padding(padding: const EdgeInsets.all(10),
            child: Text(_status!, textAlign: TextAlign.center)),
          if (_error != null) Text(_error!, style: const TextStyle(color: Color(0xFFB3261E))),
          if (_snapshot != null) ...[
            if (isShedding && pub != null && priv != null) ...[
              _SheddingBoardView(data: pub),
              const SizedBox(height: 16),
              Text('YOUR HAND · ${(priv['hand'] as List? ?? const []).length} cards',
                style: const TextStyle(fontWeight: FontWeight.w900, letterSpacing: 1)),
              const SizedBox(height: 10),
              Wrap(alignment: WrapAlignment.center, spacing: 8, runSpacing: 10,
                children: (priv['hand'] as List? ?? const []).whereType<Map>().map((raw) {
                  final card = Map<String, dynamic>.from(raw);
                  final enabled = playable.contains(card['id']) && !_submitting;
                  return _SheddingCardView(card: card, enabled: enabled,
                    onTap: () => _playCard(card));
                }).toList()),
              const SizedBox(height: 16),
              Wrap(alignment: WrapAlignment.center, spacing: 10, children: [
                if (canDraw) FilledButton(
                  onPressed: _submitting ? null : () => _sendAction(const DrawSheddingCard()),
                  child: const Text('Draw card')),
                if (canPass) OutlinedButton(
                  onPressed: _submitting ? null : () => _sendAction(const PassSheddingTurn()),
                  child: const Text('Pass turn')),
              ]),
              const SizedBox(height: 8),
              Text(pub['currentSeat'] == priv['seat'] ? 'Your turn' :
                'Waiting for ${pub['currentSeat']}', textAlign: TextAlign.center),
            ] else if (isTrickTaking && trickPub != null && trickPriv != null)
              TrickTakingControllerView(
                publicView: trickPub,
                privateView: trickPriv,
                heartsMode: widget.launch.info.id == 'hearts',
                legalActions: _trickLegalActions,
                selectedPassCardIds: _selectedPassCardIds,
                submitting: _submitting,
                onPlayCard: (cardId) =>
                    _sendTrickAction(PlayTrickCard(cardId)),
                onBid: (bid) => _sendTrickAction(PlaceTrickBid(bid)),
                onPassSelectionChanged: (ids) => setState(() {
                  _selectedPassCardIds = ids;
                  _error = null;
                }),
                onSubmitPass: _submitPassSelection,
              )
            else
              Text('State version ${_snapshot!.stateVersion} · ${_snapshot!.legalActions.length} legal actions\n'
                'Waiting for a supported game-family snapshot.', textAlign: TextAlign.center),
            OutlinedButton.icon(onPressed: _client?.requestSnapshot,
              icon: const Icon(Icons.refresh), label: const Text('Refresh table')),
          ],
        ]),
      )),
    );
  }
}

class _SheddingBoardView extends StatelessWidget {
  const _SheddingBoardView({required this.data});
  final Map<String, dynamic> data;
  @override
  Widget build(BuildContext context) {
    final top = Map<String, dynamic>.from(data['topCard'] as Map);
    final counts = Map<String, dynamic>.from(data['handCounts'] as Map);
    return Container(padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(color: const Color(0xFFE8EEE8),
        borderRadius: BorderRadius.circular(18)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        const Text('TABLE', style: TextStyle(fontWeight: FontWeight.w900, letterSpacing: 1)),
        const SizedBox(height: 12),
        Row(children: [
          _SheddingCardView(card: top, enabled: false, onTap: () {}),
          const SizedBox(width: 14),
          Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('Active colour: ${data['activeColor']}',
              style: TextStyle(color: _sheddingColor(data['activeColor'] as String?),
                fontWeight: FontWeight.w800)),
            Text('Turn: ${data['currentSeat']}'),
            Text(data['direction'] == 1 ? 'Clockwise' : 'Reverse'),
            if ((data['pendingDraw'] as int? ?? 0) > 0) Text('Pending draw: ${data['pendingDraw']}'),
            if (data['winner'] != null) Text('Winner: ${data['winner']}'),
          ])),
        ]),
        const Divider(height: 22),
        Wrap(spacing: 8, children: counts.entries.map((e) =>
          Chip(label: Text('${e.key}: ${e.value}'))).toList()),
      ]));
  }
}

class _SheddingCardView extends StatelessWidget {
  const _SheddingCardView({required this.card, required this.enabled, required this.onTap});
  final Map<String, dynamic> card;
  final bool enabled;
  final VoidCallback onTap;
  @override
  Widget build(BuildContext context) {
    final kind = card['kind'] as String? ?? '';
    final label = card['number']?.toString() ?? switch (kind) {
      'skip' => 'SKIP', 'reverse' => 'REV', 'drawTwo' => '+2',
      'wild' => 'WILD', 'wildDrawFour' => '+4', 'wildNumber' => '8', _ => '?'
    };
    return InkWell(onTap: enabled ? onTap : null,
      borderRadius: BorderRadius.circular(12),
      child: Opacity(opacity: enabled ? 1 : 0.5,
        child: Container(width: 66, height: 96, alignment: Alignment.center,
          decoration: BoxDecoration(color: _sheddingColor(card['color'] as String?),
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: enabled ? const Color(0xFF17221F) : Colors.white,
              width: enabled ? 2.5 : 1.5),
            boxShadow: const [BoxShadow(color: Color(0x22000000),
              blurRadius: 5, offset: Offset(0, 2))]),
          child: Text(label, textAlign: TextAlign.center,
            style: const TextStyle(color: Colors.white, fontSize: 15, fontWeight: FontWeight.w900)))));
  }
}

Color _sheddingColor(String? name) => switch (name) {
  'red' => const Color(0xFFC83C42), 'yellow' => const Color(0xFFE0B32C),
  'green' => const Color(0xFF23845A), 'blue' => const Color(0xFF2874B9),
  _ => const Color(0xFF343B40)
};

class _HeroTag extends StatelessWidget {
  const _HeroTag({required this.icon, required this.label});
  final IconData icon;
  final String label;
  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 8),
        decoration: BoxDecoration(color: const Color(0xFF29483D), borderRadius: BorderRadius.circular(30)),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          Icon(icon, size: 15, color: const Color(0xFFD4E2D9)),
          const SizedBox(width: 6),
          Text(label, style: const TextStyle(color: Colors.white, fontSize: 12, fontWeight: FontWeight.w600)),
        ]),
      );
}

class _FilterChip extends StatelessWidget {
  const _FilterChip({required this.label, required this.selected, required this.onTap});
  final String label;
  final bool selected;
  final VoidCallback onTap;
  @override
  Widget build(BuildContext context) => ChoiceChip(
        label: Text(label),
        selected: selected,
        onSelected: (_) => onTap(),
        selectedColor: const Color(0xFFDCEAE0),
        side: BorderSide(color: selected ? const Color(0xFF176B55) : const Color(0xFFE1E2DA)),
      );
}
