// ignore: deprecated_member_use
import 'package:flutter/material.dart';

import 'package:tt_trick_taking/tt_trick_taking.dart';

/// A shared phone-controller renderer for Call Break, Spades and Hearts.
class TrickTakingControllerView extends StatelessWidget {
  const TrickTakingControllerView({
    super.key,
    required this.publicView,
    required this.privateView,
    required this.heartsMode,
    required this.legalActions,
    required this.selectedPassCardIds,
    required this.submitting,
    required this.onPlayCard,
    required this.onBid,
    required this.onPassSelectionChanged,
    required this.onSubmitPass,
  });

  final Map<String, dynamic> publicView;
  final Map<String, dynamic> privateView;
  final bool heartsMode;
  final List<TrickTakingAction> legalActions;
  final Set<String> selectedPassCardIds;
  final bool submitting;
  final ValueChanged<String> onPlayCard;
  final ValueChanged<int> onBid;
  final ValueChanged<Set<String>> onPassSelectionChanged;
  final VoidCallback onSubmitPass;

  List<Map<String, dynamic>> get _hand =>
      (privateView['hand'] as List? ?? const [])
          .whereType<Map>()
          .map((card) => Map<String, dynamic>.from(card))
          .toList(growable: false);

  List<PlayTrickCard> get _playActions =>
      legalActions.whereType<PlayTrickCard>().toList(growable: false);

  List<PlaceTrickBid> get _bidActions =>
      legalActions.whereType<PlaceTrickBid>().toList(growable: false);

  List<SubmitPassCards> get _passActions =>
      legalActions.whereType<SubmitPassCards>().toList(growable: false);

  Set<String> get _allowedPassIds => _passActions
      .expand((action) => action.cardIds)
      .toSet();

  int get _passCount =>
      _passActions.isEmpty ? 0 : _passActions.first.cardIds.length;

