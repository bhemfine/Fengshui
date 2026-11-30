import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:inkstone/ai/ai_client.dart';
import 'package:inkstone/ai/assistant_store.dart';
import 'package:inkstone/ai/notebook.dart';
import 'package:inkstone/ai/notebook_keeper.dart';

/// A scriptable HTTP client for the provider tests. No real network.
class FakeHttp extends http.BaseClient {
  FakeHttp(this.handler);
  final Future<http.StreamedResponse> Function(http.Request req) handler;
  final List<http.Request> requests = [];

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) {
    final r = request as http.Request;
    requests.add(r);
    return handler(r);
  }
}

http.StreamedResponse jsonResp(Object body, {int status = 200}) => http.StreamedResponse(
  Stream.value(utf8.encode(body is String ? body : jsonEncode(body))),
  status,
  headers: {'content-type': 'application/json'},
);

http.StreamedResponse sseResp(List<String> chunks, {int status = 200}) => http.StreamedResponse(
  Stream.fromIterable([for (final c in chunks) utf8.encode(c)]),
  status,
  headers: {'content-type': 'text/event-stream'},
);

/// An [AiClient] that returns canned text (or fails) without any HTTP.
class FakeAiClient implements AiClient {
  FakeAiClient({this.pieces = const ['Hello'], this.error, this.models = const [AiModelInfo('m1')], this.accessError, this.hold, this.pieceDelay = Duration.zero});
  Duration pieceDelay;
  List<String> pieces;
  AiException? error;
  AiException? accessError;
  List<AiModelInfo> models;

  /// If set, the stream waits on this before sending pieces.
  Completer<void>? hold;

  String? lastSystem;
  List<ChatTurn>? lastMessages;
  int chatCalls = 0;

  /// Note-taking requests (the notebook keeper) are answered separately so they
  /// never count as chat answers.
  int extractCalls = 0;
  int summaryCalls = 0;
  String? lastExtractPrompt;
  String extractionReply = '{"notes":[],"forget":[],"summary":null}';
  String summaryReply = '{"notes":[],"forget":[],"summary":"They asked about their year."}';
  Object? extractionError;

  /// If set, note-taking requests wait on this (a slow provider).
  Completer<void>? extractionHold;

  /// Tool steps the fake model answers with, in order. Empty: the model
  /// "cannot use tools", so the app falls back to plain streamed chat.
  final List<AiStep> steps = [];
  final List<List<AiMessage>> stepMessages = [];
  List<AiTool>? lastTools;
  String? lastStepSystem;

  @override
  Future<AiStep> step({required String system, required List<AiMessage> messages, required List<AiTool> tools, int maxTokens = 1200}) async {
    if (steps.isEmpty) throw AiException(AiErrorKind.toolsUnsupported, 'no tools');
    lastTools = tools;
    lastStepSystem = system;
    stepMessages.add(List.of(messages));
    if (error != null) throw error!;
    if (hold != null) await hold!.future;
    return steps.removeAt(0);
  }

  @override
  Future<List<AiModelInfo>> listModels() async => models;

  @override
  Future<void> verifyAccess() async {
    if (accessError != null) throw accessError!;
  }

  @override
  Stream<String> chat({required String system, required List<ChatTurn> messages, int maxTokens = 1024}) async* {
    if (system.contains(notebookKeeperMarker)) {
      final endOfChat = system.contains('REQUIRED. Rewrite');
      if (endOfChat) {
        summaryCalls++;
      } else {
        extractCalls++;
      }
      lastExtractPrompt = messages.first.content;
      await Future<void>.value();
      if (extractionHold != null) await extractionHold!.future;
      if (extractionError != null) throw extractionError!;
      yield endOfChat ? summaryReply : extractionReply;
      return;
    }
    chatCalls++;
    lastSystem = system;
    lastMessages = messages;
    if (hold != null) await hold!.future;
    if (error != null) throw error!;
    for (final p in pieces) {
      yield p;
      await Future<void>.delayed(pieceDelay);
    }
  }
}

/// In-memory stand-in for widget tests (real SQLite needs real async).
class FakeAssistantStore extends AssistantStore {
  FakeAssistantStore() : super(() async => throw UnimplementedError());

