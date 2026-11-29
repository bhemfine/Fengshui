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

  group('notebook', () {
    dbTest('insert, list, edit, pin, delete', () async {
      final a = await store.insertNote(section: NotebookSection.people, subject: 'Jiahui', text: 'Likes quiet colours', source: 'you', at: DateTime(2026, 11, 1));
      final b = await store.insertNote(section: NotebookSection.homes, subject: '', text: 'Viewing flats in Tampines', at: DateTime(2026, 11, 2));
      var all = await store.listNotes();
      expect(all.map((n) => n.text), ['Viewing flats in Tampines', 'Likes quiet colours'], reason: 'latest change first');
      expect(all.first.source, 'auto');
      expect(all.last.subject, 'Jiahui');
      expect(all.last.section, NotebookSection.people);
      expect(all.last.createdAt, DateTime(2026, 11, 1));
      await store.updateNote(a, text: 'Likes soft colours', touch: DateTime(2026, 11, 5));
      await store.setPinned(a, true);
      all = await store.listNotes();
      expect(all.first.text, 'Likes soft colours');
      expect(all.first.pinned, isTrue);
      expect(all.first.createdAt, DateTime(2026, 11, 1), reason: 'created time does not move');
      expect(all.first.updatedAt, DateTime(2026, 11, 5));
      await store.updateNote(b, section: NotebookSection.events, source: 'you');
      expect((await store.listNotes()).firstWhere((n) => n.id == b).section, NotebookSection.events);
      await store.deleteNote(b);
      expect((await store.listNotes()).length, 1);
    });

    dbTest('meta values and the summary', () async {
      expect(await store.getMeta('summary'), isNull);
      await store.setMeta('summary', 'one');
      await store.setMeta('summary', 'two');
      expect(await store.getMeta('summary'), 'two');
      await store.setMeta('summary', null);
      expect(await store.getMeta('summary'), isNull);
    });

    dbTest('the Notebook logic works on real SQLite: merge, bounds, export', () async {
      final book = Notebook(store, now: () => DateTime(2026, 11, 29));
      await book.apply(Extraction(upserts: [
        const NoteDraft(section: NotebookSection.people, subject: 'Jiahui', text: 'Likes quiet colours'),
        const NoteDraft(section: NotebookSection.people, subject: 'Jiahui', text: 'likes quiet colours.'),
      ]));
      expect((await store.listNotes()).length, 1);
      for (var i = 0; i < NotebookLimits.maxPerSection + 5; i++) {
        await store.insertNote(section: NotebookSection.goals, subject: '', text: 'goal number $i about thing${i * 31}');
      }
      expect(await book.enforceBounds(), 5);
      await book.setSummary('Short summary.');
      final md = await book.exportMarkdown();
      expect(md, contains('Short summary.'));
      expect(md, contains('[Jiahui] Likes quiet colours'));
    });
  });

  group('chat digest and pruning', () {
    dbTest('undigested chats with a question are listed, digested ones are not', () async {
      final c1 = await store.createChat();
      await store.addMessage(c1, 'user', 'hello');
      final c2 = await store.createChat(); // no question yet
      final c3 = await store.createChat();
      await store.addMessage(c3, 'user', 'another');
      expect(await store.undigestedChats(), [c1, c3]);
      expect(await store.undigestedChats(except: c3), [c1]);
      await store.markChatDigested(c1);
      expect(await store.undigestedChats(), [c3]);
      expect(c2, isNot(c1));
    });

    dbTest('pruneChats keeps the newest, the protected one and the limits', () async {
      final ids = <int>[];
      for (var i = 0; i < 8; i++) {
        final c = await store.createChat();
        await store.addMessage(c, 'user', 'q$i');
        await store.markChatDigested(c);
        ids.add(c);
        await Future<void>.delayed(const Duration(milliseconds: 2));
      }
      final dropped = await store.pruneChats(keepDigested: 3, keepAny: 30, protect: ids.first);
      expect(dropped, 4);
      expect(await store.messages(ids.first), isNotEmpty, reason: 'protected');
      expect(await store.messages(ids.last), isNotEmpty, reason: 'newest');
      expect(await store.messages(ids[1]), isEmpty);
      // Even unsummarised chats are capped.
      final more = <int>[];
      for (var i = 0; i < 6; i++) {
        final c = await store.createChat();
        await store.addMessage(c, 'user', 'u$i');
        more.add(c);
        await Future<void>.delayed(const Duration(milliseconds: 2));
      }
      await store.pruneChats(keepDigested: 3, keepAny: 4);
      expect(await store.messages(more.last), isNotEmpty);
      expect(await store.messages(more.first), isEmpty);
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
    await store.insertNote(section: NotebookSection.goals, subject: '', text: 'a fact');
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
    final path = '$dir/assistant_test.db';
    await databaseFactory.deleteDatabase(path);
    final s1 = AssistantStore.atPath(path);
    await s1.insertNote(section: NotebookSection.people, subject: 'Jiahui', text: 'persisted');
    await s1.setMeta('summary', 'kept too');
    await s1.close();
    final s2 = AssistantStore.atPath(path);
    expect((await s2.listNotes()).single.text, 'persisted');
    expect(await s2.getMeta('summary'), 'kept too');
    await s2.close();
    await databaseFactory.deleteDatabase(path);
  });

  dbTest('a version 1 database (flat memories) upgrades into the notebook', () async {
    final dir = await tempDirectory();
    final path = '$dir/assistant_v1.db';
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
        },
      ),
    );
    await old.insert('memories', {'text': 'Prefers a south-east bed', 'pinned': 1, 'created_at': 1700000000000});
    await old.insert('chats', {'title': 'Old', 'created_at': 1, 'updated_at': 1});
    await old.insert('messages', {'chat_id': 1, 'role': 'user', 'body': 'hi', 'created_at': 1});
    await old.close();

    final s = AssistantStore.atPath(path);
    final notes = await s.listNotes();
    expect(notes.single.text, 'Prefers a south-east bed');
    expect(notes.single.section, NotebookSection.preferences);
    expect(notes.single.pinned, isTrue);
    expect(notes.single.byUser, isTrue);
    expect((await s.messages(1)).single.body, 'hi');
    expect(await s.undigestedChats(), [1], reason: 'old chats get summarised later');
    await s.close();
    await databaseFactory.deleteDatabase(path);
  });
}

Future<String> tempDirectory() async {
  final d = await databaseFactoryFfi.getDatabasesPath();
  return d;
}