  @override
  Widget build(BuildContext context) {
    final phase = publicView['phase'] as String? ?? 'playing';
    final seat = privateView['seat'] as String? ?? '';
    final currentSeat = publicView['currentSeat'] as String? ?? '';
    final isMyTurn = seat == currentSeat;
    final hand = _hand;
    final selected = {
      ...selectedPassCardIds,
      ...((privateView['selectedToPass'] as List? ?? const [])
          .whereType<Map>()
          .map((card) => card['id'])
          .whereType<String>()),
    };
    final boardTrick = (publicView['currentTrick'] as List? ?? const [])
        .whereType<Map>()
        .map((play) => Map<String, dynamic>.from(play))
        .toList(growable: false);
    final handCounts =
        Map<String, dynamic>.from(publicView['handCounts'] as Map? ?? const {});
    final tricksWon =
        Map<String, dynamic>.from(publicView['tricksWon'] as Map? ?? const {});
    final bids = Map<String, dynamic>.from(publicView['bids'] as Map? ?? const {});
    final hearts = Map<String, dynamic>.from(
        publicView['heartsCaptured'] as Map? ?? const {});
    final passPending = phase == TrickTakingPhase.passing.name;
    final canSelectPass = passPending && _passActions.isNotEmpty && !submitting;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _TrickTakingBoard(
          publicView: publicView,
          heartsMode: heartsMode,
          currentTrick: boardTrick,
          handCounts: handCounts,
          tricksWon: tricksWon,
          bids: bids,
          heartsCaptured: hearts,
        ),
        const SizedBox(height: 16),
        Text(
          'YOUR HAND · ${hand.length} CARDS',
          style: const TextStyle(
            fontWeight: FontWeight.w900,
            letterSpacing: 1,
          ),
        ),
        const SizedBox(height: 10),
        Wrap(
          alignment: WrapAlignment.center,
          spacing: 8,
          runSpacing: 10,
          children: hand.map((card) {
            final id = card['id'] as String? ?? '';
            final playable = _playActions.any((action) => action.cardId == id);
            final passable = _allowedPassIds.contains(id);
            final isSelected = selected.contains(id);
            final enabled = !submitting &&
                (passPending ? canSelectPass && (passable || isSelected) : playable);
            return _TrickCardTile(
              card: card,
              selected: isSelected,
              enabled: enabled,
              onTap: () {
                if (passPending) {
                  final next = Set<String>.of(selectedPassCardIds);
                  if (isSelected) {
                    next.remove(id);
                  } else if (next.length < _passCount) {
                    next.add(id);
                  }
                  onPassSelectionChanged(next);
                } else if (playable) {
                  onPlayCard(id);
                }
              },
            );
          }).toList(growable: false),
        ),
        const SizedBox(height: 16),
        if (phase == TrickTakingPhase.bidding.name) ...[
          const Text('PLACE YOUR BID',
              style: TextStyle(fontWeight: FontWeight.w900)),
          const SizedBox(height: 8),
          if (isMyTurn && _bidActions.isNotEmpty)
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: _bidActions
                  .map((action) => FilledButton.tonal(
                        onPressed:
                            submitting ? null : () => onBid(action.tricks),
                        child: Text('${action.tricks}'),
                      ))
                  .toList(growable: false),
            )
          else
            Text(privateView['bid'] == null
                ? 'Waiting for the other players to bid.'
                : 'Your bid: ${privateView['bid']}'),
        ] else if (passPending) ...[
          Text(
            isMyTurn && _passActions.isNotEmpty
                ? 'SELECT $_passCount CARDS TO PASS'
                : 'PASSING CARDS · WAITING FOR PLAYERS',
            style: const TextStyle(fontWeight: FontWeight.w900),
          ),
          if (isMyTurn && _passActions.isNotEmpty) ...[
            const SizedBox(height: 8),
            Text('${selectedPassCardIds.length} of $_passCount selected'),
            const SizedBox(height: 8),
            FilledButton(
              onPressed: !submitting &&
                      selectedPassCardIds.length == _passCount &&
                      _isLegalPassSelection(selectedPassCardIds)
                  ? onSubmitPass
                  : null,
              child: const Text('Pass selected cards'),
            ),
          ],
        ] else ...[
          Text(
            isMyTurn ? 'Your turn · play a legal card' : 'Waiting for $currentSeat',
            textAlign: TextAlign.center,
            style: const TextStyle(fontWeight: FontWeight.w700),
          ),
        ],
      ],
    );
  }

  bool _isLegalPassSelection(Set<String> selected) =>
      _passActions.any((action) =>
          action.cardIds.length == selected.length &&
          action.cardIds.toSet().containsAll(selected));
}

class _TrickTakingBoard extends StatelessWidget {
  const _TrickTakingBoard({
    required this.publicView,
    required this.heartsMode,
    required this.currentTrick,
    required this.handCounts,
    required this.tricksWon,
    required this.bids,
    required this.heartsCaptured,
  });

  final Map<String, dynamic> publicView;
  final bool heartsMode;
  final List<Map<String, dynamic>> currentTrick;
  final Map<String, dynamic> handCounts;
  final Map<String, dynamic> tricksWon;
  final Map<String, dynamic> bids;
  final Map<String, dynamic> heartsCaptured;

