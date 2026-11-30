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

/// "What I remember": the assistant's notebook about you, kept on this phone.
/// The assistant writes it by itself; here you can read, edit, delete, export,
/// import, or forget everything.
class MemoryScreen extends StatefulWidget {
  const MemoryScreen({super.key, this.store});

  /// Tests inject an in-memory store.
  final AssistantStore? store;

  @override
  State<MemoryScreen> createState() => _MemoryScreenState();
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

  ShapeBorder get _dialogShape => RoundedRectangleBorder(borderRadius: BorderRadius.circular(20), side: const BorderSide(color: AppColors.gold));

  /// Add or edit one note. Returns the draft the user saved, or null.
  Future<NoteDraft?> _editNote({NoteEntry? existing}) {
    var section = existing?.section ?? NotebookSection.people;
    final subject = TextEditingController(text: existing?.subject ?? '');
    final text = TextEditingController(text: existing?.text ?? '');
    return showDialog<NoteDraft>(
      context: context,
      barrierColor: AppColors.scrim,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setD) => Dialog(
          backgroundColor: AppColors.panel,
          shape: _dialogShape,
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(20),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(existing == null ? 'Add a note' : 'Edit note', style: InkText.h2),
                const SizedBox(height: 10),
                DropdownButtonFormField<NotebookSection>(
                  key: const Key('memory-section'),
                  isExpanded: true,
                  initialValue: section,
                  dropdownColor: AppColors.panel,
                  items: [for (final s in NotebookSection.values) DropdownMenuItem(value: s, child: Text(s.label, style: InkText.body(size: 15)))],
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
                  decoration: const InputDecoration(hintText: 'For example: likes quiet, soft colours'),
                ),
                const SizedBox(height: 8),
                MidnightButton(
                  key: const Key('memory-save'),
                  label: 'Save',
                  onPressed: () => Navigator.of(ctx).pop(NoteDraft(section: section, subject: subject.text, text: text.text)),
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

  bool _refuseSensitive(NoteDraft d) {
    if (looksSensitive(d.text) || looksSensitive(d.subject)) {
      showInkSnack(context, 'That looks like a password, key, ID number or exact birth date, so it was not saved. The notebook is sent to your AI provider.');
      return true;
    }
    return false;
  }

  Future<void> _add() async {
    final d = await _editNote();
    if (d == null || d.text.trim().isEmpty || _refuseSensitive(d)) return;
    await _book.addOrMerge(d, fromUser: true);
    await _load();
  }

  Future<void> _edit(NoteEntry e) async {
    final d = await _editNote(existing: e);
    if (d == null || d.text.trim().isEmpty || _refuseSensitive(d)) return;
    await _store.updateNote(
      e.id,
      text: cleanNoteText(d.text),
      subject: cleanSubject(d.subject),
      section: d.section,
      source: 'you',
      touch: DateTime.now(),
    );
    await _load();
  }

  Future<void> _editSummary() async {
    final c = TextEditingController(text: _summary);
    final t = await showDialog<String>(
      context: context,
      barrierColor: AppColors.scrim,
      builder: (ctx) => Dialog(
        backgroundColor: AppColors.panel,
        shape: _dialogShape,
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('Edit summary', style: InkText.h2),
              const SizedBox(height: 10),
              TextField(
                key: const Key('summary-text'),
                controller: c,
                autofocus: true,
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
    if (t == null) return;
    if (looksSensitive(t)) {
      if (mounted) showInkSnack(context, 'That looks like a password, key, ID number or exact birth date, so it was not saved.');
      return;
    }
    await _book.setSummary(t);
    await _load();
  }

  Future<void> _export() async {
    try {
      final md = await _book.exportMarkdown();
      await NotebookFiles.write(md);
      if (!mounted) return;
      await showDialog<void>(
        context: context,
        barrierColor: AppColors.scrim,
        builder: (ctx) => Dialog(
          backgroundColor: AppColors.panel,
          shape: _dialogShape,
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(20),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('Notebook saved', style: InkText.h2),
                const SizedBox(height: 8),
                Text(
                  'A plain text copy is saved inside the app on this phone as ${NotebookFiles.fileName}. Here is what it says.',
                  style: InkText.body(size: 14, color: AppColors.ivory2),
                ),
                const SizedBox(height: 8),
                ConstrainedBox(
                  constraints: const BoxConstraints(maxHeight: 260),
                  child: SingleChildScrollView(child: SelectableText(md, key: const Key('export-text'), style: InkText.body(size: 13))),
                ),
                const SizedBox(height: 12),
                GhostButton(
                  key: const Key('export-share'),
                  label: 'Share the text',
                  icon: Icons.ios_share,
                  onPressed: () async {
                    try {
                      await Share.share(md, subject: 'My notebook');
                    } catch (_) {}
                  },
                ),
                const SizedBox(height: 8),
                MidnightButton(key: const Key('export-done'), label: 'Done', onPressed: () => Navigator.of(ctx).pop()),
              ],
            ),
          ),
        ),
      );
    } catch (_) {
      if (mounted) showInkSnack(context, 'Could not save the notebook file.');
    }
  }

  Future<void> _import() async {
    final c = TextEditingController();
    final text = await showDialog<String>(
      context: context,
      barrierColor: AppColors.scrim,
      builder: (ctx) => Dialog(
        backgroundColor: AppColors.panel,
        shape: _dialogShape,
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('Import a notebook', style: InkText.h2),
              const SizedBox(height: 8),
              Text(
                'Paste notebook text, or load the saved ${NotebookFiles.fileName}. Notes are added to what is already here; nothing is deleted.',
                style: InkText.body(size: 14, color: AppColors.ivory2),
              ),
              const SizedBox(height: 8),
              TextField(key: const Key('import-text'), controller: c, minLines: 4, maxLines: 8, style: InkText.body(size: 13)),
              const SizedBox(height: 8),
              GhostButton(
                key: const Key('import-load-file'),
                label: 'Load the saved file',
                onPressed: () async {
                  final t = await NotebookFiles.read();
                  c.text = t ?? '';
                  if (t == null && ctx.mounted) showInkSnack(ctx, 'There is no saved notebook file yet.');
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
    if (text == null || text.trim().isEmpty) return;
    final (added, skipped) = await _book.importMarkdown(text);
    await _load();
    if (mounted) {
      showInkSnack(context, skipped > 0 ? 'Imported $added notes. $skipped were left out (they looked sensitive).' : 'Imported $added notes.');
    }
  }

  Future<void> _forget() async {
    final ok = await showDialog<bool>(
      context: context,
      barrierColor: AppColors.scrim,
      builder: (ctx) => Dialog(
        backgroundColor: AppColors.panel,
        shape: _dialogShape,
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('Forget everything', style: InkText.h2),
              const SizedBox(height: 8),
              Text(
                'This deletes the whole notebook (and its saved text file), all chats with the assistant and any answer reports from this phone. Your profiles, homes and AI settings stay. This cannot be undone.',
                style: InkText.body(),
              ),
              const SizedBox(height: 12),
              DangerButton(key: const Key('forget-confirm'), label: 'Forget everything', onPressed: () => Navigator.of(ctx).pop(true)),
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

  Widget _entry(NoteEntry m) {
    return InkstoneCard(
      key: Key('memory-${m.id}'),
      padding: const EdgeInsets.fromLTRB(14, 10, 6, 10),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (m.subject.isNotEmpty) Text(m.subject, style: InkText.body(size: 13, color: AppColors.gold2, weight: FontWeight.w600)),
                Text(m.text, style: InkText.body(size: 15)),
                const SizedBox(height: 2),
                Text('${m.byUser ? 'Added by you' : 'Noted by the assistant'}, ${shortDate(m.updatedAt)}', style: InkText.caption),
              ],
            ),
          ),
          IconButton(
            key: Key('pin-${m.id}'),
            tooltip: m.pinned ? 'Unpin' : 'Pin (always sent, never auto-removed)',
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
              if (!mounted) return;
              showUndoSnack(context, 'Note deleted.', () async {
                await _store.insertNote(
                  section: m.section,
                  subject: m.subject,
                  text: m.text,
                  pinned: m.pinned,
                  source: m.source,
                  at: m.createdAt,
                );
                await _load();
              });
            },
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final items = _items;
    final empty = items != null && items.isEmpty && _summary.isEmpty;
    return InkstoneScaffold(
      title: 'What I remember',
      showBack: true,
      fallbackRoute: Routes.assistant,
      children: [
        Text(
          'The assistant keeps this notebook by itself, like the notes a writer keeps about their characters, so you do not have to repeat yourself. It stays on this phone. The parts that look relevant are sent to your chosen AI provider with each question. You can edit or delete anything here.',
          style: InkText.body(size: 14, color: AppColors.ivory2),
        ),
        const SizedBox(height: 4),
        ValueListenableBuilder<bool>(
          valueListenable: AutoRemember.enabled,
          builder: (context, on, _) => SwitchListTile(
            key: const Key('notebook-auto'),
            contentPadding: EdgeInsets.zero,
            title: Text('Remember automatically', style: InkText.body(size: 16)),
            subtitle: Text(
              on ? 'After each answer, one extra request to your provider updates the notebook.' : 'Off: nothing new is noted. What is below is still used.',
              style: InkText.caption,
            ),
            value: on,
            onChanged: (v) => AutoRemember.set(v),
          ),
        ),
        if (_error != null) Text(_error!, style: InkText.body(color: AppColors.care)),
        if (items == null && _error == null) const Padding(padding: EdgeInsets.all(20), child: Center(child: CircularProgressIndicator())),
        if (empty)
          InkstoneCard(
            child: Text(
              'Nothing noted yet. As you chat, the assistant will write down lasting things you tell it: who lives with you, your home, dates, goals and past readings.',
              key: const Key('memory-empty'),
              style: InkText.body(size: 15),
            ),
          ),
        if (_summary.isNotEmpty)
          InkstoneCard(
            key: const Key('notebook-summary'),
            padding: const EdgeInsets.fromLTRB(14, 10, 6, 10),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('Earlier conversations, in short', style: InkText.body(size: 13, color: AppColors.gold2, weight: FontWeight.w600)),
                      const SizedBox(height: 2),
                      Text(_summary, style: InkText.body(size: 15)),
                    ],
                  ),
                ),
                IconButton(
                  key: const Key('summary-edit'),
                  tooltip: 'Edit summary',
                  icon: const Icon(Icons.edit_outlined, color: AppColors.gold, size: 20),
                  onPressed: _editSummary,
                ),
                IconButton(
                  key: const Key('summary-clear'),
                  tooltip: 'Clear summary',
                  icon: const Icon(Icons.delete_outline, color: AppColors.care, size: 20),
                  onPressed: () async {
                    final before = await _book.summary();
                    await _book.setSummary('');
                    await _load();
                    if (!mounted) return;
                    showUndoSnack(context, 'Summary cleared.', () async {
                      await _book.setSummary(before);
                      await _load();
                    });
                  },
                ),
              ],
            ),
          ),
        if (items != null)
          for (final s in NotebookSection.values)
            if (items.any((e) => e.section == s)) ...[
              Padding(
                key: Key('section-${s.name}'),
                padding: const EdgeInsets.only(top: 12, bottom: 4),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(s.label, style: InkText.section),
                    Text(s.retentionLabel, key: Key('retention-${s.name}'), style: InkText.caption),
                  ],
                ),
              ),
              for (final m in items.where((e) => e.section == s)) _entry(m),
            ],
        const SizedBox(height: 12),
        GhostButton(key: const Key('memory-add'), label: 'Add a note', icon: Icons.add, onPressed: _error == null ? _add : null),
        const SizedBox(height: 8),
        GhostButton(key: const Key('notebook-export'), label: 'Save as a text file', icon: Icons.description_outlined, onPressed: _error == null ? _export : null),
        const SizedBox(height: 8),
        GhostButton(key: const Key('notebook-import'), label: 'Import from text', icon: Icons.upload_file, onPressed: _error == null ? _import : null),
        const SizedBox(height: 8),
        LinkButton(key: const Key('memory-forget'), label: 'Forget everything', color: AppColors.care, onPressed: _error == null ? _forget : null),
      ],
    );
  }
}
