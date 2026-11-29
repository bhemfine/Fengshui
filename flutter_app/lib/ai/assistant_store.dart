import 'dart:convert';

import 'package:path/path.dart' as p;
import 'package:sqflite/sqflite.dart';

/// A fact the assistant may use ("Jiahui prefers quiet colours").
class MemoryItem {
  const MemoryItem({
    required this.id,
    required this.text,
    required this.kind,
    required this.pinned,
    required this.source,
    required this.createdAt,
  });
  final int id;
  final String text;
  final String kind;
  final bool pinned;

  /// 'you' (typed), 'assistant' (proposed, you kept it).
  final String source;
  final DateTime createdAt;

  MemoryItem copyWith({String? text, bool? pinned}) => MemoryItem(
    id: id,
    text: text ?? this.text,
    kind: kind,
    pinned: pinned ?? this.pinned,
    source: source,
    createdAt: createdAt,
  );
}

class StoredMessage {
  const StoredMessage({
    required this.id,
    required this.chatId,
    required this.role,
    required this.body,
    required this.sources,
    required this.createdAt,
    this.reported = false,
  });
  final int id;
  final int chatId;
  final String role;
  final String body;

  /// "Based on" chips shown under an answer.
  final List<String> sources;
  final DateTime createdAt;
  final bool reported;
}

typedef DbOpener = Future<Database> Function();

/// Assistant memory, chat history and answer reports. SQLite on this phone
/// only. Not encrypted yet (PLAN.md section 24: SQLCipher is a later phase);
/// "Forget everything" and "Delete my data" remove it.
class AssistantStore {
  AssistantStore(this._open);

  /// For tests: a throwaway in-memory database (set sqflite's databaseFactory first).
  AssistantStore.inMemory() : _open = (() => _openAt(inMemoryDatabasePath));

  /// The app-wide store. Tests replace it with an in-memory fake.
  static AssistantStore instance = AssistantStore(_openDefault);

  final DbOpener _open;
  Database? _db;
  Future<Database>? _opening;

  static const maxMemories = 200;
  static const maxMemoryChars = 280;

  static Future<Database> _openDefault() async =>
      _openAt(p.join(await getDatabasesPath(), 'inkstone_assistant.db'));

  static Future<Database> _openAt(String path) => openDatabase(
    path,
    version: 1,
    onCreate: (db, v) async {
      await db.execute('''CREATE TABLE memories(
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        text TEXT NOT NULL,
        kind TEXT NOT NULL DEFAULT 'fact',
        pinned INTEGER NOT NULL DEFAULT 0,
        source TEXT NOT NULL DEFAULT 'you',
        created_at INTEGER NOT NULL,
        last_used_at INTEGER)''');
      await db.execute('''CREATE TABLE chats(
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        title TEXT NOT NULL,
        created_at INTEGER NOT NULL,
        updated_at INTEGER NOT NULL)''');
      await db.execute('''CREATE TABLE messages(
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        chat_id INTEGER NOT NULL,
        role TEXT NOT NULL,
        body TEXT NOT NULL,
        sources TEXT NOT NULL DEFAULT '[]',
        created_at INTEGER NOT NULL,
        reported INTEGER NOT NULL DEFAULT 0)''');
      await db.execute('CREATE INDEX messages_chat ON messages(chat_id, id)');
      await db.execute('''CREATE TABLE reports(
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        message_id INTEGER NOT NULL,
        reason TEXT NOT NULL,
        note TEXT,
        created_at INTEGER NOT NULL)''');
    },
  );

  Future<Database> get _database async {
    final d = _db;
    if (d != null && d.isOpen) return d;
    return _opening ??= _open().then((x) {
      _db = x;
      return x;
    }).whenComplete(() => _opening = null);
  }

  Future<void> close() async {
    final d = _db;
    _db = null;
    if (d != null && d.isOpen) await d.close();
  }

  int _now() => DateTime.now().millisecondsSinceEpoch;

  // -- memories -------------------------------------------------------------

  MemoryItem _mem(Map<String, Object?> r) => MemoryItem(
    id: r['id'] as int,
    text: r['text'] as String,
    kind: r['kind'] as String,
    pinned: (r['pinned'] as int) == 1,
    source: r['source'] as String,
    createdAt: DateTime.fromMillisecondsSinceEpoch(r['created_at'] as int),
  );

  /// Adds a memory. Returns its id, or the id of an identical one already kept.
  Future<int> addMemory(String text, {String kind = 'fact', bool pinned = false, String source = 'you'}) async {
    final t = text.trim().replaceAll(RegExp(r'\s+'), ' ');
    if (t.isEmpty) throw ArgumentError('empty memory');
    final clipped = t.length > maxMemoryChars ? t.substring(0, maxMemoryChars) : t;
    final db = await _database;
    final dup = await db.query(
      'memories',
      columns: ['id'],
      where: 'LOWER(text) = ?',
      whereArgs: [clipped.toLowerCase()],
      limit: 1,
    );
    if (dup.isNotEmpty) return dup.first['id'] as int;
    final count = Sqflite.firstIntValue(await db.rawQuery('SELECT COUNT(*) FROM memories')) ?? 0;
    if (count >= maxMemories) {
      // Drop the oldest unpinned one rather than refuse.
      await db.rawDelete(
        'DELETE FROM memories WHERE id = (SELECT id FROM memories WHERE pinned = 0 ORDER BY created_at ASC LIMIT 1)',
      );
    }
    return db.insert('memories', {
      'text': clipped,
      'kind': kind,
      'pinned': pinned ? 1 : 0,
      'source': source,
      'created_at': _now(),
    });
  }

  Future<List<MemoryItem>> listMemories() async {
    final db = await _database;
    final rows = await db.query('memories', orderBy: 'pinned DESC, created_at DESC');
    return rows.map(_mem).toList();
  }

