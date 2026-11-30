import 'dart:convert';

import 'assistant_store.dart';

/// The assistant's notebook: a "story bible" about the user's life that the
/// assistant keeps up to date by itself, on this phone. Sections, merging,
/// size limits, what is sent with a question, and the text-file form.

enum NotebookSection {
  people('People', 'Household, relatives and friends, and facts about each'),
  homes('Homes', 'Addresses, facing, rooms, decisions about places'),
  events('Life events and dates', 'Moves, weddings, new jobs, dates that matter'),
  goals('Goals and questions', 'What you want and what you have asked about'),
  preferences('Preferences', 'Likes, dislikes, how you like answers'),
  readings('Readings history', 'Tarot draws and what came of them');

  const NotebookSection(this.label, this.hint);
  final String label;
  final String hint;

  /// How long an assistant-written note lasts without being updated. Pinned
  /// notes and the user's own notes never fade. Null: kept until deleted.
  Duration? get retention => switch (this) {
    readings => const Duration(days: 3),
    goals => const Duration(days: 180),
    _ => null,
  };

  /// Most assistant-written notes kept in this section (newest first).
  int? get maxKept => this == readings ? 10 : null;

  /// Shown under the section heading in What I remember.
  String get retentionLabel => switch (this) {
    readings => 'Tarot draws fade after 3 days. Pin one to keep it.',
    goals => 'Fades after 6 months without mention. Pin to keep.',
    _ => 'Kept until you change or delete it.',
  };

  static NotebookSection? parse(String? raw) {
    final s = (raw ?? '').toLowerCase().trim();
    if (s.isEmpty) return null;
    for (final v in values) {
      if (v.name == s || v.label.toLowerCase() == s) return v;
    }
    if (s.startsWith('person') || s.startsWith('people') || s.startsWith('family')) return people;
    if (s.startsWith('home') || s.startsWith('house') || s.startsWith('propert')) return homes;
    if (s.startsWith('event') || s.startsWith('life') || s.startsWith('date')) return events;
    if (s.startsWith('goal') || s.startsWith('question') || s.startsWith('plan')) return goals;
    if (s.startsWith('pref') || s.startsWith('like')) return preferences;
    if (s.startsWith('reading') || s.startsWith('tarot') || s.startsWith('draw')) return readings;
    return null;
  }
}

/// One line in the notebook.
class NoteEntry {
  const NoteEntry({
    required this.id,
    required this.section,
    required this.subject,
    required this.text,
    required this.pinned,
    required this.source,
    required this.createdAt,
    required this.updatedAt,
  });
  final int id;
  final NotebookSection section;

  /// Who or what it is about ("Jiahui"); may be empty.
  final String subject;
  final String text;
  final bool pinned;

  /// 'auto' (the assistant wrote it) or 'you' (typed or edited by the user).
  final String source;
  final DateTime createdAt;
  final DateTime updatedAt;

  bool get byUser => source == 'you';

  int get size => text.length + subject.length;
}

/// Limits that keep the notebook (and what is sent each time) small.
abstract final class NotebookLimits {
  static const maxNoteChars = 280;
  static const maxPerSection = 60;
  static const maxEntries = 240;
  static const maxTotalChars = 24000;
  static const maxSummaryChars = 1500;

  /// Most characters of notebook sent with one question.
  static const injectBudget = 3500;

  /// Most characters of notebook shown to the extraction step.
  static const extractBudget = 3000;
  static const maxUpsertsPerPass = 8;

  /// Chats kept on the phone once they have been summarised.
  static const keepDigestedChats = 12;

  /// Chats kept at most, even if summarising keeps failing.
  static const keepAnyChats = 30;
}

// ---------------------------------------------------------------------------
// Text helpers

String cleanNoteText(String s) {
  var t = s.replaceAll(RegExp(r'\s+'), ' ').trim();
  t = t.replaceFirst(RegExp(r'^[-*•]\s+'), '');
  if (t.length > NotebookLimits.maxNoteChars) {
    final cut = t.substring(0, NotebookLimits.maxNoteChars);
    final sp = cut.lastIndexOf(' ');
    t = '${(sp > 200 ? cut.substring(0, sp) : cut).trimRight()}…';
  }
  return t;
}

