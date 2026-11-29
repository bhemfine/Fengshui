import 'package:flutter/material.dart';
import 'package:inkstone/ai/assistant_store.dart';
import 'package:inkstone/ai/notebook.dart';
import 'package:inkstone/ai/notebook_files.dart';
import 'package:inkstone/ai/notebook_keeper.dart';
import 'package:inkstone/router.dart';
import 'package:inkstone/theme/colors.dart';
import 'package:inkstone/theme/typography.dart';
import 'package:inkstone/widgets/widgets.dart';
import 'package:share_plus/share_plus.dart';

/// "What I remember": the notebook the assistant keeps by itself, on this phone.
/// The user can read it, edit or delete any line, turn automatic notes off,
/// export it as a text file, import one, or forget everything.
class MemoryScreen extends StatefulWidget {
  const MemoryScreen({super.key, this.store});

  /// Tests inject an in-memory store.
  final AssistantStore? store;

  @override
  State<MemoryScreen> createState() => _MemoryScreenState();
}

class _NoteForm {
  _NoteForm(this.section, this.subject, this.text);
  final NotebookSection section;
  final String subject;
  final String text;
}

class _MemoryScreenState extends State<MemoryScreen> {
  List<NoteEntry>? _items;
  String _summary = '';
  String? _error;

  AssistantStore get _store => widget.store ?? AssistantStore.instance;
  Notebook get _book => Notebook(_store);

  @override
  void initState() {
    super.initState();
    AutoRemember.load();
    _load();
  }

  Future<void> _load() async {
    try {
      final l = await _store.listNotes();
      final s = await _book.summary();
      if (mounted) {
        setState(() {
          _items = l;
          _summary = s;
        });
      }
    } catch (_) {
      if (mounted) setState(() => _error = 'The notebook is not available on this phone.');
    }
  }

