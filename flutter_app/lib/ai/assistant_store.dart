import 'dart:convert';

import 'package:path/path.dart' as p;
import 'package:sqflite/sqflite.dart';

import '../data/data_cipher.dart';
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

/// Assistant notebook, chat history and answer reports. SQLite on this phone
/// only. Everything the user or the assistant wrote (note text and subject,
/// messages, the summary, chat titles, report notes) is encrypted with
/// [DataCipher] before it is stored; ids, dates and flags are not.
/// "Forget everything" and "Delete my data" remove it.
class AssistantStore {
  AssistantStore(this._open);

  /// For tests: a throwaway in-memory database (set sqflite's databaseFactory first).
  /// For tests: a database file at [path].
  AssistantStore.atPath(String path) : _open = (() => _openAt(path));

  AssistantStore.inMemory() : _open = (() => _openAt(inMemoryDatabasePath));

  /// The app-wide store. Tests replace it with an in-memory fake.
  static AssistantStore instance = AssistantStore(_openDefault);

  final DbOpener _open;
  Database? _db;

  /// Goes up by one on every wipe ("Forget everything", "Delete my data").
  /// Background note-taking reads it when it starts and checks it again
  /// before writing, so a request that was still running cannot put the
  /// deleted notes or summary back.
  int get epoch => _epoch;
  int _epoch = 0;

  /// Called by every wipe before it deletes anything.
  void markWiped() => _epoch++;
  Future<Database>? _opening;

  static Future<Database> _openDefault() async =>
      _openAt(p.join(await getDatabasesPath(), 'inkstone_assistant.db'));

  static const _schemaVersion = 2;