String cleanSubject(String s) {
  var t = s.replaceAll(RegExp(r'[\[\]\n\r]'), ' ').replaceAll(RegExp(r'\s+'), ' ').trim();
  if (t.length > 40) t = t.substring(0, 40).trimRight();
  return t;
}

Set<String> noteWords(String s) => {
  for (final w in s.toLowerCase().split(RegExp(r'[^a-z0-9]+')))
    if (w.length > 1 && !_stop.contains(w)) w,
};

const _stop = {
  'the', 'and', 'for', 'was', 'are', 'has', 'her', 'his', 'she', 'him', 'its', 'with', 'that', 'this', 'from',
  'they', 'their', 'have', 'had', 'user', 'does', 'did', 'not', 'but', 'you', 'your', 'our', 'about', 'what',
  'when', 'how', 'who', 'which', 'would', 'could', 'should', 'into', 'than', 'then', 'also', 'will', 'can',
};

String noteKey(String s) => (noteWords(s).toList()..sort()).join(' ');

double noteSimilarity(String a, String b) {
  final x = noteWords(a), y = noteWords(b);
  if (x.isEmpty || y.isEmpty) return 0;
  final inter = x.intersection(y).length;
  final jaccard = inter / x.union(y).length;
  // One sentence that contains all the words of the other ("lives in Tampines" / "lives in Tampines with her kids").
  final small = x.length < y.length ? x.length : y.length;
  final contained = small >= 3 ? inter / small : 0.0;
  return contained > jaccard ? contained : jaccard;
}

/// Things that must never be written into the notebook, because the notebook
/// is sent to the AI provider: keys, passwords, ID numbers, and full birth dates
/// (the app never sends exact birth dates).
bool looksSensitive(String text) {
  final t = text;
  if (RegExp(r'sk-[A-Za-z0-9_\-\.\*]{4,}').hasMatch(t) || RegExp(r'Bearer\s+[A-Za-z0-9_\-\.]{8,}').hasMatch(t)) return true;
  if (RegExp(r'\b(19|20)\d{2}[-/.]\d{1,2}[-/.]\d{1,2}\b').hasMatch(t)) return true;
  if (RegExp(r'\b\d{1,2}[-/.]\d{1,2}[-/.](19|20)\d{2}\b').hasMatch(t)) return true;
  if (RegExp(
    r'\b(born|birthday|birth date|date of birth|dob)\b[^.]{0,30}\b\d{1,2}(st|nd|rd|th)?\s+(of\s+)?(jan|feb|mar|apr|may|jun|jul|aug|sep|oct|nov|dec)[a-z]*\.?,?\s+(19|20)\d{2}',
    caseSensitive: false,
  ).hasMatch(t)) {
    return true;
  }
  if (RegExp(
    r'\b(born|birthday|birth date|date of birth|dob)\b[^.]{0,30}\b(jan|feb|mar|apr|may|jun|jul|aug|sep|oct|nov|dec)[a-z]*\.?\s+\d{1,2}(st|nd|rd|th)?,?\s+(19|20)\d{2}',
    caseSensitive: false,
  ).hasMatch(t)) {
    return true;
  }
  if (RegExp(r'\b[STFGM]\d{7}[A-Z]\b').hasMatch(t)) return true; // Singapore NRIC / FIN
  if (RegExp(r'(?:\d[ -]?){8,}').hasMatch(t)) return true; // cards, accounts, phone numbers
  if (RegExp(r'\b(password|passcode|pin number|cvv)\b\s*(is|:|=)', caseSensitive: false).hasMatch(t)) return true;
  return false;
}

String _ymd(DateTime d) => '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

const _months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];

/// "29 Nov 2026" for display.
String shortDate(DateTime d) => '${d.day} ${_months[d.month - 1]} ${d.year}';

