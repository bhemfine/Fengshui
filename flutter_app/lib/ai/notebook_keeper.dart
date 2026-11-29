import 'dart:async';

import 'package:flutter/foundation.dart' show ValueNotifier;

import '../data/local_store.dart';
import 'ai_client.dart';
import 'assistant_store.dart';
import 'notebook.dart';

/// "Remember automatically": a background step after each answer, and when a
/// chat ends, that asks the chosen AI to update the notebook. It never blocks
/// the chat and never throws: if the AI cannot be reached or answers badly the
/// notebook just stays as it was.
class AutoRemember {
  AutoRemember._();
  static const _key = 'ai.auto_remember.v1';

  /// On by default.
  static final ValueNotifier<bool> enabled = ValueNotifier<bool>(true);

  static Future<void> load() async {
    final v = await LocalStore.instance.loadBool(_key);
    enabled.value = v ?? true;
  }

  static Future<void> set(bool on) async {
    enabled.value = on;
    await LocalStore.instance.saveBool(_key, on);
  }
}

/// Marker the tests (and logs) can use to tell a note-taking request from an answer.
const notebookKeeperMarker = 'NOTEBOOK KEEPER';

String extractionSystemPrompt({required bool endOfChat}) => '''You are the $notebookKeeperMarker for a feng shui and fortune assistant. You keep a private notebook about the user, like a novelist's story bible, so the assistant can remember across chats. You do not talk to the user.

Read the NOTEBOOK and the conversation, then reply with ONE JSON object and nothing else:
{"notes":[{"section":"people|homes|events|goals|preferences|readings","subject":"who or what, or empty","fact":"one short plain sentence","replaces":null}],"forget":[],"summary":null}

Sections: people (household, relatives, friends and facts about each), homes (addresses, facing direction, rooms, moving or buying decisions), events (life events and dates that matter: moves, weddings, new jobs, exams), goals (what the user wants, questions they keep asking about), preferences (likes, dislikes, how they like answers), readings (tarot draws and what the user thought of them).

Rules:
- Only note lasting facts the USER stated, or readings and decisions in this exchange. Never note guesses, the assistant's own advice, or anything the app calculated (it recalculates those).
- One short sentence per fact, at most 25 words, at most ${NotebookLimits.maxUpsertsPerPass} notes. If nothing is worth keeping, use an empty list.
- If a fact changes or repeats one already in the NOTEBOOK, give "replaces" the id in brackets instead of adding a duplicate. If the user says something in the notebook is no longer true, put its id in "forget".
- NEVER write: exact birth dates (a year alone or an age is fine), passwords, API keys, ID, card or account numbers, or health diagnoses. Do not store anything the user asked you to forget.
- "summary": ${endOfChat ? 'REQUIRED. Rewrite the rolling summary so it covers the EARLIER SUMMARY plus this conversation: topics, decisions, open questions. Keep what still matters, drop what is stale, at most 1200 characters, plain text.' : 'always null.'}
- Output JSON only, no markdown, no commentary.''';

/// Runs the note-taking steps. Calls are queued one at a time so each sees the
/// notebook as the one before left it.
class NotebookKeeper {
  NotebookKeeper({
    required this.store,
    required this.client,
    DateTime Function()? now,
    Duration? timeout,
  }) : timeout = timeout ?? defaultTimeout,
       _now = now ?? DateTime.now,
       notebook = Notebook(store, now: now);

  final AssistantStore store;
  final AiClient client;
  final DateTime Function() _now;
  final Duration? timeout;

  /// How long one note-taking request may take. Null means no limit (tests that must not leave timers).
  static Duration? defaultTimeout = const Duration(seconds: 75);
  final Notebook notebook;

  /// One queue per store, so a stuck job in one place never blocks another.
  static final Expando<Future<void>> _tails = Expando<Future<void>>();

  Future<T> _queued<T>(Future<T> Function() job) {
    final done = Completer<T>();
    final tail = _tails[store] ?? Future<void>.value();
    _tails[store] = tail.then((_) async {
      try {
        done.complete(await job());
      } catch (e, st) {
        done.completeError(e, st);
      }
    });
    return done.future;
  }

  String _today() {
    final n = _now();
    return '${n.year}-${n.month.toString().padLeft(2, '0')}-${n.day.toString().padLeft(2, '0')}';
  }