  static Future<Database> _openAt(String path) => openDatabase(
    path,
    version: _schemaVersion,
    onCreate: (db, v) async {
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
      await _createNotebook(db);
    },
    onUpgrade: (db, from, to) async {
      if (from < 2) {
        await _createNotebook(db);
        await db.execute('ALTER TABLE chats ADD COLUMN digested INTEGER NOT NULL DEFAULT 0');
        // The old Keep/Dismiss memories become notes under Preferences, marked as the user's own.
        try {
          final old = await db.query('memories');
          for (final r in old) {
            final created = r['created_at'] as int;
            await db.insert('notes', {
              'section': NotebookSection.preferences.name,
              'subject': '',
              'text': r['text'],
              'pinned': r['pinned'],
              'source': 'you',
              'created_at': created,
              'updated_at': created,
            });
          }
          await db.execute('DROP TABLE memories');
        } catch (_) {}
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
    await db.execute('''CREATE TABLE meta(
      key TEXT PRIMARY KEY,
      value TEXT NOT NULL)''');
  }

  Future<Database> get _database async {
    final d = _db;
    if (d != null && d.isOpen) return d;
    return _opening ??= _open().then((x) async {
      await _encryptOldRows(x);
      _db = x;
      return x;
    }).whenComplete(() => _opening = null);
  }

  static Future<String> _enc(String s) => DataCipher.encrypt(s);
  static Future<String> _dec(Object? s) async => (await DataCipher.decrypt(s as String?)) ?? '';

  /// Databases written before encryption: encrypt their text once.
  static Future<void> _encryptOldRows(Database db) async {
    try {
      final done = await db.query('meta', where: 'key = ?', whereArgs: ['cipher.v1'], limit: 1);
      if (done.isNotEmpty) return;
      Future<void> table(String t, List<String> cols, {String idCol = 'id'}) async {
        for (final r in await db.query(t)) {
          final values = <String, Object?>{};
          for (final c in cols) {
            final v = r[c];
            if (v is String && v.isNotEmpty && !DataCipher.isEncrypted(v)) values[c] = await _enc(v);
          }
          if (values.isNotEmpty) await db.update(t, values, where: '$idCol = ?', whereArgs: [r[idCol]]);
        }
      }
      await table('notes', ['text', 'subject']);
      await table('messages', ['body']);
      await table('chats', ['title']);
      await table('reports', ['note']);
      await table('meta', ['value'], idCol: 'key');
      await db.insert('meta', {'key': 'cipher.v1', 'value': 'done'}, conflictAlgorithm: ConflictAlgorithm.replace);
    } catch (_) {
      // Tried again at the next start.
    }
  }

  Future<void> close() async {
    final d = _db;
    _db = null;
    if (d != null && d.isOpen) await d.close();
  }

  int _now() => DateTime.now().millisecondsSinceEpoch;

  // -- notebook -------------------------------------------------------------

  Future<NoteEntry> _note(Map<String, Object?> r) async => NoteEntry(
    id: r['id'] as int,
    section: NotebookSection.parse(r['section'] as String) ?? NotebookSection.preferences,
    subject: await _dec(r['subject']),
    text: await _dec(r['text']),
    pinned: (r['pinned'] as int) == 1,
    source: (r['source'] as String?) ?? 'auto',
    createdAt: DateTime.fromMillisecondsSinceEpoch(r['created_at'] as int),
    updatedAt: DateTime.fromMillisecondsSinceEpoch(r['updated_at'] as int),
  );

  /// Newest-touched first.
  Future<List<NoteEntry>> listNotes() async {
    final db = await _database;
    final rows = await db.query('notes', orderBy: 'updated_at DESC, id DESC');
    return [for (final r in rows) await _note(r)];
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
    final t = (at ?? DateTime.now()).millisecondsSinceEpoch;
    return db.insert('notes', {
      'section': section.name,
      'subject': await _enc(subject),
      'text': await _enc(text),
      'pinned': pinned ? 1 : 0,
      'source': source,
      'created_at': t,
      'updated_at': t,
    });
  }

  /// Changes the given fields; [touch] sets "last updated" (otherwise it stays).
  Future<void> updateNote(int id, {String? text, String? subject, NotebookSection? section, String? source, DateTime? touch}) async {
    final values = <String, Object?>{
      if (text != null) 'text': await _enc(text),
      if (subject != null) 'subject': await _enc(subject),
      if (section != null) 'section': section.name,
      'source': ?source,
      if (touch != null) 'updated_at': touch.millisecondsSinceEpoch,
    };
    if (values.isEmpty) return;
    final db = await _database;
    await db.update('notes', values, where: 'id = ?', whereArgs: [id]);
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
    final rows = await db.query('meta', where: 'key = ?', whereArgs: [key], limit: 1);
    return rows.isEmpty ? null : await _dec(rows.first['value']);
  }

  /// A null value removes the key.
  Future<void> setMeta(String key, String? value) async {
    final db = await _database;
    if (value == null) {
      await db.delete('meta', where: 'key = ?', whereArgs: [key]);
    } else {
      await db.insert('meta', {'key': key, 'value': await _enc(value)}, conflictAlgorithm: ConflictAlgorithm.replace);
    }
  }

  // -- chats ----------------------------------------------------------------

  Future<int> createChat({String title = 'New chat'}) async {
    final db = await _database;
    final n = _now();
    return db.insert('chats', {'title': await _enc(title), 'created_at': n, 'updated_at': n});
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
      'body': await _enc(body),
      'sources': jsonEncode(sources),
      'created_at': n,
    });
    // A new user message means the chat has something the summary has not seen yet.
    await db.update('chats', {'updated_at': n, if (role == 'user') 'digested': 0}, where: 'id = ?', whereArgs: [chatId]);
    return id;
  }

  Future<void> setChatTitle(int chatId, String title) async {
    final db = await _database;
    final t = title.trim();
    await db.update('chats', {'title': await _enc(t.length > 60 ? t.substring(0, 60) : t)}, where: 'id = ?', whereArgs: [chatId]);
  }

  Future<List<StoredMessage>> messages(int chatId) async {
    final db = await _database;
    final rows = await db.query('messages', where: 'chat_id = ?', whereArgs: [chatId], orderBy: 'id ASC');
    final out = <StoredMessage>[];
    for (final r in rows) {
      var src = <String>[];
      try {
        src = [for (final x in jsonDecode(r['sources'] as String) as List) '$x'];
      } catch (_) {}
      out.add(StoredMessage(
        id: r['id'] as int,
        chatId: chatId,
        role: r['role'] as String,
        body: await _dec(r['body']),
        sources: src,
        createdAt: DateTime.fromMillisecondsSinceEpoch(r['created_at'] as int),
        reported: (r['reported'] as int) == 1,
      ));
    }
    return out;
  }

  Future<void> markChatDigested(int chatId) async {
    final db = await _database;
    await db.update('chats', {'digested': 1}, where: 'id = ?', whereArgs: [chatId]);
  }