// ---------------------------------------------------------------------------
// What a note-taking pass proposes

class NoteDraft {
  const NoteDraft({required this.section, required this.subject, required this.text, this.replaces});
  final NotebookSection section;
  final String subject;
  final String text;

  /// Id of an existing note this one updates (a changed fact).
  final int? replaces;
}

class Extraction {
  const Extraction({this.upserts = const [], this.forget = const [], this.summary});
  final List<NoteDraft> upserts;
  final List<int> forget;

  /// A new rolling summary, if the pass was asked for one.
  final String? summary;
}

/// Reads the model's JSON, tolerating code fences and chatter around it.
/// Returns null if there is no usable JSON object.
Extraction? parseExtraction(String raw) {
  var t = raw.trim();
  final a = t.indexOf('{');
  final b = t.lastIndexOf('}');
  if (a < 0 || b <= a) return null;
  t = t.substring(a, b + 1);
  Object? j;
  try {
    j = jsonDecode(t);
  } catch (_) {
    return null;
  }
  if (j is! Map) return null;
  final ups = <NoteDraft>[];
  final list = j['notes'] ?? j['upserts'] ?? j['add'];
  if (list is List) {
    for (final e in list) {
      if (e is! Map) continue;
      final sec = NotebookSection.parse('${e['section'] ?? ''}');
      final text = cleanNoteText('${e['fact'] ?? e['text'] ?? ''}');
      if (sec == null || text.isEmpty) continue;
      final r = e['replaces'];
      ups.add(NoteDraft(
        section: sec,
        subject: cleanSubject('${e['subject'] ?? ''}'),
        text: text,
        replaces: r is int ? r : (r is String ? int.tryParse(r) : null),
      ));
      if (ups.length >= NotebookLimits.maxUpsertsPerPass) break;
    }
  }
  final forget = <int>[];
  final f = j['forget'] ?? j['delete'] ?? j['remove'];
  if (f is List) {
    for (final x in f) {
      final n = x is int ? x : int.tryParse('$x');
      if (n != null) forget.add(n);
    }
  }
  String? summary;
  final s = j['summary'];
  if (s is String && s.trim().isNotEmpty) summary = clipSummary(s);
  return Extraction(upserts: ups, forget: forget, summary: summary);
}

String clipSummary(String s) {
  final t = s.replaceAll(RegExp(r'[ \t]+'), ' ').trim();
  if (t.length <= NotebookLimits.maxSummaryChars) return t;
  final cut = t.substring(0, NotebookLimits.maxSummaryChars);
  final dot = cut.lastIndexOf(RegExp(r'[.!?]\s'));
  return (dot > 800 ? cut.substring(0, dot + 1) : cut).trimRight();
}

/// What a pass changed. [failed] means the model step did not work (never an error to the user).
class NotebookChange {
  const NotebookChange({this.added = const [], this.updated = 0, this.removed = 0, this.skipped = 0, this.failed = false});
  final List<String> added;
  final int updated;
  final int removed;
  final int skipped;
  final bool failed;

  bool get changedAnything => added.isNotEmpty || updated > 0 || removed > 0;
}

/// How one draft was folded in.
enum MergeResult { added, updated, unchanged, skipped }

// ---------------------------------------------------------------------------
// The notebook over the store

class Notebook {
  Notebook(this.store, {DateTime Function()? now}) : _now = now ?? DateTime.now;
  final AssistantStore store;
  final DateTime Function() _now;

  static const _summaryKey = 'summary';

  Future<String> summary() async => (await store.getMeta(_summaryKey)) ?? '';

  Future<void> setSummary(String s) async {
    final t = clipSummary(s);
    await store.setMeta(_summaryKey, t.isEmpty ? null : t);
  }

  Future<List<NoteEntry>> entries() => store.listNotes();

