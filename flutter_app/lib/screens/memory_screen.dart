import 'package:flutter/material.dart';
import 'package:inkstone/ai/assistant_store.dart';
import 'package:inkstone/router.dart';
import 'package:inkstone/theme/colors.dart';
import 'package:inkstone/theme/typography.dart';
import 'package:inkstone/widgets/widgets.dart';

/// "What I remember": every note the assistant may use, kept on this phone.
class MemoryScreen extends StatefulWidget {
  const MemoryScreen({super.key, this.store});

  /// Tests inject an in-memory store.
  final AssistantStore? store;

  @override
  State<MemoryScreen> createState() => _MemoryScreenState();
}

class _MemoryScreenState extends State<MemoryScreen> {
  List<MemoryItem>? _items;
  String? _error;

  AssistantStore get _store => widget.store ?? AssistantStore.instance;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final l = await _store.listMemories();
      if (mounted) setState(() => _items = l);
    } catch (_) {
      if (mounted) setState(() => _error = 'Memory is not available on this phone.');
    }
  }

  Future<String?> _ask(String title, {String initial = ''}) {
    final c = TextEditingController(text: initial);
    return showDialog<String>(
      context: context,
      barrierColor: AppColors.scrim,
      builder: (ctx) => Dialog(
        backgroundColor: AppColors.panel,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20), side: const BorderSide(color: AppColors.gold)),
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(title, style: InkText.h2),
              const SizedBox(height: 10),
              TextField(
                key: const Key('memory-text'),
                controller: c,
                autofocus: true,
                minLines: 1,
                maxLines: 4,
                maxLength: AssistantStore.maxMemoryChars,
                style: InkText.body(size: 15),
                decoration: const InputDecoration(hintText: 'For example: Jiahui likes quiet, soft colours'),
              ),
              const SizedBox(height: 8),
              MidnightButton(key: const Key('memory-save'), label: 'Save', onPressed: () => Navigator.of(ctx).pop(c.text)),
              const SizedBox(height: 8),
              GhostButton(label: 'Cancel', onPressed: () => Navigator.of(ctx).pop()),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _add() async {
    final t = await _ask('Add a note');
    if (t == null || t.trim().isEmpty) return;
    await _store.addMemory(t, source: 'you');
    await _load();
  }

  Future<void> _edit(MemoryItem m) async {
    final t = await _ask('Edit note', initial: m.text);
    if (t == null || t.trim().isEmpty) return;
    await _store.updateMemory(m.id, t);
    await _load();
  }

  Future<void> _forget() async {
    final ok = await showDialog<bool>(
      context: context,
      barrierColor: AppColors.scrim,
      builder: (ctx) => Dialog(
        backgroundColor: AppColors.panel,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20), side: const BorderSide(color: AppColors.gold)),
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('Forget everything', style: InkText.h2),
              const SizedBox(height: 8),
              Text(
                'This deletes every remembered note, all chats with Ask the Oracle and any answer reports from this phone. Your profiles, homes and AI settings stay. This cannot be undone.',
                style: InkText.body(),
              ),
              const SizedBox(height: 12),
              MidnightButton(key: const Key('forget-confirm'), label: 'Forget everything', onPressed: () => Navigator.of(ctx).pop(true)),
              const SizedBox(height: 8),
              GhostButton(label: 'Cancel', onPressed: () => Navigator.of(ctx).pop(false)),
            ],
          ),
        ),
      ),
    );
    if (ok != true) return;
    await _store.forgetEverything();
    await _load();
    if (mounted) showInkSnack(context, 'Everything the assistant knew was deleted.');
  }

  @override
  Widget build(BuildContext context) {
    final items = _items;
    return InkstoneScaffold(
      title: 'What I remember',
      showBack: true,
      fallbackRoute: Routes.assistant,
      children: [
        Text(
          'Notes you chose to keep. Ask the Oracle reads the relevant ones with each question, so they are sent to your chosen AI provider when used. Nothing is kept unless you press Keep or add it here.',
          style: InkText.body(size: 14, color: AppColors.ivory2),
        ),
        const SizedBox(height: 8),
        if (_error != null) Text(_error!, style: InkText.body(color: AppColors.care)),
        if (items == null && _error == null) const Padding(padding: EdgeInsets.all(20), child: Center(child: CircularProgressIndicator())),
        if (items != null && items.isEmpty)
          InkstoneCard(
            child: Text('Nothing remembered yet. When you tell Ask the Oracle something lasting, it will offer to remember it.', key: const Key('memory-empty'), style: InkText.body(size: 15)),
          ),
        if (items != null)
          for (final m in items)
            InkstoneCard(
              key: Key('memory-${m.id}'),
              padding: const EdgeInsets.fromLTRB(14, 10, 6, 10),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(m.text, style: InkText.body(size: 15)),
                        const SizedBox(height: 2),
                        Text(m.source == 'you' ? 'Added by you' : 'Kept from a chat', style: InkText.caption),
                      ],
                    ),
                  ),
                  IconButton(
                    key: Key('pin-${m.id}'),
                    tooltip: m.pinned ? 'Unpin' : 'Pin (always used)',
                    icon: Icon(m.pinned ? Icons.push_pin : Icons.push_pin_outlined, color: AppColors.gold, size: 20),
                    onPressed: () async {
                      await _store.setPinned(m.id, !m.pinned);
                      await _load();
                    },
                  ),
                  IconButton(
                    key: Key('edit-${m.id}'),
                    tooltip: 'Edit',
                    icon: const Icon(Icons.edit_outlined, color: AppColors.gold, size: 20),
                    onPressed: () => _edit(m),
                  ),
                  IconButton(
                    key: Key('delete-${m.id}'),
                    tooltip: 'Delete',
                    icon: const Icon(Icons.delete_outline, color: AppColors.care, size: 20),
                    onPressed: () async {
                      await _store.deleteMemory(m.id);
                      await _load();
                    },
                  ),
                ],
              ),
            ),
        const SizedBox(height: 12),
        GhostButton(key: const Key('memory-add'), label: 'Add a note', icon: Icons.add, onPressed: _error == null ? _add : null),
        const SizedBox(height: 8),
        LinkButton(key: const Key('memory-forget'), label: 'Forget everything', color: AppColors.care, onPressed: _error == null ? _forget : null),
      ],
    );
  }
}