  /// Chats with something the user said that have not been folded into the notebook yet.
  Future<List<int>> undigestedChats({int? except}) async {
    final db = await _database;
    final rows = await db.rawQuery(
      "SELECT c.id FROM chats c WHERE c.digested = 0 AND EXISTS (SELECT 1 FROM messages m WHERE m.chat_id = c.id AND m.role = 'user') ORDER BY c.id ASC",
    );
    return [for (final r in rows) if ((r['id'] as int) != except) r['id'] as int];
  }

  /// Drops old chats: keeps the newest chat always, [keepDigested] summarised ones,
  /// and at most [keepAny] in total. Returns how many were removed.
  Future<int> pruneChats({required int keepDigested, required int keepAny, int? protect}) async {
    final db = await _database;
    final rows = await db.query('chats', columns: ['id', 'digested'], orderBy: 'updated_at DESC, id DESC');
    final drop = <int>[];
    var seenDigested = 0;
    for (var i = 0; i < rows.length; i++) {
      final id = rows[i]['id'] as int;
      final d = (rows[i]['digested'] as int) == 1;
      if (d) seenDigested++;
      if (id == protect || i == 0) continue;
      if (i >= keepAny || (d && seenDigested > keepDigested)) drop.add(id);
    }
    for (final id in drop) {
      await deleteChat(id);
    }
    return drop.length;
  }

  Future<void> deleteChat(int chatId) async {
    final db = await _database;
    await db.delete('messages', where: 'chat_id = ?', whereArgs: [chatId]);
    await db.delete('chats', where: 'id = ?', whereArgs: [chatId]);
  }

  // -- reports --------------------------------------------------------------

  Future<void> addReport(int messageId, String reason, {String? note}) async {
    final db = await _database;
    await db.insert('reports', {'message_id': messageId, 'reason': reason, 'note': note == null ? null : await _enc(note), 'created_at': _now()});
    await db.update('messages', {'reported': 1}, where: 'id = ?', whereArgs: [messageId]);
  }

  Future<int> reportCount() async {
    final db = await _database;
    return Sqflite.firstIntValue(await db.rawQuery('SELECT COUNT(*) FROM reports')) ?? 0;
  }

  // -- backup ---------------------------------------------------------------

  static const _textCols = {
    'notes': ['text', 'subject'],
    'messages': ['body'],
    'chats': ['title'],
    'reports': ['note'],
    'meta': ['value'],
  };

  /// Every row of every table, with the text decrypted (the backup file is
  /// encrypted with the user's passphrase instead).
  Future<Map<String, List<Map<String, Object?>>>> exportAll() async {
    final db = await _database;
    final out = <String, List<Map<String, Object?>>>{};
    for (final t in _textCols.keys) {
      final rows = <Map<String, Object?>>[];
      for (final r in await db.query(t)) {
        final m = Map<String, Object?>.from(r);
        for (final c in _textCols[t]!) {
          if (m[c] is String) m[c] = await _dec(m[c]);
        }
        rows.add(m);
      }
      out[t] = rows;
    }
    return out;
  }

  /// Replaces everything with [data] from [exportAll] (a restore).
  Future<void> importAll(Map<String, Object?> data) async {
    markWiped();
    final db = await _database;
    final enc = <String, List<Map<String, Object?>>>{};
    for (final t in _textCols.keys) {
      final rows = data[t];
      if (rows is! List) continue;
      enc[t] = [
        for (final r in rows)
          if (r is Map)
            {
              for (final e in Map<String, Object?>.from(r).entries)
                e.key: _textCols[t]!.contains(e.key) && e.value is String ? await _enc(e.value as String) : e.value,
            },
      ];
    }
    await db.transaction((tx) async {
      for (final t in _textCols.keys) {
        await tx.delete(t);
        for (final r in enc[t] ?? const <Map<String, Object?>>[]) {
          await tx.insert(t, r, conflictAlgorithm: ConflictAlgorithm.replace);
        }
      }
    });
  }

  // -- wipe -----------------------------------------------------------------

  /// "Forget everything": the notebook, chats, messages and reports.
  Future<void> forgetEverything() async {
    markWiped();
    final db = await _database;
    await db.transaction((t) async {
      for (final tbl in const ['notes', 'meta', 'messages', 'chats', 'reports']) {
        await t.delete(tbl);
      }
    });
  }

  /// "Delete my data": remove the database file itself.
  Future<void> deleteDatabaseFile() async {
    markWiped();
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