  /// Adds a note or folds it into a matching one. [fromUser] marks it as the
  /// user's own (protected from automatic removal and overwriting).
  Future<MergeResult> addOrMerge(NoteDraft d, {bool fromUser = false, List<NoteEntry>? cache}) async {
    final text = cleanNoteText(d.text);
    if (text.isEmpty) return MergeResult.skipped;
    if (looksSensitive(text) || looksSensitive(d.subject)) return MergeResult.skipped;
    final all = cache ?? await store.listNotes();
    final subject = cleanSubject(d.subject);

    // An explicit update of a note the assistant wrote.
    if (d.replaces != null) {
      final target = all.where((e) => e.id == d.replaces).firstOrNull;
      if (target != null && !target.byUser && !target.pinned && !fromUser) {
        if (noteKey(target.text) != noteKey(text) || target.subject != subject) {
          await store.updateNote(target.id, text: text, subject: subject, section: d.section, touch: _now());
        } else {
          await store.updateNote(target.id, touch: _now());
        }
        return MergeResult.updated;
      }
    }

    // The same fact again, or a close paraphrase.
    for (final e in all) {
      if (e.section != d.section) continue;
      final sameSubject = e.subject.toLowerCase() == subject.toLowerCase() || e.subject.isEmpty || subject.isEmpty;
      if (!sameSubject) continue;
      final same = noteKey(e.text) == noteKey(text);
      if (same || noteSimilarity(e.text, text) >= 0.8) {
        final newer = !e.byUser && !e.pinned && text.length > e.text.length && !same;
        await store.updateNote(
          e.id,
          text: newer ? text : null,
          subject: (e.subject.isEmpty && subject.isNotEmpty) ? subject : null,
          source: fromUser ? 'you' : null,
          touch: _now(),
        );
        return same && !newer ? MergeResult.unchanged : MergeResult.updated;
      }
    }

    await store.insertNote(
      section: d.section,
      subject: subject,
      text: text,
      source: fromUser ? 'you' : 'auto',
      at: _now(),
    );
    return MergeResult.added;
  }

  /// Applies a pass: forgets, updates and adds, then enforces the size limits.
  Future<NotebookChange> apply(Extraction x) async {
    final added = <String>[];
    var updated = 0, removed = 0, skipped = 0;
    var cache = await store.listNotes();
    for (final id in x.forget) {
      final e = cache.where((n) => n.id == id).firstOrNull;
      if (e == null || e.byUser || e.pinned) continue;
      await store.deleteNote(id);
      removed++;
    }
    if (removed > 0) cache = await store.listNotes();
    for (final d in x.upserts) {
      final r = await addOrMerge(d, cache: cache);
      switch (r) {
        case MergeResult.added:
          added.add(d.subject.isEmpty ? cleanNoteText(d.text) : '${cleanSubject(d.subject)}: ${cleanNoteText(d.text)}');
        case MergeResult.updated:
          updated++;
        case MergeResult.skipped:
          skipped++;
        case MergeResult.unchanged:
          break;
      }
      cache = await store.listNotes();
    }
    removed += await enforceBounds();
    removed += await expire();
    return NotebookChange(added: added, updated: updated, removed: removed, skipped: skipped);
  }

  /// Keeps the notebook inside its limits by dropping the oldest notes the
  /// user has not pinned or written (then the oldest of their own). Returns how many went.
  Future<int> enforceBounds() async {
    var removed = 0;
    final all = await store.listNotes();
    // Unpinned only; the assistant's own notes go before the user's; oldest first.
    List<NoteEntry> victims(Iterable<NoteEntry> pool) => [...pool.where((e) => !e.pinned)]..sort((a, b) {
      if (a.byUser != b.byUser) return a.byUser ? 1 : -1;
      return a.updatedAt.compareTo(b.updatedAt);
    });
    Future<void> drop(NoteEntry e) async {
      await store.deleteNote(e.id);
      all.remove(e);
      removed++;
    }

    for (final s in NotebookSection.values) {
      final pool = all.where((e) => e.section == s).toList();
      var over = pool.length - NotebookLimits.maxPerSection;
      for (final e in victims(pool)) {
        if (over <= 0) break;
        await drop(e);
        over--;
      }
    }
    var over = all.length - NotebookLimits.maxEntries;
    for (final e in victims(all)) {
      if (over <= 0) break;
      await drop(e);
      over--;
    }
    var chars = all.fold<int>(0, (a, e) => a + e.size);
    for (final e in victims(all)) {
      if (chars <= NotebookLimits.maxTotalChars) break;
      await drop(e);
      chars -= e.size;
    }
    return removed;
  }