  Future<String> _ask(String system, String user) {
    final f = client.chat(system: system, messages: [ChatTurn('user', user)], maxTokens: 900).join();
    final t = timeout;
    return t == null ? f : f.timeout(t);
  }

  /// After one answer. [readings] are tarot draws the app made for the answer;
  /// they are noted directly, so they are kept even if the AI step fails.
  Future<NotebookChange> afterTurn(
    int chatId,
    String question,
    String answer, {
    List<String> readings = const [],
  }) => _queued(() async {
    var added = <String>[];
    var updated = 0, removed = 0, skipped = 0;
    try {
      if (readings.isNotEmpty) {
        final c = await notebook.apply(Extraction(upserts: [
          for (final r in readings) NoteDraft(section: NotebookSection.readings, subject: '', text: r),
        ]));
        added = [...c.added];
        updated += c.updated;
        skipped += c.skipped;
      }
    } catch (_) {}
    try {
      final context = await notebook.render('$question $answer', budget: NotebookLimits.extractBudget, withIds: true);
      final prompt = StringBuffer()
        ..writeln('TODAY: ${_today()}')
        ..writeln()
        ..writeln('NOTEBOOK:')
        ..writeln(context.isEmpty ? '(empty)' : context)
        ..writeln()
        ..writeln('LATEST EXCHANGE:')
        ..writeln('User: ${_clip(question, 1500)}')
        ..writeln('Assistant: ${_clip(answer, 1500)}');
      final raw = await _ask(extractionSystemPrompt(endOfChat: false), prompt.toString());
      final x = parseExtraction(raw);
      if (x == null) return NotebookChange(added: added, updated: updated, removed: removed, skipped: skipped, failed: true);
      final c = await notebook.apply(Extraction(upserts: x.upserts, forget: x.forget));
      added = [...added, ...c.added];
      updated += c.updated;
      removed += c.removed;
      skipped += c.skipped;
      return NotebookChange(added: added, updated: updated, removed: removed, skipped: skipped);
    } catch (_) {
      return NotebookChange(added: added, updated: updated, removed: removed, skipped: skipped, failed: true);
    }
  });

  /// When a chat ends: fold it into the rolling summary, catch anything missed,
  /// mark it digested and trim old chats. Returns false if it could not be done
  /// (it is tried again next time).
  Future<bool> endChat(int chatId) => _queued(() async {
    try {
      final msgs = await store.messages(chatId);
      if (!msgs.any((m) => m.role == 'user')) {
        await store.markChatDigested(chatId);
        return true;
      }
      final transcript = StringBuffer();
      for (final m in msgs) {
        transcript.writeln('${m.role == 'user' ? 'User' : 'Assistant'}: ${_clip(m.body, 700)}');
      }
      final text = transcript.toString();
      final tail = text.length > 7000 ? text.substring(text.length - 7000) : text;
      final before = await notebook.summary();
      final context = await notebook.render(tail, budget: NotebookLimits.extractBudget, withIds: true);
      final prompt = StringBuffer()
        ..writeln('TODAY: ${_today()}')
        ..writeln()
        ..writeln('EARLIER SUMMARY: ${before.isEmpty ? '(none)' : before}')
        ..writeln()
        ..writeln('NOTEBOOK:')
        ..writeln(context.isEmpty ? '(empty)' : context)
        ..writeln()
        ..writeln('CONVERSATION THAT JUST ENDED:')
        ..write(tail);
      final raw = await _ask(extractionSystemPrompt(endOfChat: true), prompt.toString());
      final x = parseExtraction(raw);
      if (x == null || x.summary == null) return false;
      await notebook.apply(Extraction(upserts: x.upserts, forget: x.forget));
      await notebook.setSummary(x.summary!);
      await store.markChatDigested(chatId);
      await store.pruneChats(
        keepDigested: NotebookLimits.keepDigestedChats,
        keepAny: NotebookLimits.keepAnyChats,
        protect: chatId,
      );
      return true;
    } catch (_) {
      return false;
    }
  });

  /// Chats that were left without being summarised (the app was closed). A few
  /// at a time, oldest first.
  Future<int> digestPending({int? except, int limit = 3}) async {
    var done = 0;
    try {
      final ids = await store.undigestedChats(except: except);
      for (final id in ids.take(limit)) {
        if (await endChat(id)) done++;
      }
    } catch (_) {}
    return done;
  }

  static String _clip(String s, int n) => s.length <= n ? s : '${s.substring(0, n)}…';
}
