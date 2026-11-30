import 'package:flutter_test/flutter_test.dart';
import 'package:inkstone/ai/assistant_store.dart';
import 'package:inkstone/ai/notebook.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

// Real SQLite via sqflite_common_ffi. `flutter test` does not always load the
// bundled sqlite3 library; if it is missing, run with the system one:
//   LD_PRELOAD=/usr/lib/x86_64-linux-gnu/libsqlite3.so.0 flutter test test/assistant_store_test.dart
// Without it these tests report "skipped" with that hint instead of failing.
bool _sqliteOk = false;

void dbTest(String name, Future<void> Function() body) {
  test(name, () async {
    if (!_sqliteOk) {
      markTestSkipped('SQLite library not available to flutter test; see the note at the top of this file.');
      return;
    }
    await body();
  });
}

void main() {
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;
  late AssistantStore store;

  setUpAll(() async {
    try {
      final db = await databaseFactoryFfi.openDatabase(inMemoryDatabasePath);
      await db.close();
      _sqliteOk = true;
    } catch (_) {
      _sqliteOk = false;
    }
  });

  setUp(() {
    store = AssistantStore.inMemory();
  });
  tearDown(() async {
    if (_sqliteOk) await store.close();
  });

  group('notebook notes', () {
    dbTest('insert, list, update, pin, delete', () async {
      final t0 = DateTime(2026, 11, 1);
      final a = await store.insertNote(section: NotebookSection.people, subject: 'Jiahui', text: 'Likes quiet colours', at: t0);
      final b = await store.insertNote(section: NotebookSection.homes, subject: '', text: 'Flat in Tampines faces east', at: t0.add(const Duration(days: 1)));
      var all = await store.listNotes();
      expect(all.map((n) => n.id), [b, a], reason: 'newest-touched first');
      expect(all.last.section, NotebookSection.people);
      expect(all.last.subject, 'Jiahui');
      expect(all.last.source, 'auto');
      expect(all.last.createdAt, t0);
      await store.updateNote(a, text: 'Likes soft colours', source: 'you', touch: t0.add(const Duration(days: 2)));
      await store.setPinned(a, true);
      all = await store.listNotes();
      expect(all.first.id, a);
      expect(all.first.text, 'Likes soft colours');
      expect(all.first.byUser, isTrue);
      expect(all.first.pinned, isTrue);
      expect(all.first.createdAt, t0, reason: 'creation date is kept');
      await store.updateNote(a); // nothing to change
      await store.deleteNote(b);
      expect((await store.listNotes()).length, 1);
    });

    dbTest('meta keys: set, replace, remove', () async {
      expect(await store.getMeta('summary'), isNull);
      await store.setMeta('summary', 'one');
      await store.setMeta('summary', 'two');
      expect(await store.getMeta('summary'), 'two');
      await store.setMeta('summary', null);
      expect(await store.getMeta('summary'), isNull);
    });

    dbTest('the notebook works over the real store: merge, summary, bounds', () async {
      final nb = Notebook(store);
      expect(await nb.addOrMerge(const NoteDraft(section: NotebookSection.people, subject: 'Mei', text: 'Mei is the user\'s sister')), MergeResult.added);
      expect(await nb.addOrMerge(const NoteDraft(section: NotebookSection.people, subject: 'Mei', text: 'Mei is the user\'s sister.')), MergeResult.unchanged);
      await nb.setSummary('They are planning a move.');
      expect(await nb.summary(), 'They are planning a move.');
      final text = await nb.render('Mei');
      expect(text, contains('Mei is the user'));
      expect(text, contains('planning a move'));
      for (var i = 0; i < NotebookLimits.maxPerSection + 10; i++) {
        await nb.addOrMerge(NoteDraft(section: NotebookSection.goals, subject: 'g$i', text: 'goal number $i about topic${i}x'));
      }
      await nb.enforceBounds();
      final goals = (await store.listNotes()).where((n) => n.section == NotebookSection.goals);
      expect(goals.length, NotebookLimits.maxPerSection);
    });
  });

  group('chat digests', () {
    dbTest('undigested chats with a user message are listed; a new user message undigests again', () async {
      final c1 = await store.createChat();
      await store.addMessage(c1, 'user', 'hello');
      final c2 = await store.createChat();
      await store.addMessage(c2, 'user', 'second');
      final empty = await store.createChat();
      expect(await store.undigestedChats(), [c1, c2], reason: 'a chat with no user message is not listed');
      expect(await store.undigestedChats(except: c2), [c1]);
      await store.markChatDigested(c1);
      expect(await store.undigestedChats(), [c2]);
      await store.addMessage(c1, 'user', 'more');
      expect(await store.undigestedChats(), [c1, c2]);
      expect(empty, greaterThan(c2));
    });

    dbTest('pruneChats keeps the newest, a bounded number of digested ones, and the protected chat', () async {
      final ids = <int>[];
      for (var i = 0; i < 8; i++) {
        final id = await store.createChat();
        await store.addMessage(id, 'user', 'chat $i');
        await store.markChatDigested(id);
        ids.add(id);
        await Future<void>.delayed(const Duration(milliseconds: 2));
      }
      final removed = await store.pruneChats(keepDigested: 3, keepAny: 30, protect: ids.first);
      expect(removed, 4);
      final left = <int>[];
      for (final id in ids) {
        if ((await store.messages(id)).isNotEmpty) left.add(id);
      }
      expect(left, [ids.first, ids[5], ids[6], ids[7]]);
      // The hard cap applies even if nothing was digested.
      final more = <int>[];
      for (var i = 0; i < 5; i++) {
        final id = await store.createChat();
        await store.addMessage(id, 'user', 'x$i');
        more.add(id);
        await Future<void>.delayed(const Duration(milliseconds: 2));
      }
      await store.pruneChats(keepDigested: 3, keepAny: 4);
      final kept = <int>[];
      for (final id in [...ids, ...more]) {
        if ((await store.messages(id)).isNotEmpty) kept.add(id);
      }
      expect(kept.length, 4);
      expect(kept.last, more.last);
    });
  });

  group('chats and reports', () {
    dbTest('messages are stored in order with their sources', () async {
      final chat = await store.currentChatId();
      expect(await store.currentChatId(), chat, reason: 'same chat reused');
      await store.addMessage(chat, 'user', 'hello');
      final id = await store.addMessage(chat, 'assistant', 'hi there', sources: ['Your Year 2027', 'Flying Stars']);
      final m = await store.messages(chat);
      expect(m.map((x) => x.role), ['user', 'assistant']);
      expect(m.last.sources, ['Your Year 2027', 'Flying Stars']);
      expect(m.last.id, id);
      expect(m.first.reported, isFalse);
    });

    dbTest('a new chat becomes the current one; old chat keeps its messages', () async {
      final c1 = await store.currentChatId();
      await store.addMessage(c1, 'user', 'first');
      final c2 = await store.createChat();
      expect(await store.currentChatId(), c2);
      expect(await store.messages(c2), isEmpty);
      expect((await store.messages(c1)).length, 1);
      await store.deleteChat(c1);
      expect(await store.messages(c1), isEmpty);
    });

    dbTest('reports flag the answer and are counted', () async {
      final chat = await store.currentChatId();
      final id = await store.addMessage(chat, 'assistant', 'bad answer');
      await store.addReport(id, 'Wrong or made-up facts', note: 'invented a star');
      expect((await store.messages(chat)).single.reported, isTrue);
      expect(await store.reportCount(), 1);
    });
  });

  dbTest('forgetEverything empties the notebook, summary, chats, messages and reports', () async {
    final chat = await store.currentChatId();
    final id = await store.addMessage(chat, 'assistant', 'x');
    await store.addReport(id, 'Other');
    await store.insertNote(section: NotebookSection.preferences, subject: '', text: 'a fact');
    await store.setMeta('summary', 'something');
    await store.forgetEverything();
    expect(await store.listNotes(), isEmpty);
    expect(await store.getMeta('summary'), isNull);
    expect(await store.messages(chat), isEmpty);
    expect(await store.reportCount(), 0);
    // A fresh chat can start again afterwards.
    final c2 = await store.currentChatId();
    await store.addMessage(c2, 'user', 'again');
    expect((await store.messages(c2)).length, 1);
  });

  dbTest('data written to a file survives closing and reopening', () async {
    final dir = await tempDirectory();
    final path = '$dir/assistant_test_v2.db';
    await databaseFactory.deleteDatabase(path);
    final s1 = AssistantStore.atPath(path);
    await s1.insertNote(section: NotebookSection.homes, subject: '', text: 'persisted');
    await s1.setMeta('summary', 'kept');
    await s1.close();
    final s2 = AssistantStore.atPath(path);
    expect((await s2.listNotes()).single.text, 'persisted');
    expect(await s2.getMeta('summary'), 'kept');
    await s2.close();
    await databaseFactory.deleteDatabase(path);
  });

  dbTest('an older database (version 1, with memories) is upgraded: memories become your own Preferences notes', () async {
    final dir = await tempDirectory();
    final path = '$dir/assistant_test_v1.db';
    await databaseFactory.deleteDatabase(path);
    final old = await databaseFactory.openDatabase(
      path,
      options: OpenDatabaseOptions(
        version: 1,
        onCreate: (db, v) async {
          await db.execute("CREATE TABLE memories(id INTEGER PRIMARY KEY AUTOINCREMENT, text TEXT NOT NULL, kind TEXT NOT NULL DEFAULT 'fact', pinned INTEGER NOT NULL DEFAULT 0, source TEXT NOT NULL DEFAULT 'you', created_at INTEGER NOT NULL, last_used_at INTEGER)");
          await db.execute('CREATE TABLE chats(id INTEGER PRIMARY KEY AUTOINCREMENT, title TEXT NOT NULL, created_at INTEGER NOT NULL, updated_at INTEGER NOT NULL)');
          await db.execute("CREATE TABLE messages(id INTEGER PRIMARY KEY AUTOINCREMENT, chat_id INTEGER NOT NULL, role TEXT NOT NULL, body TEXT NOT NULL, sources TEXT NOT NULL DEFAULT '[]', created_at INTEGER NOT NULL, reported INTEGER NOT NULL DEFAULT 0)");
          await db.execute('CREATE TABLE reports(id INTEGER PRIMARY KEY AUTOINCREMENT, message_id INTEGER NOT NULL, reason TEXT NOT NULL, note TEXT, created_at INTEGER NOT NULL)');
          await db.insert('memories', {'text': 'Likes quiet colours', 'pinned': 1, 'source': 'assistant', 'created_at': 1000});
          await db.insert('chats', {'title': 'old', 'created_at': 1, 'updated_at': 1});
        },
      ),
    );
    await old.close();
    final s = AssistantStore.atPath(path);
    final notes = await s.listNotes();
    expect(notes.single.text, 'Likes quiet colours');
    expect(notes.single.section, NotebookSection.preferences);
    expect(notes.single.pinned, isTrue);
    expect(notes.single.byUser, isTrue, reason: 'the user chose to keep it, so it is protected');
    expect(await s.currentChatId(), 1, reason: 'old chats are kept');
    expect(await s.undigestedChats(), isEmpty);
    await s.close();
    // The upgraded note and chat title are stored encrypted, not as plain text.
    final raw = await databaseFactory.openDatabase(path);
    expect((await raw.query('notes')).single['text'], startsWith('enc1:'));
    expect((await raw.query('chats')).single['title'], startsWith('enc1:'));
    await raw.close();
    await databaseFactory.deleteDatabase(path);
  });

  dbTest('what the user and assistant wrote is encrypted on disk and reads back as text', () async {
    final dir = await tempDirectory();
    final path = '$dir/assistant_test_enc.db';
    await databaseFactory.deleteDatabase(path);
    final s = AssistantStore.atPath(path);
    final chat = await s.createChat(title: 'Moving to Punggol');
    await s.addMessage(chat, 'user', 'My mother Mei Ling moves in next March');
    await s.insertNote(section: NotebookSection.people, subject: 'Mei Ling', text: 'Mei Ling is the user\'s mother');
    await s.setMeta('summary', 'Planning a move with her mother.');
    expect((await s.messages(chat)).single.body, 'My mother Mei Ling moves in next March');
    expect((await s.listNotes()).single.subject, 'Mei Ling');
    expect(await s.getMeta('summary'), 'Planning a move with her mother.');
    await s.close();
    final raw = await databaseFactory.openDatabase(path);
    final dump = [
      ...await raw.query('messages'),
      ...await raw.query('notes'),
      ...await raw.query('meta'),
      ...await raw.query('chats'),
    ].map((r) => r.values.join('|')).join('\n');
    expect(dump, isNot(contains('Mei Ling')));
    expect(dump, isNot(contains('Punggol')));
    expect(dump, contains('enc1:'));
    await raw.close();
    await databaseFactory.deleteDatabase(path);
  });
}

Future<String> tempDirectory() async {
  final d = await databaseFactoryFfi.getDatabasesPath();
  return d;
}