  /// Drops what has faded: assistant-written notes past their section's
  /// [NotebookSection.retention], and readings beyond [NotebookSection.maxKept].
  /// Pinned and user-written notes are never touched. Returns how many went.
  Future<int> expire() async {
    var removed = 0;
    try {
      final now = _now();
      final all = await store.listNotes(); // newest-touched first
      final kept = <NotebookSection, int>{};
      for (final e in all) {
        if (e.pinned || e.byUser) continue;
        final r = e.section.retention;
        final max = e.section.maxKept;
        final tooOld = r != null && now.difference(e.updatedAt) > r;
        final n = kept[e.section] = (kept[e.section] ?? 0) + 1;
        if (tooOld || (max != null && n > max)) {
          await store.deleteNote(e.id);
          removed++;
        }
      }
    } catch (_) {
      // Fading is housekeeping; it never stops an answer.
    }
    return removed;
  }

  /// The notebook as text for the model: whole if it fits, otherwise the parts
  /// that look relevant to [query] plus the summary. Empty if there is nothing.
  /// Faded notes are cleared first, so old tarot draws are never sent.
  Future<String> render(String query, {int budget = NotebookLimits.injectBudget, bool withIds = false}) async {
    await expire();
    return renderNotebook(await store.listNotes(), await summary(), query, budget: budget, withIds: withIds, now: _now());
  }

  // -- text file ------------------------------------------------------------

  Future<String> exportMarkdown() async => notebookToMarkdown(await store.listNotes(), await summary(), _now());

  /// Merges a notebook file into this one. Never deletes. Returns (added, skipped).
  Future<(int, int)> importMarkdown(String text) async {
    final parsed = parseNotebookMarkdown(text);
    var added = 0, skipped = 0;
    var cache = await store.listNotes();
    for (final p in parsed.entries) {
      final r = await addOrMerge(
        NoteDraft(section: p.section, subject: p.subject, text: p.text),
        fromUser: true,
        cache: cache,
      );
      if (r == MergeResult.added) {
        added++;
      } else if (r == MergeResult.skipped) {
        skipped++;
      }
      cache = await store.listNotes();
    }
    if (parsed.summary.isNotEmpty && (await summary()).isEmpty) await setSummary(parsed.summary);
    await enforceBounds();
    return (added, skipped);
  }
}

// ---------------------------------------------------------------------------
// Rendering for the model

double _relevance(NoteEntry e, Set<String> q, DateTime now) {
  final w = noteWords('${e.subject} ${e.text}');
  var score = q.intersection(w).length * 3.0;
  if (e.subject.isNotEmpty && q.contains(e.subject.toLowerCase())) score += 3;
  if (e.pinned) score += 6;
  final days = now.difference(e.updatedAt).inDays.clamp(0, 365);
  score += (365 - days) / 365; // fresher notes win ties
  return score;
}