  final List<NoteEntry> notes = [];
  final Map<String, String> meta = {};
  final List<StoredMessage> msgs = [];
  final List<(int, String, String?)> reports = [];
  final List<int> chats = [];
  final Set<int> digested = {};
  int _id = 0;
  bool failMessages = false;

  @override
  Future<List<NoteEntry>> listNotes() async => [...notes]..sort((a, b) => b.updatedAt.compareTo(a.updatedAt));

  @override
  Future<int> insertNote({
    required NotebookSection section,
    required String subject,
    required String text,
    bool pinned = false,
    String source = 'auto',
    DateTime? at,
  }) async {
    final id = ++_id;
    final t = at ?? DateTime.now();
    notes.add(NoteEntry(id: id, section: section, subject: subject, text: text, pinned: pinned, source: source, createdAt: t, updatedAt: t));
    return id;
  }

  @override
  Future<void> updateNote(int id, {String? text, String? subject, NotebookSection? section, String? source, DateTime? touch}) async {
    final i = notes.indexWhere((n) => n.id == id);
    if (i < 0) return;
    final o = notes[i];
    notes[i] = NoteEntry(
      id: id,
      section: section ?? o.section,
      subject: subject ?? o.subject,
      text: text ?? o.text,
      pinned: o.pinned,
      source: source ?? o.source,
      createdAt: o.createdAt,
      updatedAt: touch ?? o.updatedAt,
    );
  }

  @override
  Future<void> setPinned(int id, bool pinned) async {
    final i = notes.indexWhere((n) => n.id == id);
    if (i < 0) return;
    final o = notes[i];
    notes[i] = NoteEntry(id: id, section: o.section, subject: o.subject, text: o.text, pinned: pinned, source: o.source, createdAt: o.createdAt, updatedAt: o.updatedAt);
  }

  @override
  Future<void> deleteNote(int id) async => notes.removeWhere((n) => n.id == id);

  @override
  Future<String?> getMeta(String key) async => meta[key];

  @override
  Future<void> setMeta(String key, String? value) async {
    if (value == null) {
      meta.remove(key);
    } else {
      meta[key] = value;
    }
  }

  @override
  Future<void> markChatDigested(int chatId) async => digested.add(chatId);

  @override
  Future<List<int>> undigestedChats({int? except}) async => [
    for (final c in chats)
      if (!digested.contains(c) && c != except && msgs.any((m) => m.chatId == c && m.role == 'user')) c,
  ];

  @override
  Future<int> pruneChats({required int keepDigested, required int keepAny, int? protect}) async {
    final ordered = chats.reversed.toList(); // newest first
    final drop = <int>[];
    var seen = 0;
    for (var i = 0; i < ordered.length; i++) {
      final id = ordered[i];
      final d = digested.contains(id);
      if (d) seen++;
      if (id == protect || i == 0) continue;
      if (i >= keepAny || (d && seen > keepDigested)) drop.add(id);
    }
    for (final id in drop) {
      chats.remove(id);
      msgs.removeWhere((m) => m.chatId == id);
    }
    return drop.length;
  }

  @override
  Future<int> createChat({String title = 'New chat'}) async {
    final id = ++_id;
    chats.add(id);
    return id;
  }

  @override
  Future<int> currentChatId() async => chats.isEmpty ? createChat() : chats.last;

  @override
  Future<int> addMessage(int chatId, String role, String body, {List<String> sources = const []}) async {
    if (failMessages) throw StateError('db down');
    final id = ++_id;
    if (role == 'user') digested.remove(chatId);
    msgs.add(StoredMessage(id: id, chatId: chatId, role: role, body: body, sources: sources, createdAt: DateTime.now()));
    return id;
  }

  @override
  Future<List<StoredMessage>> messages(int chatId) async => msgs.where((m) => m.chatId == chatId).toList();

  @override
  Future<void> addReport(int messageId, String reason, {String? note}) async => reports.add((messageId, reason, note));

  @override
  Future<void> forgetEverything() async {
    markWiped();
    notes.clear();
    meta.clear();
    digested.clear();
    msgs.clear();
    reports.clear();
    chats.clear();
  }

  @override
  Future<void> deleteDatabaseFile() async => forgetEverything();
}