  @override
  Widget build(BuildContext context) {
    final phase = publicView['phase'] as String? ?? 'playing';
    final trump = publicView['trumpSuit'] as String?;
    final hearts = heartsMode;
    final winners = (publicView['winners'] as List? ?? const []);
    return Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: const Color(0xFF172E28),
        borderRadius: BorderRadius.circular(20),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text('LIVE TRICK TABLE',
              style: TextStyle(
                color: Color(0xFFB7D5C5),
                fontWeight: FontWeight.w900,
                letterSpacing: 1,
              )),
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              _TableMetric(label: 'PHASE', value: phase.toUpperCase()),
              _TableMetric(
                label: 'TRICK',
                value: '${(publicView['trickNumber'] as int? ?? 0) + 1}',
              ),
              _TableMetric(label: 'LEADER', value: '${publicView['trickLeader']}'),
              _TableMetric(label: 'TURN', value: '${publicView['currentSeat']}'),
              _TableMetric(label: 'TRUMP', value: trump?.toUpperCase() ?? 'NONE'),
            ],
          ),
          const SizedBox(height: 16),
          const Text('CURRENT TRICK',
              style: TextStyle(color: Color(0xFFB7D5C5), fontSize: 11)),
          const SizedBox(height: 8),
          if (currentTrick.isEmpty)
            const Text('No cards played yet',
                style: TextStyle(color: Colors.white70))
          else
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: currentTrick.map((play) {
                final card = Map<String, dynamic>.from(play['card'] as Map);
                return Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    _TrickCardTile(card: card, enabled: false),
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
            children: handCounts.entries.map((entry) {
              final bid = bids[entry.key];
              final wins = tricksWon[entry.key] ?? 0;
              final score = hearts ? heartsCaptured[entry.key] ?? 0 : wins;
              return Chip(
                backgroundColor: const Color(0xFF29483D),
                label: Text(
                  '${entry.key} · ${entry.value} cards · ${hearts ? '♥ $score' : '$wins tricks'}'
                  '${bid == null ? '' : ' · bid $bid'}',
                  style: const TextStyle(color: Colors.white),
                ),
              );
            }).toList(growable: false),
          ),
          if (winners.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 12),
              child: Text('Winner: ${winners.join(', ')}',
                  style: const TextStyle(
                      color: Color(0xFFB7D5C5),
                      fontWeight: FontWeight.w900)),
            ),
        ],
      ),
    );
  }
}

class _TableMetric extends StatelessWidget {
  const _TableMetric({required this.label, required this.value});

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

class _TrickCardTile extends StatelessWidget {
  const _TrickCardTile({
    required this.card,
    required this.enabled,
    this.selected = false,
    this.onTap,
  });

  final Map<String, dynamic> card;
  final bool enabled;
  final bool selected;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final suit = card['suit'] as String? ?? 'clubs';
    final rank = card['rank'] as String? ?? 'two';
    final red = suit == 'hearts' || suit == 'diamonds';
    final glyph = switch (suit) {
      'hearts' => '♥',
      'diamonds' => '♦',
      'spades' => '♠',
      _ => '♣',
    };
    final color = red
        ? const Color(0xFFBD3541)
        : const Color(0xFF24312B);
    final face = switch (rank) {
      'jack' => 'J',
      'queen' => 'Q',
      'king' => 'K',
      'ace' => 'A',
      'ten' => '10',
      _ => (card['rankValue'] as int? ?? 2).toString(),
    };
    return Opacity(
      opacity: enabled || selected ? 1 : 0.62,
      child: InkWell(
        onTap: enabled ? onTap : null,
        borderRadius: BorderRadius.circular(11),
        child: Container(
          width: 58,
          height: 82,
          padding: const EdgeInsets.all(6),
          decoration: BoxDecoration(
            color: Colors.white,
            border: Border.all(
              color: selected
                  ? const Color(0xFF176B55)
                  : (enabled ? const Color(0xFFB7D5C5) : Colors.black12),
              width: selected ? 3 : 1,
            ),
            borderRadius: BorderRadius.circular(11),
            boxShadow: [
              if (enabled)
                const BoxShadow(
                    color: Colors.black12, blurRadius: 3, offset: Offset(0, 2)),
            ],
          ),
          child: Stack(
            children: [
              Align(
                alignment: Alignment.topLeft,
                child: Text(face,
                    style: TextStyle(
                        color: color,
                        fontSize: 15,
                        fontWeight: FontWeight.w900)),
              ),
              Center(
                child: Text(glyph,
                    style: TextStyle(color: color, fontSize: 28)),
              ),
              Align(
                alignment: Alignment.bottomRight,
                child: Text(face,
                    style: TextStyle(
                        color: color,
                        fontSize: 12,
                        fontWeight: FontWeight.w900)),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