String renderNotebook(
  List<NoteEntry> entries,
  String summary,
  String query, {
  int budget = NotebookLimits.injectBudget,
  bool withIds = false,
  DateTime? now,
}) {
  if (entries.isEmpty && summary.trim().isEmpty) return '';
  final when = now ?? DateTime.now();
  String line(NoteEntry e) {
    final subj = e.subject.isEmpty ? '' : '${e.subject}: ';
    return '- ${withIds ? '[${e.id}] ' : ''}$subj${e.text} (noted ${_ymd(e.updatedAt)})';
  }

  final sumText = summary.trim().isEmpty ? '' : 'Earlier conversations, in short: ${summary.trim()}';
  final total = entries.fold<int>(0, (a, e) => a + line(e).length + 1) + sumText.length;
  var chosen = entries;
  var trimmed = false;
  if (total > budget) {
    trimmed = true;
    final q = noteWords(query);
    final scored = [for (final e in entries) (e, _relevance(e, q, when))]..sort((a, b) => b.$2.compareTo(a.$2));
    var left = budget - (sumText.length > 1200 ? 1200 : sumText.length) - 120;
    final pick = <NoteEntry>[];
    for (final (e, _) in scored) {
      final n = line(e).length + 1;
      if (n > left) continue;
      pick.add(e);
      left -= n;
    }
    chosen = pick;
  }
  final buf = StringBuffer();
  if (sumText.isNotEmpty) {
    buf.writeln(sumText.length > 1200 && trimmed ? '${sumText.substring(0, 1200).trimRight()}…' : sumText);
    buf.writeln();
  }
  for (final s in NotebookSection.values) {
    final list = chosen.where((e) => e.section == s).toList()..sort((a, b) => a.createdAt.compareTo(b.createdAt));
    if (list.isEmpty) continue;
    buf.writeln('## ${s.label}');
    for (final e in list) {
      buf.writeln(line(e));
    }
  }
  if (trimmed) buf.writeln('\n(Only the parts of the notebook that look relevant to this question are shown.)');
  return buf.toString().trimRight();
}

// ---------------------------------------------------------------------------
// The text file

String notebookToMarkdown(List<NoteEntry> entries, String summary, DateTime now) {
  final b = StringBuffer();
  b.writeln('# Notebook');
  b.writeln('Kept on this phone by the assistant. You can edit this file and import it again.');
  b.writeln('Exported ${_ymd(now)}.');
  b.writeln();
  b.writeln('## Summary');
  b.writeln(summary.trim().isEmpty ? '(none yet)' : summary.trim());
  for (final s in NotebookSection.values) {
    final list = entries.where((e) => e.section == s).toList()..sort((a, b) => a.createdAt.compareTo(b.createdAt));
    b.writeln();
    b.writeln('## ${s.label}');
    if (list.isEmpty) {
      b.writeln('(nothing yet)');
      continue;
    }
    for (final e in list) {
      final subj = e.subject.isEmpty ? '' : '[${e.subject}] ';
      b.writeln('- $subj${e.text} <!-- noted ${_ymd(e.updatedAt)}${e.pinned ? '; pinned' : ''} -->');
    }
  }
  return b.toString();
}

class ParsedEntry {
  const ParsedEntry(this.section, this.subject, this.text);
  final NotebookSection section;
  final String subject;
  final String text;
}

class ParsedNotebook {
  const ParsedNotebook(this.summary, this.entries);
  final String summary;
  final List<ParsedEntry> entries;
}

final _bullet = RegExp(r'^\s*[-*]\s+(?:\[([^\]]*)\]\s*)?(.*?)\s*(?:<!--.*?-->)?\s*$');

/// Reads the file written by [notebookToMarkdown] (or something like it).
/// Lines under an unknown heading are ignored.
ParsedNotebook parseNotebookMarkdown(String text) {
  NotebookSection? section;
  var inSummary = false;
  final sum = <String>[];
  final out = <ParsedEntry>[];
  for (final raw in text.split('\n')) {
    final line = raw.trimRight();
    if (line.startsWith('## ')) {
      final name = line.substring(3).trim();
      inSummary = name.toLowerCase() == 'summary';
      section = inSummary ? null : NotebookSection.parse(name);
      continue;
    }
    if (line.startsWith('#')) {
      inSummary = false;
      section = null;
      continue;
    }
    if (inSummary) {
      final t = line.trim();
      if (t.isNotEmpty && t != '(none yet)') sum.add(t);
      continue;
    }
    if (section == null) continue;
    final m = _bullet.firstMatch(line);
    if (m == null) continue;
    final body = (m.group(2) ?? '').trim();
    if (body.isEmpty || body == '(nothing yet)') continue;
    out.add(ParsedEntry(section, cleanSubject(m.group(1) ?? ''), body));
  }
  return ParsedNotebook(sum.join(' '), out);
}
