// The automatic notebook: reading the model's JSON, merging, size limits,
// what is sent with a question, the text file, and the keeper with a mocked provider.
import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:inkstone/ai/ai_client.dart';
import 'package:inkstone/ai/notebook.dart';
import 'package:inkstone/ai/notebook_keeper.dart';

import 'helpers/ai_fakes.dart';

final _t0 = DateTime(2026, 11, 29, 10);

String _json(List<Map<String, Object?>> notes, {List<int> forget = const [], String? summary}) =>
    jsonEncode({'notes': notes, 'forget': forget, 'summary': summary});

Map<String, Object?> _n(String section, String subject, String fact, {int? replaces}) =>
    {'section': section, 'subject': subject, 'fact': fact, 'replaces': replaces};

void main() {
  late FakeAssistantStore store;
  late Notebook book;
  var clock = _t0;

  setUp(() {
    store = FakeAssistantStore();
    clock = _t0;
    book = Notebook(store, now: () => clock);
  });

  group('reading the extraction', () {
    test('plain JSON', () {
      final x = parseExtraction(_json([_n('people', 'Jiahui', 'Likes quiet colours')], summary: 'Talked about colours.'))!;
      expect(x.upserts.single.section, NotebookSection.people);
      expect(x.upserts.single.subject, 'Jiahui');
      expect(x.upserts.single.text, 'Likes quiet colours');
      expect(x.summary, 'Talked about colours.');
    });

    test('code fences and chatter around the JSON are tolerated', () {
      final raw = 'Sure! Here you go:\n```json\n${_json([_n('Life events', '', 'Moving in March')])}\n```\nDone.';
      final x = parseExtraction(raw)!;
      expect(x.upserts.single.section, NotebookSection.events);
    });

    test('section names and aliases', () {
      expect(NotebookSection.parse('Homes'), NotebookSection.homes);
      expect(NotebookSection.parse('goals and questions'), NotebookSection.goals);
      expect(NotebookSection.parse('tarot'), NotebookSection.readings);
      expect(NotebookSection.parse('family'), NotebookSection.people);
      expect(NotebookSection.parse('nonsense'), isNull);
    });

    test('unknown sections and empty facts are dropped; ids may be strings', () {
      final raw = jsonEncode({
        'notes': [
          {'section': 'weather', 'fact': 'Sunny'},
          {'section': 'people', 'fact': '   '},
          {'section': 'people', 'subject': 'Ah Ma', 'fact': 'Lives in Bedok', 'replaces': '7'},
        ],
        'forget': ['3', 4, 'x'],
      });
      final x = parseExtraction(raw)!;
      expect(x.upserts.length, 1);
      expect(x.upserts.single.replaces, 7);
      expect(x.forget, [3, 4]);
    });

    test('at most eight notes per pass', () {
      final x = parseExtraction(_json([for (var i = 0; i < 20; i++) _n('goals', '', 'Goal number $i')]))!;
      expect(x.upserts.length, NotebookLimits.maxUpsertsPerPass);
    });

    test('garbage is null, not an exception', () {
      expect(parseExtraction('no json at all'), isNull);
      expect(parseExtraction('{"notes": [oops'), isNull);
      expect(parseExtraction('[1,2,3]'), isNull);
      expect(parseExtraction(''), isNull);
    });

    test('a long summary is cut at a sentence', () {
      final long = '${'A short sentence about a move. ' * 80}tail without end';
      final x = parseExtraction(_json([], summary: long))!;
      expect(x.summary!.length, lessThanOrEqualTo(NotebookLimits.maxSummaryChars));
      expect(x.summary!.endsWith('.'), isTrue);
    });
  });

  group('never written down', () {
    test('keys, IDs, passwords and full birth dates', () {
      for (final bad in [
        'API key is sk-ant-abcdef123456',
        'Her NRIC is S1234567A',
        'Card 4111 1111 1111 1111',
        'The password is hunter2',
        'Born 12 March 1990',
        'Jiahui was born on 1990-03-12',
        'Date of birth: 12/03/1990',
        'Birthday is March 12, 1990',
      ]) {
        expect(looksSensitive(bad), isTrue, reason: bad);
      }
    });

    test('ordinary facts pass, including a birth year or an age', () {
      for (final ok in [
        'Born in 1990, a Metal Horse',
        'Is 34 years old',
        'Moving on 12 March',
        'Lives at Block 123 Tampines Street 11',
        'Unit is #12-345',
      ]) {
        expect(looksSensitive(ok), isFalse, reason: ok);
      }
    });

    test('merge skips them', () async {
      final r = await book.apply(Extraction(upserts: [
        const NoteDraft(section: NotebookSection.people, subject: 'Jiahui', text: 'Born 12 March 1990'),
        const NoteDraft(section: NotebookSection.people, subject: 'Jiahui', text: 'Likes jazz'),
      ]));
      expect(r.skipped, 1);
      expect(r.added, ['Jiahui: Likes jazz']);
      expect((await store.listNotes()).length, 1);
    });
  });

  group('merging', () {
    test('adds, then recognises the same fact and a close paraphrase', () async {
      await book.apply(Extraction(upserts: [const NoteDraft(section: NotebookSection.homes, subject: '', text: 'Flat in Tampines faces south-east')]));
      clock = _t0.add(const Duration(days: 2));
      final r = await book.apply(Extraction(upserts: [
        const NoteDraft(section: NotebookSection.homes, subject: '', text: 'flat in Tampines faces SOUTH-EAST!'),
        const NoteDraft(section: NotebookSection.homes, subject: '', text: 'The flat in Tampines faces south east'),
      ]));
      expect(r.added, isEmpty);
      final all = await store.listNotes();
      expect(all.length, 1);
      expect(all.single.updatedAt, clock, reason: 'seen again, so refreshed');
      expect(all.single.createdAt, _t0);
    });

    test('different facts about different people stay separate', () async {
      await book.apply(Extraction(upserts: [
        const NoteDraft(section: NotebookSection.people, subject: 'Jiahui', text: 'Works night shifts'),
        const NoteDraft(section: NotebookSection.people, subject: 'Boon Eng', text: 'Works night shifts'),
      ]));
      expect((await store.listNotes()).length, 2);
    });

    test('a replaced fact is updated in place', () async {
      await book.apply(Extraction(upserts: [const NoteDraft(section: NotebookSection.events, subject: '', text: 'Moving house in March')]));
      final id = (await store.listNotes()).single.id;
      await book.apply(Extraction(upserts: [NoteDraft(section: NotebookSection.events, subject: '', text: 'Moving house in June instead', replaces: id)]));
      final all = await store.listNotes();
      expect(all.length, 1);
      expect(all.single.text, 'Moving house in June instead');
      expect(all.single.id, id);
    });

    test('the assistant cannot overwrite or delete what the user wrote or pinned', () async {
      final mine = await store.insertNote(section: NotebookSection.people, subject: 'Jiahui', text: 'Allergic to incense', source: 'you');
      final pinned = await store.insertNote(section: NotebookSection.goals, subject: '', text: 'Buy a home by 2028', pinned: true);
      await book.apply(Extraction(
        upserts: [NoteDraft(section: NotebookSection.people, subject: 'Jiahui', text: 'Loves incense every day', replaces: mine)],
        forget: [mine, pinned],
      ));
      final all = await store.listNotes();
      expect(all.any((e) => e.id == mine && e.text == 'Allergic to incense'), isTrue);
      expect(all.any((e) => e.id == pinned), isTrue);
    });

    test('forget removes the assistant\'s own note', () async {
      await book.apply(Extraction(upserts: [const NoteDraft(section: NotebookSection.preferences, subject: '', text: 'Likes long answers')]));
      final id = (await store.listNotes()).single.id;
      final r = await book.apply(Extraction(forget: [id]));
      expect(r.removed, 1);
      expect(await store.listNotes(), isEmpty);
    });

    test('long text is cut to the limit', () async {
      await book.apply(Extraction(upserts: [NoteDraft(section: NotebookSection.goals, subject: '', text: 'word ' * 200)]));
      expect((await store.listNotes()).single.text.length, lessThanOrEqualTo(NotebookLimits.maxNoteChars + 1));
    });
  });

  group('size limits', () {
    Future<void> fill(NotebookSection s, int n, {String prefix = 'fact', String source = 'auto'}) async {
      for (var i = 0; i < n; i++) {
        clock = clock.add(const Duration(minutes: 1));
        await store.insertNote(section: s, subject: '', text: '$prefix ${s.name} item$i unique${i * 7919}', source: source, at: clock);
      }
    }

    test('a section never holds more than the cap; the oldest go first', () async {
      await fill(NotebookSection.goals, NotebookLimits.maxPerSection + 10);
      final removed = await book.enforceBounds();
      expect(removed, 10);
      final goals = (await store.listNotes()).where((e) => e.section == NotebookSection.goals).toList();
      expect(goals.length, NotebookLimits.maxPerSection);
      expect(goals.any((e) => e.text.contains('item0 ')), isFalse);
      expect(goals.any((e) => e.text.contains('item${NotebookLimits.maxPerSection + 9} ')), isTrue);
    });

    test('pinned notes and the user\'s own notes outlast the assistant\'s', () async {
      await store.insertNote(section: NotebookSection.people, subject: '', text: 'pinned oldest', pinned: true, at: _t0.subtract(const Duration(days: 400)));
      await store.insertNote(section: NotebookSection.people, subject: '', text: 'mine older', source: 'you', at: _t0.subtract(const Duration(days: 300)));
      await fill(NotebookSection.people, NotebookLimits.maxPerSection);
      await book.enforceBounds();
      final t = [for (final e in await store.listNotes()) e.text];
      expect(t, contains('pinned oldest'));
      expect(t, contains('mine older'));
      expect(t.length, NotebookLimits.maxPerSection);
    });

    test('the whole notebook is bounded in entries', () async {
      for (final s in NotebookSection.values) {
        await fill(s, NotebookLimits.maxPerSection);
      }
      await book.enforceBounds();
      expect((await store.listNotes()).length, lessThanOrEqualTo(NotebookLimits.maxEntries));
    });

    test('and in total characters', () async {
      for (final s in NotebookSection.values) {
        for (var i = 0; i < 50; i++) {
          clock = clock.add(const Duration(minutes: 1));
          await store.insertNote(section: s, subject: 'subject', text: '${'x' * 270}$i', at: clock);
        }
      }
      await book.enforceBounds();
      final chars = (await store.listNotes()).fold<int>(0, (a, e) => a + e.size);
      expect(chars, lessThanOrEqualTo(NotebookLimits.maxTotalChars));
      expect((await store.listNotes()).isNotEmpty, isTrue);
    });

    test('apply() enforces the limits after adding', () async {
      await fill(NotebookSection.events, NotebookLimits.maxPerSection);
      await book.apply(Extraction(upserts: [const NoteDraft(section: NotebookSection.events, subject: '', text: 'Brand new wedding on a Saturday')]));
      final ev = (await store.listNotes()).where((e) => e.section == NotebookSection.events).toList();
      expect(ev.length, NotebookLimits.maxPerSection);
      expect(ev.any((e) => e.text.contains('wedding')), isTrue);
    });
  });

  group('what is sent with a question', () {
    test('empty notebook sends nothing', () async {
      expect(await book.render('anything'), '');
    });

    test('a small notebook is sent whole, in section order, with the summary', () async {
      await store.insertNote(section: NotebookSection.preferences, subject: '', text: 'Likes short answers', at: _t0);
      await store.insertNote(section: NotebookSection.people, subject: 'Jiahui', text: 'Likes quiet colours', at: _t0);
      await book.setSummary('Planning a move to Tampines.');
      final t = await book.render('unrelated question');
      expect(t, contains('Planning a move to Tampines.'));
      expect(t.indexOf('## People'), lessThan(t.indexOf('## Preferences')));
      expect(t, contains('Jiahui: Likes quiet colours'));
      expect(t, contains('Likes short answers'));
      expect(t, isNot(contains('Only the parts')));
    });

    test('a big notebook is cut to the budget, keeping what matches the question', () async {
      for (var i = 0; i < 40; i++) {
        await store.insertNote(section: NotebookSection.goals, subject: '', text: 'Filler goal about topic$i ${'padding ' * 12}', at: _t0.subtract(Duration(days: i)));
      }
      await store.insertNote(section: NotebookSection.homes, subject: '', text: 'The bedroom window faces the lift', at: _t0.subtract(const Duration(days: 200)));
      await store.insertNote(section: NotebookSection.people, subject: 'Ah Ma', text: 'Always sleeps in the study', pinned: true, at: _t0.subtract(const Duration(days: 300)));
      final t = await book.render('Where should the bedroom bed go?');
      expect(t.length, lessThanOrEqualTo(NotebookLimits.injectBudget + 200));
      expect(t, contains('bedroom window faces the lift'));
      expect(t, contains('Ah Ma: Always sleeps in the study'), reason: 'pinned always goes');
      expect(t, contains('Only the parts'));
      expect(RegExp('Filler goal').allMatches(t).length, lessThan(40));
    });

    test('the summary is also bounded when the notebook is big', () async {
      for (var i = 0; i < 40; i++) {
        await store.insertNote(section: NotebookSection.goals, subject: '', text: 'Goal $i ${'padding ' * 12}', at: _t0);
      }
      await book.setSummary('S' * 1500);
      final t = await book.render('goals');
      expect(t.length, lessThan(NotebookLimits.injectBudget + 400));
    });
  });

  group('the text file', () {
    test('export then import into an empty notebook gives the same notes', () async {
      await store.insertNote(section: NotebookSection.people, subject: 'Jiahui', text: 'Likes quiet colours', at: _t0);
      await store.insertNote(section: NotebookSection.homes, subject: '', text: 'Flat faces south-east', pinned: true, at: _t0);
      await store.insertNote(section: NotebookSection.readings, subject: '', text: 'Tarot three cards on 3 Nov: Past: The Fool', at: _t0);
      await book.setSummary('Looking at flats.');
      final md = await book.exportMarkdown();
      expect(md, contains('## People'));
      expect(md, contains('- [Jiahui] Likes quiet colours <!-- noted 2026-11-29 -->'));
      expect(md, contains('pinned'));

      final other = FakeAssistantStore();
      final (added, skipped) = await Notebook(other, now: () => clock).importMarkdown(md);
      expect(added, 3);
      expect(skipped, 0);
      final l = await other.listNotes();
      expect(l.map((e) => e.text).toSet(), {'Likes quiet colours', 'Flat faces south-east', 'Tarot three cards on 3 Nov: Past: The Fool'});
      expect(l.firstWhere((e) => e.text.startsWith('Likes')).subject, 'Jiahui');
      expect(await Notebook(other).summary(), 'Looking at flats.');
    });

    test('importing twice does not duplicate; a hand-edited file is merged', () async {
      const md = '# Notebook\n\n## Summary\n(none yet)\n\n## People\n- [Ah Ma] Lives in Bedok\n\n## Mystery\n- ignored line\n\n## Goals and questions\n- Wants a quieter study\n- [Jiahui] My password is abc\n';
      final (a1, s1) = await book.importMarkdown(md);
      expect((a1, s1), (2, 1));
      final (a2, _) = await book.importMarkdown(md);
      expect(a2, 0);
      expect((await store.listNotes()).length, 2);
      expect((await store.listNotes()).every((e) => e.byUser), isTrue, reason: 'imported lines count as the user\'s own');
    });

    test('an empty or nonsense file adds nothing and does not throw', () async {
      expect(await book.importMarkdown(''), (0, 0));
      expect(await book.importMarkdown('just some words'), (0, 0));
    });
  });

  group('the keeper (mocked provider)', () {
    late FakeAiClient client;
    late NotebookKeeper keeper;
    setUp(() {
      client = FakeAiClient();
      keeper = NotebookKeeper(store: store, client: client, now: () => clock, timeout: const Duration(milliseconds: 400));
    });

    test('after a turn it writes what the model extracts, with timestamps', () async {
      client.extractionReply = _json([
        _n('people', 'Jiahui', 'Is sensitive to strong incense'),
        _n('homes', '', 'Viewing a flat in Tampines facing south-east'),
      ]);
      final c = await keeper.afterTurn(1, 'Jiahui hates strong incense and we are viewing a flat in Tampines', 'Noted, I will keep that in mind.');
      expect(c.failed, isFalse);
      expect(c.added.length, 2);
      final all = await store.listNotes();
      expect(all.map((e) => e.section).toSet(), {NotebookSection.people, NotebookSection.homes});
      expect(all.every((e) => e.createdAt == _t0 && e.source == 'auto'), isTrue);
      expect(client.chatCalls, 0, reason: 'not an answer');
      expect(client.lastExtractPrompt, contains('Jiahui hates strong incense'));
      expect(client.lastExtractPrompt, contains('TODAY: 2026-11-29'));
    });

    test('the model sees the existing notebook with ids, so it can update instead of duplicate', () async {
      await store.insertNote(section: NotebookSection.events, subject: '', text: 'Moving house in March', at: _t0);
      final id = (await store.listNotes()).single.id;
      client.extractionReply = _json([_n('events', '', 'Moving house in June instead', replaces: id)]);
      await keeper.afterTurn(1, 'Actually we are moving in June', 'OK.');
      expect(client.lastExtractPrompt, contains('[$id]'));
      final all = await store.listNotes();
      expect(all.length, 1);
      expect(all.single.text, 'Moving house in June instead');
    });

    test('tarot draws are noted directly, even if the model step fails', () async {
      client.extractionError = AiException(AiErrorKind.network, 'down');
      final c = await keeper.afterTurn(1, 'Draw a card', 'You drew the Fool.', readings: ['Tarot one card on 29 November 2026, about general: Today: The Fool']);
      expect(c.failed, isTrue);
      final all = await store.listNotes();
      expect(all.single.section, NotebookSection.readings);
      expect(all.single.text, contains('The Fool'));
    });

    test('failure never throws: provider error, bad JSON, timeout', () async {
      client.extractionError = AiException(AiErrorKind.badKey, 'bad key');
      expect((await keeper.afterTurn(1, 'q', 'a')).failed, isTrue);
      client.extractionError = StateError('boom');
      expect((await keeper.afterTurn(1, 'q', 'a')).failed, isTrue);
      client.extractionError = null;
      client.extractionReply = 'I am sorry, I cannot do that.';
      expect((await keeper.afterTurn(1, 'q', 'a')).failed, isTrue);
      expect(await store.listNotes(), isEmpty);

      final hangingClient = _HangingClient();
      final k2 = NotebookKeeper(store: store, client: hangingClient, now: () => clock, timeout: const Duration(milliseconds: 50));
      expect((await k2.afterTurn(1, 'q', 'a')).failed, isTrue);
    });

    test('a model that tries to store a secret or a full birth date is ignored', () async {
      client.extractionReply = _json([
        _n('people', 'Boon Eng', 'Born 3 June 1985'),
        _n('preferences', '', 'Use key sk-live-abcdef123456 for requests'),
        _n('people', 'Boon Eng', 'Born in 1985'),
      ]);
      final c = await keeper.afterTurn(1, 'q', 'a');
      expect(c.skipped, 2);
      expect((await store.listNotes()).single.text, 'Born in 1985');
    });

    test('calls are queued one at a time, so the second sees the first\'s notes', () async {
      client.extractionReply = _json([_n('people', 'Jiahui', 'Works in Jurong')]);
      final first = keeper.afterTurn(1, 'one', 'a');
      final second = keeper.afterTurn(1, 'two', 'b');
      await Future.wait([first, second]);
      expect(client.lastExtractPrompt, contains('Works in Jurong'));
      expect((await store.listNotes()).length, 1, reason: 'the repeat was merged');
    });

    test('end of chat: summary saved, chat marked done, notes caught', () async {
      final chat = await store.currentChatId();
      await store.addMessage(chat, 'user', 'We are thinking of buying in Tampines');
      await store.addMessage(chat, 'assistant', 'Let us look at the facing first.');
      client.summaryReply = _json([_n('homes', '', 'Considering buying in Tampines')], summary: 'They are considering buying in Tampines.');
      expect(await keeper.endChat(chat), isTrue);
      expect(await book.summary(), 'They are considering buying in Tampines.');
      expect(store.digested, contains(chat));
      expect((await store.listNotes()).single.text, 'Considering buying in Tampines');
      expect(client.summaryCalls, 1);
      expect(client.lastExtractPrompt, contains('CONVERSATION THAT JUST ENDED'));
    });

    test('the next summary is built on the earlier one', () async {
      await book.setSummary('Earlier: asked about 2027.');
      final chat = await store.currentChatId();
      await store.addMessage(chat, 'user', 'hello');
      await keeper.endChat(chat);
      expect(client.lastExtractPrompt, contains('Earlier: asked about 2027.'));
    });

    test('end of chat failure leaves the chat to be tried again', () async {
      final chat = await store.currentChatId();
      await store.addMessage(chat, 'user', 'hello');
      client.extractionError = AiException(AiErrorKind.network, 'down');
      expect(await keeper.endChat(chat), isFalse);
      expect(store.digested, isEmpty);
      expect(await store.undigestedChats(), [chat]);
      client.extractionError = null;
      expect(await keeper.digestPending(), 1);
      expect(await store.undigestedChats(), isEmpty);
    });

    test('a summary-less reply is not accepted as done', () async {
      final chat = await store.currentChatId();
      await store.addMessage(chat, 'user', 'hello');
      client.summaryReply = _json([_n('goals', '', 'Wants a calmer year')]);
      expect(await keeper.endChat(chat), isFalse);
      expect(store.digested, isEmpty);
    });

    test('chats with no question are simply closed', () async {
      final chat = await store.createChat();
      expect(await keeper.endChat(chat), isTrue);
      expect(client.summaryCalls, 0);
    });

    test('old summarised chats are pruned, the newest kept', () async {
      final ids = <int>[];
      for (var i = 0; i < NotebookLimits.keepDigestedChats + 4; i++) {
        final c = await store.createChat();
        await store.addMessage(c, 'user', 'question $i');
        ids.add(c);
      }
      for (final id in ids) {
        await keeper.endChat(id);
      }
      expect(store.chats.length, NotebookLimits.keepDigestedChats);
      expect(store.chats.last, ids.last);
      expect(store.chats.contains(ids.first), isFalse);
    });

    test('digestPending does a few at a time, oldest first', () async {
      final ids = <int>[];
      for (var i = 0; i < 5; i++) {
        final c = await store.createChat();
        await store.addMessage(c, 'user', 'q$i');
        ids.add(c);
      }
      expect(await keeper.digestPending(except: ids.last, limit: 3), 3);
      expect(store.digested, {ids[0], ids[1], ids[2]});
    });
  });
}

class _HangingClient extends FakeAiClient {
  @override
  Stream<String> chat({required String system, required List<ChatTurn> messages, int maxTokens = 1024}) async* {
    await Completer<void>().future;
    yield '{}';
  }
}
