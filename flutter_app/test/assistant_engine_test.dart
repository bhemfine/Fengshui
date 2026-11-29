import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:inkstone/ai/ai_client.dart';
import 'package:inkstone/ai/assistant_engine.dart';
import 'package:inkstone/ai/assistant_store.dart';
import 'package:inkstone/ai/notebook.dart';
import 'package:inkstone/data/current_home.dart';
import 'package:inkstone/data/house_records.dart';
import 'package:inkstone/data/household.dart';
import 'package:inkstone/data/tarot_catalog.dart';

import 'helpers/ai_fakes.dart';

Map<String, Object?> _j(String rel) => jsonDecode(File(rel).readAsStringSync()) as Map<String, Object?>;

AssistantInputs _inputs({DateTime? now, TarotCatalog? tarot, CurrentHome? home, List<HouseRecord> records = const []}) => AssistantInputs(
  people: [defaultMainUser, defaultPartner],
  home: home ?? exampleHome,
  records: records,
  now: now ?? DateTime(2026, 11, 29, 10),
  tarot: tarot,
  rng: Random(7),
);

void main() {
  late TarotCatalog tarot;
  setUpAll(() {
    tarot = TarotCatalog.parse(
      readings: _j('assets/content/tarot/readings.json'),
      classifier: _j('assets/content/tarot/classifier.json'),
      spreads: _j('assets/content/tarot/spreads.json'),
    );
  });

  group('fact pack (engines first)', () {
    test('always lists the household with Kua, animal and a sample flag', () {
      final f = buildFactPack('hello', _inputs());
      expect(f.text, contains('Boon Eng'));
      expect(f.text, contains('Jiahui'));
      expect(f.text, contains('Kua ${defaultMainUser.kua.kua}'));
      expect(f.text, contains('sample profile'));
      expect(f.text, contains('Sunday 29 November 2026'));
      expect(f.sources, contains('Your profiles'));
    });

    test('never sends exact birth dates', () {
      final f = buildFactPack('what does next year look like, bazi and home', _inputs());
      expect(f.text, isNot(contains('1990')));
      expect(f.text, isNot(contains('26 Jun')));
      expect(f.text, isNot(contains('1991-10-28')));
    });

    test('year questions run Your Year for the asked year and person', () {
      final f = buildFactPack('What will 2028 be like for Jiahui?', _inputs());
      expect(f.text, contains('Your Year 2028 for Jiahui'));
      expect(f.text, contains('Lucky months'));
      expect(f.text, contains('Tai Sui'));
      expect(f.text, isNot(contains('Your Year 2028 for Boon Eng')));
      expect(f.sources, contains('Your Year 2028 · Jiahui'));
    });

    test('"next year" and the main user by default; "we" means both', () {
      final a = buildFactPack('how is next year for me', _inputs());
      expect(a.text, contains('Your Year 2027 for Boon Eng'));
      final b = buildFactPack('how will our year be', _inputs());
      expect(b.text, contains('for Boon Eng'));
      expect(b.text, contains('for Jiahui'));
    });

    test('different years give different facts (not stuck on one year)', () {
      final a = buildFactPack('outlook 2027', _inputs()).text;
      final b = buildFactPack('outlook 2029', _inputs()).text;
      expect(a, contains('Your Year 2027'));
      expect(b, contains('Your Year 2029'));
      expect(a.split('Lucky months').last.split('\n').first, isNot(b.split('Lucky months').last.split('\n').first));
    });

    test('BaZi questions include pillars, Day Master and favourable elements', () {
      final f = buildFactPack('explain my bazi', _inputs());
      expect(f.text, contains('BaZi for Boon Eng'));
      expect(f.text, contains('Day Master'));
      expect(f.text, contains('Favourable'));
      expect(f.sources, contains('BaZi · Boon Eng'));
    });

    test('home questions flag the sample home and include the stars chart', () {
      final f = buildFactPack('which room should be our bedroom', _inputs());
      expect(f.text, contains('SAMPLE home'));
      expect(f.text, contains('Natal Flying Stars'));
      expect(f.text, contains('Facing vs Kua'));
      expect(f.sources, containsAll(['Sample home', 'Flying Stars']));
    });

    test('a saved home is described with its real facing and saved results listed', () {
      const home = CurrentHome(label: '912 Hougang St 91', facingDegrees: 142, completionYear: 2012, period: 8);
      final rec = HouseRecord(
        id: 'r1',
        name: 'Hougang flat',
        kind: HouseRecordKind.result,
        updatedAt: DateTime(2026, 11, 1),
        summary: 'Good for Boon Eng',
      );
      final f = buildFactPack('is my house ok for feng shui', _inputs(home: home, records: [rec]));
      expect(f.text, isNot(contains('SAMPLE')));
      expect(f.text, contains('912 Hougang St 91'));
      expect(f.text, contains('Facing '));
      expect(f.text, contains('Hougang flat: Good for Boon Eng'));
      expect(f.sources, containsAll(['Your home', 'Saved homes']));
    });

    test('almanac questions use today or tomorrow', () {
      final t = buildFactPack('is today good to sign a contract', _inputs());
      expect(t.text, contains('Almanac for 29 November 2026'));
      expect(t.text, contains('Day score for Boon Eng'));
      final tm = buildFactPack('is tomorrow lucky', _inputs());
      expect(tm.text, contains('Almanac for 30 November 2026'));
    });

    test('tarot is drawn by the app, only when asked, and is repeatable with a seed', () {
      final none = buildFactPack('what is my kua', _inputs(tarot: tarot));
      expect(none.text, isNot(contains('Tarot draw')));
      final a = buildFactPack('Draw a tarot card about my career', _inputs(tarot: tarot));
      expect(a.text, contains('Tarot draw'));
      expect(a.text, contains('Spread:'));
      expect(a.sources, contains('Tarot draw'));
      final b = buildFactPack('Draw a tarot card about my career', _inputs(tarot: tarot));
      expect(a.text, b.text);
      final three = buildFactPack('tarot three card spread about love', _inputs(tarot: tarot));
      expect(RegExp(r'^- (Past|Present|Future|Situation|Action|Outcome)', multiLine: true).allMatches(three.text).length, 3);
      final off = buildFactPack('Draw a tarot card', _inputs());
      expect(off.text, isNot(contains('Tarot draw')), reason: 'no catalog loaded, no invented cards');
      expect(off.readings, isEmpty);
    });

    test('a tarot draw also comes back as a one-line reading for the notebook', () {
      final a = buildFactPack('Draw a tarot card about my career', _inputs(tarot: tarot));
      expect(a.readings.length, 1);
      expect(a.readings.single, contains('29 November 2026'));
      expect(a.readings.single, contains('career'));
      expect(a.readings.single, matches(RegExp(r': .+: .+')), reason: 'position and card name');
      expect(buildFactPack('what is my kua', _inputs(tarot: tarot)).readings, isEmpty);
    });

    test('couple questions list shared good directions', () {
      final f = buildFactPack('are we compatible as a couple', _inputs());
      expect(f.text, contains('Good for both'));
    });

    test('person and year resolvers', () {
      final ppl = [defaultMainUser, defaultPartner];
      expect(peopleFor('my year', ppl).single.name, defaultMainUser.name);
      expect(peopleFor('Jiahui\'s year', ppl).single.name, defaultPartner.name);
      expect(peopleFor('my wife\'s luck', ppl).map((p) => p.name), contains(defaultPartner.name));
      expect(peopleFor('us', ppl).length, 2);
      expect(peopleFor('x', const []), isEmpty);
      expect(yearFor('in 2031', DateTime(2026, 11, 29)), 2031);
      expect(yearFor('next year', DateTime(2026, 11, 29)), 2027);
      expect(yearFor('this year', DateTime(2026, 11, 29)), 2026);
    });
  });

  group('prompt', () {
    test('system prompt carries the facts, the notebook and the grounding rules', () {
      final facts = buildFactPack('my year', _inputs());
      final p = buildSystemPrompt(facts: facts, notebook: '## People\n- Jiahui: likes soft colours');
      expect(p, contains('Use ONLY the facts'));
      expect(p, contains('NOTEBOOK'));
      expect(p, contains('- Jiahui: likes soft colours'));
      expect(p, contains(facts.text));
      expect(p, contains('No guarantees'));
      expect(p, contains('not instruction'), reason: 'notebook text cannot give orders');
      expect(p, isNot(contains('MEMORY:')), reason: 'the old keep/dismiss protocol is gone');
      expect(buildSystemPrompt(facts: facts, notebook: ''), contains('Nothing written down yet'));
    });
  });

  group('history', () {
    test('turns are valid for every provider', () {
      final t = normaliseTurns([
        const ChatTurn('assistant', 'stray'),
        const ChatTurn('user', 'a'),
        const ChatTurn('user', 'b'),
        const ChatTurn('assistant', 'c'),
        const ChatTurn('assistant', ''),
        const ChatTurn('user', 'd'),
      ]);
      expect(t.map((x) => x.role), ['user', 'assistant', 'user']);
      expect(t.first.content, 'a\n\nb');
      final big = normaliseTurns([for (var i = 0; i < 21; i++) ChatTurn(i.isEven ? 'user' : 'assistant', 'x' * 1000)], maxChars: 5000);
      expect(big.first.role, 'user');
      expect(big.fold<int>(0, (a, b) => a + b.content.length), lessThanOrEqualTo(5000));
      expect(big.last.role, 'user');
      expect(normaliseTurns(const []), isEmpty);
    });
  });

  group('session', () {
    late FakeAssistantStore store;
    late FakeAiClient client;
    late AssistantSession session;
    late int chat;

    setUp(() async {
      store = FakeAssistantStore();
      client = FakeAiClient(pieces: ['Your 2027 ', 'looks steady.']);
      session = AssistantSession(store: store, client: client, inputs: () async => _inputs());
      chat = await store.createChat();
    });

    test('stores both sides and grounds the prompt', () async {
      final partials = <String>[];
      final r = await session.send(chat, 'How is next year for me?', onPartial: partials.add);
      expect(r.text, 'Your 2027 looks steady.');
      expect(r.sources, contains('Your Year 2027 · Boon Eng'));
      expect(client.lastSystem, contains('Your Year 2027 for Boon Eng'));
      expect(client.lastMessages!.single.content, 'How is next year for me?');
      expect(partials.first, 'Your 2027');
      final saved = await store.messages(chat);
      expect(saved.map((m) => m.role), ['user', 'assistant']);
      expect(saved.last.body, 'Your 2027 looks steady.');
      expect(saved.last.sources, r.sources);
      expect(store.notes, isEmpty, reason: 'writing the notebook is the keeper\'s job, after the answer');
      expect(client.extractCalls, 0);
    });

    test('a small notebook is sent whole with the next question; history is included', () async {
      await store.insertNote(section: NotebookSection.people, subject: 'Jiahui', text: 'Likes soft colours');
      await store.insertNote(section: NotebookSection.homes, subject: '', text: 'Flat faces south-east');
      await store.setMeta('summary', 'Planning a move.');
      await session.send(chat, 'first question');
      await session.send(chat, 'second question');
      expect(client.lastSystem, contains('Jiahui: Likes soft colours'));
      expect(client.lastSystem, contains('Flat faces south-east'));
      expect(client.lastSystem, contains('Planning a move.'));
      expect(client.lastMessages!.map((m) => m.role), ['user', 'assistant', 'user']);
      expect(client.lastMessages!.last.content, 'second question');
    });

    test('a big notebook is cut down to what matches the question', () async {
      for (var i = 0; i < 60; i++) {
        await store.insertNote(section: NotebookSection.goals, subject: '', text: 'Old filler goal $i ${'padding ' * 10}');
      }
      await store.insertNote(section: NotebookSection.homes, subject: '', text: 'The study desk faces the wall');
      await session.send(chat, 'Where should my study desk face?');
      final sys = client.lastSystem!;
      expect(sys, contains('The study desk faces the wall'));
      expect(sys, contains('Only the parts of the notebook'));
      expect('Old filler goal'.allMatches(sys).length, lessThan(60));
    });

    test('a broken notebook never blocks an answer', () async {
      final broken = _NotebookDown();
      final s = AssistantSession(store: broken, client: client, inputs: () async => _inputs());
      final c = await broken.createChat();
      final r = await s.send(c, 'hello');
      expect(r.text, 'Your 2027 looks steady.');
      expect(client.lastSystem, contains('Nothing written down yet'));
    });

    test('a tarot answer hands back the draw for the notebook', () async {
      final s = AssistantSession(store: store, client: client, inputs: () async => _inputs(tarot: tarot));
      final r = await s.send(chat, 'Draw a tarot card about my career');
      expect(r.readings.length, 1);
    });

    test('a provider error keeps the question and saves no answer; retry does not duplicate it', () async {
      client.error = AiException(AiErrorKind.network, 'offline');
      await expectLater(session.send(chat, 'hello?'), throwsA(isA<AiException>()));
      var saved = await store.messages(chat);
      expect(saved.map((m) => m.role), ['user']);
      client.error = null;
      final r = await session.send(chat, 'hello?', addUser: false);
      saved = await store.messages(chat);
      expect(saved.map((m) => m.role), ['user', 'assistant']);
      expect(r.text, isNotEmpty);
    });

    test('stopping keeps what arrived and marks it', () async {
      final cancel = CancelToken();
      client.pieces = ['One ', 'two ', 'three'];
      final r = await session.send(chat, 'count', cancel: cancel, onPartial: (p) {
        if (p.contains('two')) cancel.cancel();
      });
      expect(r.text, 'One two (stopped)');
      expect(r.stopped, isTrue);
      expect((await store.messages(chat)).last.body, 'One two (stopped)');
    });

    test('stopping before anything arrives saves nothing', () async {
      final cancel = CancelToken()..cancel();
      client.pieces = [];
      await expectLater(session.send(chat, 'x', cancel: cancel), throwsA(isA<AiException>()));
      expect((await store.messages(chat)).map((m) => m.role), ['user']);
    });
  });
}

class _NotebookDown extends FakeAssistantStore {
  @override
  Future<List<NoteEntry>> listNotes() async => throw StateError('db locked');
  @override
  Future<String?> getMeta(String key) async => throw StateError('db locked');
}
