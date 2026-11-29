import 'package:flutter_test/flutter_test.dart';
import 'package:inkstone/ai/assistant_store.dart';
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

  group('memories', () {
    dbTest('add, list, edit, pin, delete', () async {
      final a = await store.addMemory('Jiahui likes quiet colours');
      final b = await store.addMemory('We are viewing flats in Tampines', source: 'assistant');
      var all = await store.listMemories();
      expect(all.map((m) => m.text), ['We are viewing flats in Tampines', 'Jiahui likes quiet colours']);
      expect(all.first.source, 'assistant');
      await store.updateMemory(a, '  Jiahui likes  soft colours ');
      await store.setPinned(a, true);
      all = await store.listMemories();
      expect(all.first.text, 'Jiahui likes soft colours');
      expect(all.first.pinned, isTrue);
      await store.deleteMemory(b);
      expect((await store.listMemories()).length, 1);
    });

    dbTest('duplicates are not stored twice and blanks are refused', () async {
      final a = await store.addMemory('Prefers north-facing study');
      final b = await store.addMemory('  prefers   NORTH-facing study ');
      expect(b, a);
      expect((await store.listMemories()).length, 1);
      expect(() => store.addMemory('   '), throwsArgumentError);
      await store.updateMemory(a, '   ');
      expect((await store.listMemories()).single.text, 'Prefers north-facing study');
    });

    dbTest('long notes are clipped', () async {
      await store.addMemory('x' * 1000);
      expect((await store.listMemories()).single.text.length, AssistantStore.maxMemoryChars);
    });

    dbTest('the oldest unpinned note makes room at the limit', () async {
      final pinned = await store.addMemory('keep me', pinned: true);
      for (var i = 0; i < AssistantStore.maxMemories + 5; i++) {
        await store.addMemory('note number $i');
      }
      final all = await store.listMemories();
      expect(all.length, AssistantStore.maxMemories);
      expect(all.any((m) => m.id == pinned), isTrue);
      expect(all.any((m) => m.text == 'note number 0'), isFalse);
      expect(all.any((m) => m.text == 'note number ${AssistantStore.maxMemories + 4}'), isTrue);
    });

    dbTest('relevantMemories: pinned first, then word matches, then newest', () async {
      await store.addMemory('Likes jazz music');
      await store.addMemory('Bedroom faces the east and gets morning sun');
      await store.addMemory('Always pinned fact', pinned: true);
      await store.addMemory('Budget is flexible');
      final r = await store.relevantMemories('which direction should the bedroom face', limit: 3);
      expect(r.first.text, 'Always pinned fact');
      expect(r[1].text, contains('Bedroom'));
      expect(r.length, 3);
      for (final m in await store.listMemories()) {
        await store.deleteMemory(m.id);
      }
      expect(await store.relevantMemories('anything'), isEmpty);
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

  dbTest('forgetEverything empties memories, chats, messages and reports', () async {
    final chat = await store.currentChatId();
    final id = await store.addMessage(chat, 'assistant', 'x');
    await store.addReport(id, 'Other');
    await store.addMemory('a fact');
    await store.forgetEverything();
    expect(await store.listMemories(), isEmpty);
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
    final s1 = AssistantStore(() => databaseFactory.openDatabase(path, options: OpenDatabaseOptions(version: 1, onCreate: (db, v) async {
      await db.execute('CREATE TABLE memories(id INTEGER PRIMARY KEY AUTOINCREMENT, text TEXT NOT NULL, kind TEXT NOT NULL DEFAULT \'fact\', pinned INTEGER NOT NULL DEFAULT 0, source TEXT NOT NULL DEFAULT \'you\', created_at INTEGER NOT NULL, last_used_at INTEGER)');
    })));
    await s1.addMemory('persisted');
    await s1.close();
    final s2 = AssistantStore(() => databaseFactory.openDatabase(path));
    expect((await s2.listMemories()).single.text, 'persisted');
    await s2.close();
    await databaseFactory.deleteDatabase(path);
  });
}

Future<String> tempDirectory() async {
  final d = await databaseFactoryFfi.getDatabasesPath();
  return d;
}