  Future<_NoteForm?> _askNote(String title, {NoteEntry? from}) {
    final text = TextEditingController(text: from?.text ?? '');
    final subject = TextEditingController(text: from?.subject ?? '');
    var section = from?.section ?? NotebookSection.people;
    return showDialog<_NoteForm>(
      context: context,
      barrierColor: AppColors.scrim,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setD) => Dialog(
          backgroundColor: AppColors.panel,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20), side: const BorderSide(color: AppColors.gold)),
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(20),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title, style: InkText.h2),
                const SizedBox(height: 10),
                Text('Section', style: InkText.caption),
                const SizedBox(height: 4),
                DropdownButton<NotebookSection>(
                  key: const Key('memory-section'),
                  value: section,
                  isExpanded: true,
                  dropdownColor: AppColors.panel,
                  items: [
                    for (final s in NotebookSection.values)
                      DropdownMenuItem(value: s, child: Text(s.label, style: InkText.body(size: 15))),
                  ],
                  onChanged: (v) => setD(() => section = v ?? section),
                ),
                const SizedBox(height: 8),
                TextField(
                  key: const Key('memory-subject'),
                  controller: subject,
                  maxLength: 40,
                  style: InkText.body(size: 15),
                  decoration: const InputDecoration(labelText: 'About (optional)', hintText: 'For example: Jiahui'),
                ),
                TextField(
                  key: const Key('memory-text'),
                  controller: text,
                  autofocus: true,
                  minLines: 1,
                  maxLines: 4,
                  maxLength: NotebookLimits.maxNoteChars,
                  style: InkText.body(size: 15),
                  decoration: const InputDecoration(labelText: 'Note', hintText: 'For example: likes quiet, soft colours'),
                ),
                const SizedBox(height: 8),
                MidnightButton(
                  key: const Key('memory-save'),
                  label: 'Save',
                  onPressed: () => Navigator.of(ctx).pop(_NoteForm(section, subject.text, text.text)),
                ),
                const SizedBox(height: 8),
                GhostButton(label: 'Cancel', onPressed: () => Navigator.of(ctx).pop()),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Future<void> _add() async {
    final f = await _askNote('Add a note');
    if (f == null || f.text.trim().isEmpty) return;
    final r = await _book.addOrMerge(NoteDraft(section: f.section, subject: f.subject, text: f.text), fromUser: true);
    if (!mounted) return;
    if (r.name == 'skipped') {
      showInkSnack(context, 'Not saved: it looks like a key, an ID number or a full birth date, which the notebook never keeps.');
    }
    await _load();
  }

  Future<void> _edit(NoteEntry e) async {
    final f = await _askNote('Edit note', from: e);
    if (f == null || f.text.trim().isEmpty) return;
    final text = cleanNoteText(f.text);
    if (looksSensitive(text)) {
      if (mounted) showInkSnack(context, 'Not saved: it looks like a key, an ID number or a full birth date.');
      return;
    }
    await _store.updateNote(e.id, text: text, subject: cleanSubject(f.subject), section: f.section, source: 'you', touch: DateTime.now());
    await _load();
  }

  Future<void> _editSummary() async {
    final c = TextEditingController(text: _summary);
    final res = await showDialog<String>(
      context: context,
      barrierColor: AppColors.scrim,
      builder: (ctx) => Dialog(
        backgroundColor: AppColors.panel,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20), side: const BorderSide(color: AppColors.gold)),
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('Earlier conversations', style: InkText.h2),
              const SizedBox(height: 10),
              TextField(
                key: const Key('summary-text'),
                controller: c,
                minLines: 3,
                maxLines: 8,
                maxLength: NotebookLimits.maxSummaryChars,
                style: InkText.body(size: 15),
              ),
              const SizedBox(height: 8),
              MidnightButton(key: const Key('summary-save'), label: 'Save', onPressed: () => Navigator.of(ctx).pop(c.text)),
              const SizedBox(height: 8),
              GhostButton(label: 'Cancel', onPressed: () => Navigator.of(ctx).pop()),
            ],
          ),
        ),
      ),
    );
    if (res == null) return;
    await _book.setSummary(res);
    await _load();
  }

  Future<void> _export() async {
    try {
      final md = await _book.exportMarkdown();
      final file = await NotebookFiles.write(md);
      if (!mounted) return;
      showInkSnack(context, 'Saved ${NotebookFiles.fileName} in the app\'s documents folder on this phone.');
      try {
        // ignore: deprecated_member_use
        await Share.shareXFiles([XFile(file.path)], subject: 'Notebook');
      } catch (_) {}
    } catch (_) {
      if (mounted) showInkSnack(context, 'Could not write the notebook file.');
    }
  }

  Future<void> _import() async {
    final c = TextEditingController();
    final res = await showDialog<String>(
      context: context,
      barrierColor: AppColors.scrim,
      builder: (ctx) => Dialog(
        backgroundColor: AppColors.panel,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20), side: const BorderSide(color: AppColors.gold)),
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('Import a notebook', style: InkText.h2),
              const SizedBox(height: 8),
              Text(
                'Paste the text of a notebook file, or load the file saved on this phone. New lines are added; nothing is deleted.',
                style: InkText.body(size: 14, color: AppColors.ivory2),
              ),
              const SizedBox(height: 8),
              TextField(
                key: const Key('import-text'),
                controller: c,
                minLines: 4,
                maxLines: 8,
                style: InkText.body(size: 14),
                decoration: const InputDecoration(hintText: '## People\n- [Jiahui] likes quiet colours'),
              ),
              const SizedBox(height: 8),
              GhostButton(
                key: const Key('import-load-file'),
                label: 'Load ${NotebookFiles.fileName} from this phone',
                onPressed: () async {
                  final t = await NotebookFiles.read();
                  if (t == null) {
                    if (ctx.mounted) showInkSnack(ctx, 'No saved notebook file yet. Export first.');
                  } else {
                    c.text = t;
                  }
                },
              ),
              const SizedBox(height: 8),
              MidnightButton(key: const Key('import-confirm'), label: 'Import', onPressed: () => Navigator.of(ctx).pop(c.text)),
              const SizedBox(height: 8),
              GhostButton(label: 'Cancel', onPressed: () => Navigator.of(ctx).pop()),
            ],
          ),
        ),
      ),
    );
    if (res == null || res.trim().isEmpty) return;
    try {
      final (added, skipped) = await _book.importMarkdown(res);
      if (!mounted) return;
      showInkSnack(
        context,
        added == 0 && skipped == 0
            ? 'Nothing new to add.'
            : 'Added $added ${added == 1 ? 'note' : 'notes'}${skipped > 0 ? ' ($skipped skipped: keys, IDs or full birth dates are never kept)' : ''}.',
      );
      await _load();
    } catch (_) {
      if (mounted) showInkSnack(context, 'Could not import that text.');
    }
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
                'This deletes the whole notebook, the summary of earlier conversations, every chat with the assistant, the exported notebook file and any answer reports from this phone. Your profiles, homes and AI settings stay. This cannot be undone.',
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
    await NotebookFiles.delete();
    await _load();
    if (mounted) showInkSnack(context, 'Everything the assistant knew was deleted.');
  }

  Widget _entry(NoteEntry m) => InkstoneCard(
    key: Key('memory-${m.id}'),
    padding: const EdgeInsets.fromLTRB(14, 10, 6, 10),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (m.subject.isNotEmpty) Text(m.subject, style: InkText.caption.copyWith(color: AppColors.gold2)),
              Text(m.text, style: InkText.body(size: 15)),
              const SizedBox(height: 2),
              Text(m.byUser ? 'Written by you · ${shortDate(m.updatedAt)}' : 'Noted by the assistant · ${shortDate(m.updatedAt)}', style: InkText.caption),
            ],
          ),
        ),
        IconButton(
          key: Key('pin-${m.id}'),
          tooltip: m.pinned ? 'Unpin' : 'Pin (kept, always sent)',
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
            await _store.deleteNote(m.id);
            await _load();
          },
        ),
      ],
    ),
  );

  @override
  Widget build(BuildContext context) {
    final items = _items;
    return InkstoneScaffold(
      title: 'What I remember',
      showBack: true,
      fallbackRoute: Routes.assistant,
      children: [
        Text(
          'The assistant keeps this notebook by itself while you chat: people, homes, dates, goals, preferences and readings. '
          'It stays on this phone. The parts that look relevant are sent to your chosen AI provider with each question, and a short extra request after each answer updates it. '
          'Edit or delete any line, or turn automatic notes off.',
          style: InkText.body(size: 14, color: AppColors.ivory2),
        ),
        const SizedBox(height: 8),
        ValueListenableBuilder<bool>(
          valueListenable: AutoRemember.enabled,
          builder: (context, on, _) => InkstoneCard(
            padding: const EdgeInsets.fromLTRB(14, 6, 8, 6),
            child: SwitchListTile(
              key: const Key('notebook-auto'),
              contentPadding: EdgeInsets.zero,
              activeThumbColor: AppColors.gold,
              title: Text('Remember automatically', style: InkText.body(size: 16)),
              subtitle: Text(
                on ? 'On. New facts from your chats are added to the notebook.' : 'Off. Nothing new is written; what is here is still used.',
                style: InkText.caption,
              ),
              value: on,
              onChanged: (v) => AutoRemember.set(v),
            ),
          ),
        ),
        if (_error != null) Text(_error!, style: InkText.body(color: AppColors.care)),
        if (items == null && _error == null) const Padding(padding: EdgeInsets.all(20), child: Center(child: CircularProgressIndicator())),
        if (items != null && items.isEmpty && _summary.isEmpty)
          InkstoneCard(
            child: Text(
              'Nothing written down yet. As you chat, the assistant will note lasting things you tell it, and you will see them here.',
              key: const Key('memory-empty'),
              style: InkText.body(size: 15),
            ),
          ),
        if (_summary.isNotEmpty)
          InkstoneCard(
            key: const Key('notebook-summary'),
            title: 'Earlier conversations',
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(_summary, style: InkText.body(size: 15)),
                const SizedBox(height: 6),
                Row(
                  children: [
                    LinkButton(key: const Key('summary-edit'), label: 'Edit', center: false, onPressed: _editSummary),
                    const SizedBox(width: 16),
                    LinkButton(
                      key: const Key('summary-clear'),
                      label: 'Clear',
                      center: false,
                      color: AppColors.care,
                      onPressed: () async {
                        await _book.setSummary('');
                        await _load();
                      },
                    ),
                  ],
                ),
              ],
            ),
          ),
        if (items != null)
          for (final s in NotebookSection.values)
            if (items.any((e) => e.section == s)) ...[
              Padding(
                key: Key('section-${s.name}'),
                padding: const EdgeInsets.fromLTRB(4, 14, 4, 4),
                child: Text(s.label, style: InkText.h2.copyWith(fontSize: 18)),
              ),
              for (final m in items.where((e) => e.section == s)) _entry(m),
            ],
        const SizedBox(height: 12),
        GhostButton(key: const Key('memory-add'), label: 'Add a note', icon: Icons.add, onPressed: _error == null ? _add : null),
        const SizedBox(height: 8),
        GhostButton(key: const Key('notebook-export'), label: 'Export as a text file', icon: Icons.upload_file, onPressed: _error == null ? _export : null),
        const SizedBox(height: 8),
        GhostButton(key: const Key('notebook-import'), label: 'Import a notebook', icon: Icons.download, onPressed: _error == null ? _import : null),
        const SizedBox(height: 8),
        LinkButton(key: const Key('memory-forget'), label: 'Forget everything', color: AppColors.care, onPressed: _error == null ? _forget : null),
      ],
    );
  }
}