  Future<void> updateMemory(int id, String text) async {
    final t = text.trim().replaceAll(RegExp(r'\s+'), ' ');
    if (t.isEmpty) return;
    final db = await _database;
    await db.update('memories', {'text': t.length > maxMemoryChars ? t.substring(0, maxMemoryChars) : t}, where: 'id = ?', whereArgs: [id]);
  }

  Future<void> setPinned(int id, bool pinned) async {
    final db = await _database;
    await db.update('memories', {'pinned': pinned ? 1 : 0}, where: 'id = ?', whereArgs: [id]);
  }

  Future<void> deleteMemory(int id) async {
    final db = await _database;
    await db.delete('memories', where: 'id = ?', whereArgs: [id]);
  }

  /// Pinned memories, then those sharing words with [query], then the newest.
  Future<List<MemoryItem>> relevantMemories(String query, {int limit = 8}) async {
    final all = await listMemories();
    if (all.isEmpty) return const [];
    final words = _words(query);
    int score(MemoryItem m) {
      final mw = _words(m.text);
      return words.intersection(mw).length;
    }
    final scored = [for (final m in all) (m, score(m))];
    final pinned = [for (final (m, _) in scored) if (m.pinned) m];
    final matched = [
      for (final (m, s) in scored) if (!m.pinned && s > 0) (m, s),
    ]..sort((a, b) => b.$2.compareTo(a.$2));
    final rest = [for (final (m, s) in scored) if (!m.pinned && s == 0) m];
    final out = <MemoryItem>[...pinned, for (final (m, _) in matched) m, ...rest];
    return out.take(limit).toList();
  }

  static const _stop = {
    'the', 'a', 'an', 'and', 'or', 'of', 'to', 'in', 'on', 'for', 'is', 'are', 'was', 'be', 'my', 'we', 'our',
    'it', 'that', 'this', 'with', 'what', 'when', 'how', 'do', 'does', 'i', 'me', 'you', 'at', 'as', 'by', 'about',
  };

  static Set<String> _words(String s) => {
    for (final w in s.toLowerCase().split(RegExp(r'[^a-z0-9]+')))
      if (w.length > 2 && !_stop.contains(w)) w,
  };

  // -- chats ----------------------------------------------------------------

  Future<int> createChat({String title = 'New chat'}) async {
    final db = await _database;
    final n = _now();
    return db.insert('chats', {'title': title, 'created_at': n, 'updated_at': n});
  }

  /// The most recent chat, or a new one.
  Future<int> currentChatId() async {
    final db = await _database;
    final rows = await db.query('chats', columns: ['id'], orderBy: 'updated_at DESC, id DESC', limit: 1);
    if (rows.isNotEmpty) return rows.first['id'] as int;
    return createChat();
  }

  Future<int> addMessage(int chatId, String role, String body, {List<String> sources = const []}) async {
    final db = await _database;
    final n = _now();
    final id = await db.insert('messages', {
      'chat_id': chatId,
      'role': role,
      'body': body,
      'sources': jsonEncode(sources),
      'created_at': n,
    });
    await db.update('chats', {'updated_at': n}, where: 'id = ?', whereArgs: [chatId]);
    return id;
  }

  Future<void> setChatTitle(int chatId, String title) async {
    final db = await _database;
    final t = title.trim();
    await db.update('chats', {'title': t.length > 60 ? t.substring(0, 60) : t}, where: 'id = ?', whereArgs: [chatId]);
  }

  Future<List<StoredMessage>> messages(int chatId) async {
    final db = await _database;
    final rows = await db.query('messages', where: 'chat_id = ?', whereArgs: [chatId], orderBy: 'id ASC');
    return rows.map((r) {
      var src = <String>[];
      try {
        src = [for (final x in jsonDecode(r['sources'] as String) as List) '$x'];
      } catch (_) {}
      return StoredMessage(
        id: r['id'] as int,
        chatId: chatId,
        role: r['role'] as String,
        body: r['body'] as String,
        sources: src,
        createdAt: DateTime.fromMillisecondsSinceEpoch(r['created_at'] as int),
        reported: (r['reported'] as int) == 1,
      );
    }).toList();
  }

  Future<void> deleteChat(int chatId) async {
    final db = await _database;
    await db.delete('messages', where: 'chat_id = ?', whereArgs: [chatId]);
    await db.delete('chats', where: 'id = ?', whereArgs: [chatId]);
  }

  // -- reports --------------------------------------------------------------

  Future<void> addReport(int messageId, String reason, {String? note}) async {
    final db = await _database;
    await db.insert('reports', {'message_id': messageId, 'reason': reason, 'note': note, 'created_at': _now()});
    await db.update('messages', {'reported': 1}, where: 'id = ?', whereArgs: [messageId]);
  }

  Future<int> reportCount() async {
    final db = await _database;
    return Sqflite.firstIntValue(await db.rawQuery('SELECT COUNT(*) FROM reports')) ?? 0;
  }

  // -- wipe -----------------------------------------------------------------

  /// "Forget everything": memories, chats, messages and reports.
  Future<void> forgetEverything() async {
    final db = await _database;
    await db.transaction((t) async {
      for (final tbl in const ['memories', 'messages', 'chats', 'reports']) {
        await t.delete(tbl);
      }
    });
  }

  /// "Delete my data": remove the database file itself.
  Future<void> deleteDatabaseFile() async {
    try {
      await close();
      await deleteDatabase(p.join(await getDatabasesPath(), 'inkstone_assistant.db'));
    } catch (_) {
      // Fall back to emptying it.
      try {
        await forgetEverything();
      } catch (_) {}
    }
  }
}
