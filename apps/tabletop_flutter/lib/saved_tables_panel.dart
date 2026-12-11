// ignore: deprecated_member_use
import 'package:flutter/material.dart';

import 'tabletop_checkpoint_store.dart';

/// Local dashboard for encrypted host checkpoints belonging to one game.
class SavedTablesPanel extends StatefulWidget {
  const SavedTablesPanel({
    super.key,
    required this.titleId,
    required this.onResume,
    this.enabled = true,
  });

  final String titleId;
  final ValueChanged<String> onResume;
  final bool enabled;

  @override
  State<SavedTablesPanel> createState() => _SavedTablesPanelState();
}

class _SavedTablesPanelState extends State<SavedTablesPanel> {
  FileTabletopCheckpointStore? _store;
  List<_SavedTableEntry> _entries = const [];
  bool _loading = true;
  String? _error;
  String? _busyTableId;

  @override
  void initState() {
    super.initState();
    _refresh();
  }

  Future<FileTabletopCheckpointStore> _ensureStore() async {
    final current = _store;
    if (current != null) return current;
    final created =
        await FileTabletopCheckpointStore.inApplicationSupportDirectory();
    _store = created;
    return created;
  }

  Future<void> _refresh() async {
    if (mounted) {
      setState(() {
        _loading = true;
        _error = null;
      });
    }
    try {
      final store = await _ensureStore();
      final entries = <_SavedTableEntry>[];
      for (final id in await store.listTableIds()) {
        final checkpoint = await store.load(id);
        if (checkpoint == null) continue;
        final rawMetadata = checkpoint['metadata'];
        final metadata = rawMetadata is Map
            ? Map<String, Object?>.from(rawMetadata)
            : <String, Object?>{};
        if (metadata['titleId'] != widget.titleId) continue;
        final rawTable = checkpoint['table'];
        final table = rawTable is Map
            ? Map<String, Object?>.from(rawTable)
            : <String, Object?>{};
        final rawSeats = table['seats'];
        final seatCount = rawSeats is List ? rawSeats.length : 0;
        entries.add(_SavedTableEntry(
          id: id,
          name: metadata['displayName'] is String &&
                  (metadata['displayName'] as String).trim().isNotEmpty
              ? metadata['displayName'] as String
              : '${widget.titleId} · ${id.substring(0, id.length > 8 ? 8 : id.length)}',
          seatCount: seatCount,
          status: table['status']?.toString() ?? 'saved',
          version: checkpoint['stateVersion']?.toString() ?? '—',
        ));
      }
      if (!mounted) return;
      setState(() {
        _entries = entries;
        _loading = false;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = error.toString();
      });
    }
  }

  Future<void> _rename(_SavedTableEntry entry) async {
    final controller = TextEditingController(text: entry.name);
    final name = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Rename saved table'),
        content: TextField(
          controller: controller,
          autofocus: true,
          maxLength: 60,
          decoration: const InputDecoration(
            labelText: 'Table name',
            border: OutlineInputBorder(),
          ),
          onSubmitted: (value) => Navigator.pop(context, value),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, controller.text),
            child: const Text('Save name'),
          ),
        ],
      ),
    );
    controller.dispose();
    if (name == null || name.trim().isEmpty) return;
    setState(() => _busyTableId = entry.id);
    try {
      await (await _ensureStore()).rename(entry.id, name);
      await _refresh();
    } catch (error) {
      if (mounted) setState(() => _error = error.toString());
    } finally {
      if (mounted) setState(() => _busyTableId = null);
    }
  }

  Future<void> _delete(_SavedTableEntry entry) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Delete saved table?'),
        content: Text(
          '“${entry.name}” and its encrypted recovery data will be deleted from this device.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Keep table'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: const Color(0xFFB3261E),
            ),
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    setState(() => _busyTableId = entry.id);
    try {
      await (await _ensureStore()).delete(entry.id);
      await _refresh();
    } catch (error) {
      if (mounted) setState(() => _error = error.toString());
    } finally {
      if (mounted) setState(() => _busyTableId = null);
    }
  }

  @override
  Widget build(BuildContext context) => Card(
        margin: const EdgeInsets.only(top: 24),
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  const Icon(Icons.save_outlined, color: Color(0xFF176B55)),
                  const SizedBox(width: 8),
                  const Expanded(
                    child: Text(
                      'SAVED TABLES',
                      style: TextStyle(
                        fontWeight: FontWeight.w900,
                        letterSpacing: 1,
                      ),
                    ),
                  ),
                  IconButton(
                    tooltip: 'Refresh saved tables',
                    onPressed: _loading ? null : _refresh,
                    icon: const Icon(Icons.refresh),
                  ),
                ],
              ),
              const Text(
                'Encrypted recovery points stored on this device.',
                style: TextStyle(color: Color(0xFF68716C), fontSize: 12),
              ),
              if (_loading)
                const Padding(
                  padding: EdgeInsets.all(18),
                  child: Center(child: CircularProgressIndicator()),
                )
              else if (_error != null)
                Padding(
                  padding: const EdgeInsets.only(top: 12),
                  child: Text(
                    _error!,
                    style: const TextStyle(color: Color(0xFFB3261E)),
                  ),
                )
              else if (_entries.isEmpty)
                const Padding(
                  padding: EdgeInsets.only(top: 14),
                  child: Text('No saved tables for this game yet.'),
                )
              else
                ..._entries.map((entry) {
                  final busy = _busyTableId == entry.id;
                  return Padding(
                    padding: const EdgeInsets.only(top: 10),
                    child: Container(
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: const Color(0xFFF1F4F0),
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Row(
                        children: [
                          const Icon(Icons.table_restaurant_outlined),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(entry.name,
                                    style: const TextStyle(
                                        fontWeight: FontWeight.w800)),
                                const SizedBox(height: 3),
                                Text(
                                  '${entry.seatCount} seats · ${entry.status} · snapshot ${entry.version}',
                                  style: const TextStyle(
                                    fontSize: 11,
                                    color: Color(0xFF68716C),
                                  ),
                                ),
                              ],
                            ),
                          ),
                          if (busy)
                            const SizedBox(
                              width: 20,
                              height: 20,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          else ...[
                            IconButton(
                              tooltip: 'Rename',
                              onPressed: () => _rename(entry),
                              icon: const Icon(Icons.edit_outlined),
                            ),
                            IconButton(
                              tooltip: 'Delete',
                              onPressed: () => _delete(entry),
                              icon: const Icon(Icons.delete_outline),
                            ),
                            FilledButton.tonal(
                              onPressed: widget.enabled
                                  ? () => widget.onResume(entry.id)
                                  : null,
                              child: const Text('Resume'),
                            ),
                          ],
                        ],
                      ),
                    ),
                  );
                }),
            ],
          ),
        ),
      );
}

class _SavedTableEntry {
  const _SavedTableEntry({
    required this.id,
    required this.name,
    required this.seatCount,
    required this.status,
    required this.version,
  });

  final String id;
  final String name;
  final int seatCount;
  final String status;
  final String version;
}
