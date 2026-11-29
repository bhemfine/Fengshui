import 'dart:convert';

import 'package:path/path.dart' as p;
import 'package:sqflite/sqflite.dart';

import 'notebook.dart';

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

/// The assistant's notebook, chat history and answer reports. SQLite on this phone
/// only. Not encrypted yet (PLAN.md section 24: SQLCipher is a later phase);
/// "Forget everything" and "Delete my data" remove it.
class AssistantStore {
  AssistantStore(this._open);

  /// For tests: a throwaway in-memory database (set sqflite's databaseFactory first).
  AssistantStore.inMemory() : _open = (() => _openAt(inMemoryDatabasePath));

  /// For tests: a database file at [path] (to check that data survives, and upgrades).
  AssistantStore.atPath(String path) : _open = (() => _openAt(path));

  /// The app-wide store. Tests replace it with an in-memory fake.
  static AssistantStore instance = AssistantStore(_openDefault);

  final DbOpener _open;
  Database? _db;
  Future<Database>? _opening;

  static Future<Database> _openDefault() async =>
      _openAt(p.join(await getDatabasesPath(), 'inkstone_assistant.db'));

  static Future<Database> _openAt(String path) => openDatabase(
    path,
    version: 2,
    onCreate: (db, v) async {
      await _createNotebook(db);
      await db.execute('''CREATE TABLE chats(
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        title TEXT NOT NULL,
        created_at INTEGER NOT NULL,
        updated_at INTEGER NOT NULL,
        digested INTEGER NOT NULL DEFAULT 0)''');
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
    onUpgrade: (db, from, to) async {
      if (from < 2) {
        // Version 1 had a flat list of kept notes. They become Preferences.
        await _createNotebook(db);
        await db.execute('ALTER TABLE chats ADD COLUMN digested INTEGER NOT NULL DEFAULT 0');
        final old = await db.query('memories');
        for (final r in old) {
          await db.insert('notes', {
            'section': NotebookSection.preferences.name,
            'subject': '',
            'text': r['text'],
            'pinned': r['pinned'],
            'source': 'you',
            'created_at': r['created_at'],
            'updated_at': r['created_at'],
          });
        }
        await db.execute('DROP TABLE memories');
      }
    },
  );

  static Future<void> _createNotebook(Database db) async {
    await db.execute('''CREATE TABLE notes(
      id INTEGER PRIMARY KEY AUTOINCREMENT,
      section TEXT NOT NULL,
      subject TEXT NOT NULL DEFAULT '',
      text TEXT NOT NULL,
      pinned INTEGER NOT NULL DEFAULT 0,
      source TEXT NOT NULL DEFAULT 'auto',
      created_at INTEGER NOT NULL,
      updated_at INTEGER NOT NULL)''');
    await db.execute('CREATE TABLE meta(key TEXT PRIMARY KEY, value TEXT NOT NULL)');
  }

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

  // -- notebook -------------------------------------------------------------

  NoteEntry _note(Map<String, Object?> r) => NoteEntry(
    id: r['id'] as int,
    section: NotebookSection.parse(r['section'] as String) ?? NotebookSection.preferences,
    subject: r['subject'] as String,
    text: r['text'] as String,
    pinned: (r['pinned'] as int) == 1,
    source: r['source'] as String,
    createdAt: DateTime.fromMillisecondsSinceEpoch(r['created_at'] as int),
    updatedAt: DateTime.fromMillisecondsSinceEpoch(r['updated_at'] as int),
  );

  /// Every note, newest change first. (The notebook is small and bounded, see [NotebookLimits].)
  Future<List<NoteEntry>> listNotes() async {
    final db = await _database;
    final rows = await db.query('notes', orderBy: 'updated_at DESC, id DESC');
    return rows.map(_note).toList();
  }

  Future<int> insertNote({
    required NotebookSection section,
    required String subject,
    required String text,
    bool pinned = false,
    String source = 'auto',
    DateTime? at,
  }) async {
    final db = await _database;
    final n = (at ?? DateTime.now()).millisecondsSinceEpoch;
    return db.insert('notes', {
      'section': section.name,
      'subject': subject,
      'text': text,
      'pinned': pinned ? 1 : 0,
      'source': source,
      'created_at': n,
      'updated_at': n,
    });
  }

  /// Changes the given fields. [touch] sets the "last changed" time.
  Future<void> updateNote(
    int id, {
    String? text,
    String? subject,
    NotebookSection? section,
    String? source,
    DateTime? touch,
  }) async {
    final db = await _database;
    final v = <String, Object?>{
      if (text != null) 'text': text,
      if (subject != null) 'subject': subject,
      if (section != null) 'section': section.name,
      if (source != null) 'source': source,
      if (touch != null) 'updated_at': touch.millisecondsSinceEpoch,
    };
    if (v.isEmpty) return;
    await db.update('notes', v, where: 'id = ?', whereArgs: [id]);
  }

  Future<void> setPinned(int id, bool pinned) async {
    final db = await _database;
    await db.update('notes', {'pinned': pinned ? 1 : 0}, where: 'id = ?', whereArgs: [id]);
  }

  Future<void> deleteNote(int id) async {
    final db = await _database;
    await db.delete('notes', where: 'id = ?', whereArgs: [id]);
  }

  Future<String?> getMeta(String key) async {
    final db = await _database;
    final r = await db.query('meta', where: 'key = ?', whereArgs: [key], limit: 1);
    return r.isEmpty ? null : r.first['value'] as String;
  }

  /// Null removes the value.
  Future<void> setMeta(String key, String? value) async {
    final db = await _database;
    if (value == null) {
      await db.delete('meta', where: 'key = ?', whereArgs: [key]);
    } else {
      await db.insert('meta', {'key': key, 'value': value}, conflictAlgorithm: ConflictAlgorithm.replace);
    }
  }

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

  Future<void> markChatDigested(int chatId) async {
    final db = await _database;
    await db.update('chats', {'digested': 1}, where: 'id = ?', whereArgs: [chatId]);
  }

  /// Chats not yet folded into the summary that have at least one question, oldest first.
  Future<List<int>> undigestedChats({int? except}) async {
    final db = await _database;
    final rows = await db.rawQuery(
      "SELECT c.id FROM chats c WHERE c.digested = 0 AND EXISTS (SELECT 1 FROM messages m WHERE m.chat_id = c.id AND m.role = 'user') "
      'ORDER BY c.updated_at ASC, c.id ASC',
    );
    return [for (final r in rows) r['id'] as int, ]..removeWhere((id) => id == except);
  }

  /// Deletes old chats: summarised ones beyond [keepDigested], any beyond [keepAny]. [protect] is never deleted.
  Future<int> pruneChats({required int keepDigested, required int keepAny, int? protect}) async {
    final db = await _database;
    final rows = await db.query('chats', columns: ['id', 'digested'], orderBy: 'updated_at DESC, id DESC');
    final drop = <int>[];
    var digestedSeen = 0;
    for (var i = 0; i < rows.length; i++) {
      final id = rows[i]['id'] as int;
      final digested = (rows[i]['digested'] as int) == 1;
      if (digested) digestedSeen++;
      if (id == protect || i == 0) continue; // never the newest chat
      if (i >= keepAny || (digested && digestedSeen > keepDigested)) drop.add(id);
    }
    for (final id in drop) {
      await deleteChat(id);
    }
    return drop.length;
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

  /// "Forget everything": the notebook, chats, messages and reports.
  Future<void> forgetEverything() async {
    final db = await _database;
    await db.transaction((t) async {
      for (final tbl in const ['notes', 'meta', 'messages', 'chats', 'reports']) {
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
