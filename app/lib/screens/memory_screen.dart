import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../models/memory_item.dart';
import '../providers/settings_provider.dart';
import '../services/local_db_service.dart';
import '../theme/app_colors.dart';

class MemoryScreen extends StatefulWidget {
  const MemoryScreen({super.key});

  @override
  State<MemoryScreen> createState() => _MemoryScreenState();
}

class _MemoryScreenState extends State<MemoryScreen> {
  final TextEditingController _searchCtrl = TextEditingController();
  List<MemoryItem> _items = [];
  bool _loading = true;
  String _query = '';

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final db = context.read<LocalDbService?>();
    if (db == null) {
      setState(() => _loading = false);
      return;
    }
    final list = await db.listMemoryItems();
    if (!mounted) return;
    setState(() {
      _items = list;
      _loading = false;
    });
  }

  Future<void> _togglePin(MemoryItem item) async {
    final db = context.read<LocalDbService?>();
    if (db == null) return;
    await db.updateMemoryItem(id: item.id, pinned: !item.pinned);
    await _load();
  }

  Future<void> _deleteOne(MemoryItem item) async {
    final db = context.read<LocalDbService?>();
    if (db == null) return;
    await db.deleteMemory(item.id);
    await _load();
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text('Removed "${item.text}"'),
        duration: const Duration(seconds: 2),
      ),
    );
  }

  Future<void> _showEditSheet(MemoryItem item) async {
    final pal = IkyPalette.of(context);
    final db = context.read<LocalDbService?>();
    if (db == null) return;
    final ctrl = TextEditingController(text: item.text);
    String category = item.category;

    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: pal.bg,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
      ),
      builder: (ctx) => StatefulBuilder(
        builder: (context, setModal) => Padding(
          padding: EdgeInsets.fromLTRB(
            22,
            20,
            22,
            20 + MediaQuery.of(context).viewInsets.bottom,
          ),
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Edit memory',
                  style: TextStyle(
                    fontSize: 20,
                    fontWeight: FontWeight.w700,
                    color: pal.textPrimary,
                  ),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: ctrl,
                  maxLines: 3,
                  minLines: 1,
                  onChanged: (_) => setModal(() {}),
                  decoration: const InputDecoration(
                    labelText: 'Saved fact',
                  ),
                ),
                const SizedBox(height: 14),
                Text(
                  'Category',
                  style: TextStyle(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w600,
                    color: pal.textPrimary,
                  ),
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: MemoryCategory.all.map((cat) {
                    return ChoiceChip(
                      label: Text(MemoryCategory.label(cat)),
                      selected: category == cat,
                      onSelected: (_) => setModal(() => category = cat),
                    );
                  }).toList(),
                ),
                const SizedBox(height: 18),
                Row(
                  children: [
                    Expanded(
                      child: OutlinedButton(
                        onPressed: () => Navigator.pop(ctx),
                        child: const Text('Cancel'),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: ElevatedButton(
                        onPressed: ctrl.text.trim().isEmpty
                            ? null
                            : () async {
                                await db.updateMemoryItem(
                                  id: item.id,
                                  text: ctrl.text.trim(),
                                  category: category,
                                );
                                if (ctx.mounted) Navigator.pop(ctx);
                                await _load();
                              },
                        child: const Text('Save'),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Future<void> _confirmForgetAll() async {
    final db = context.read<LocalDbService?>();
    if (db == null) return;
    final ok = await showDialog<bool>(
      context: context,
      builder: (dCtx) => AlertDialog(
        title: const Text('Forget everything?'),
        content: const Text(
          'Removes all saved long-term memories on this phone. Your chat history and tasks stay intact.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dCtx, false),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(dCtx, true),
            child: const Text(
              'Forget All',
              style: TextStyle(color: AppColors.danger),
            ),
          ),
        ],
      ),
    );
    if (ok == true) {
      await db.forgetAllMemories();
      await _load();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Cleared all saved memories')),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final pal = IkyPalette.of(context);
    final settings = context.watch<SettingsProvider?>();
    final qLow = _query.trim().toLowerCase();
    final filtered = qLow.isEmpty
        ? _items
        : _items
            .where((m) =>
                m.text.toLowerCase().contains(qLow) ||
                MemoryCategory.label(m.category).toLowerCase().contains(qLow))
            .toList();

    final grouped = <String, List<MemoryItem>>{};
    for (final m in filtered) {
      grouped.putIfAbsent(m.category, () => []).add(m);
    }

    return Scaffold(
      backgroundColor: pal.bg,
      appBar: AppBar(
        title: Text(
          'What Iky remembers',
          style: TextStyle(
            fontSize: 21,
            fontWeight: FontWeight.w700,
            color: pal.textPrimary,
          ),
        ),
      ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 8, 20, 8),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
              decoration: BoxDecoration(
                color: pal.card,
                borderRadius: BorderRadius.circular(18),
                border: Border.all(color: pal.border),
              ),
              child: Material(
                color: Colors.transparent,
                child: SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text(
                    'Learn from my chats',
                    style: TextStyle(
                      fontWeight: FontWeight.w600,
                      color: pal.textPrimary,
                    ),
                  ),
                  subtitle: Text(
                    'Saves helpful preferences and routines automatically.',
                    style: TextStyle(fontSize: 12.5, color: pal.textSecondary),
                  ),
                  value: settings?.learnFromChats ?? true,
                  onChanged: (v) => settings?.setLearnFromChats(v),
                ),
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 4, 20, 10),
            child: TextField(
              controller: _searchCtrl,
              onChanged: (v) => setState(() => _query = v),
              decoration: InputDecoration(
                hintText: 'Search memories...',
                prefixIcon: const Icon(Icons.search_rounded),
                suffixIcon: _query.isNotEmpty
                    ? IconButton(
                        icon: const Icon(Icons.close_rounded),
                        onPressed: () {
                          _searchCtrl.clear();
                          setState(() => _query = '');
                        },
                      )
                    : null,
              ),
            ),
          ),
          Expanded(
            child: _loading
                ? const Center(child: CircularProgressIndicator())
                : filtered.isEmpty
                    ? ListView(
                        padding: const EdgeInsets.all(28),
                        children: [
                          Container(
                            padding: const EdgeInsets.all(22),
                            decoration: BoxDecoration(
                              color: pal.card,
                              borderRadius: BorderRadius.circular(22),
                              border: Border.all(color: pal.border),
                            ),
                            child: Column(
                              children: [
                                Icon(Icons.psychology_alt_outlined,
                                    size: 40, color: pal.textSecondary),
                                const SizedBox(height: 10),
                                Text(
                                  _items.isEmpty
                                      ? 'Nothing remembered yet'
                                      : 'No matching memories',
                                  style: TextStyle(
                                    fontSize: 16.5,
                                    fontWeight: FontWeight.w700,
                                    color: pal.textPrimary,
                                  ),
                                ),
                                const SizedBox(height: 6),
                                Text(
                                  _items.isEmpty
                                      ? 'Tell Iky "remember that ..." in Chat or chat naturally when learning is on.'
                                      : 'Try another search keyword.',
                                  textAlign: TextAlign.center,
                                  style: TextStyle(
                                    fontSize: 13.5,
                                    color: pal.textSecondary,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      )
                    : ListView(
                        padding: const EdgeInsets.fromLTRB(20, 4, 20, 24),
                        children: [
                          for (final cat in MemoryCategory.all)
                            if (grouped[cat]?.isNotEmpty == true) ...[
                              Padding(
                                padding: const EdgeInsets.only(
                                    top: 10, bottom: 8, left: 4),
                                child: Text(
                                  MemoryCategory.label(cat),
                                  style: TextStyle(
                                    fontSize: 14,
                                    fontWeight: FontWeight.w700,
                                    color: pal.textSecondary,
                                  ),
                                ),
                              ),
                              ...grouped[cat]!.map((m) => Container(
                                    margin: const EdgeInsets.only(bottom: 10),
                                    padding: const EdgeInsets.all(14),
                                    decoration: BoxDecoration(
                                      color: m.pinned ? pal.tealTint : pal.card,
                                      borderRadius: BorderRadius.circular(18),
                                      border: Border.all(
                                        color: m.pinned
                                            ? AppColors.pastelTeal
                                            : pal.border,
                                      ),
                                    ),
                                    child: Row(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Expanded(
                                          child: Column(
                                            crossAxisAlignment:
                                                CrossAxisAlignment.start,
                                            children: [
                                              Text(
                                                m.text,
                                                style: TextStyle(
                                                  fontSize: 14.5,
                                                  fontWeight: FontWeight.w600,
                                                  color: pal.textPrimary,
                                                ),
                                              ),
                                              const SizedBox(height: 4),
                                              Text(
                                                '${m.source == 'auto' ? 'Learned' : 'Saved'}${m.pinned ? ' • Pinned' : ''}',
                                                style: TextStyle(
                                                  fontSize: 12,
                                                  color: pal.textTertiary,
                                                ),
                                              ),
                                            ],
                                          ),
                                        ),
                                        IconButton(
                                          tooltip:
                                              m.pinned ? 'Unpin' : 'Pin',
                                          icon: Icon(
                                            m.pinned
                                                ? Icons.push_pin_rounded
                                                : Icons.push_pin_outlined,
                                            size: 19,
                                            color: m.pinned
                                                ? AppColors.statusActive
                                                : pal.textSecondary,
                                          ),
                                          onPressed: () => _togglePin(m),
                                        ),
                                        IconButton(
                                          tooltip: 'Edit',
                                          icon: Icon(
                                            Icons.edit_outlined,
                                            size: 19,
                                            color: pal.textSecondary,
                                          ),
                                          onPressed: () => _showEditSheet(m),
                                        ),
                                        IconButton(
                                          tooltip: 'Delete',
                                          icon: const Icon(
                                            Icons.delete_outline_rounded,
                                            size: 19,
                                            color: AppColors.danger,
                                          ),
                                          onPressed: () => _deleteOne(m),
                                        ),
                                      ],
                                    ),
                                  )),
                            ],
                          const SizedBox(height: 16),
                          OutlinedButton.icon(
                            onPressed: _confirmForgetAll,
                            icon: const Icon(
                              Icons.delete_forever_outlined,
                              color: AppColors.danger,
                            ),
                            label: const Text(
                              'Forget everything',
                              style: TextStyle(color: AppColors.danger),
                            ),
                          ),
                        ],
                      ),
          ),
        ],
      ),
    );
  }
}
