import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:inkstone/ai/ai_client.dart';
import 'package:inkstone/ai/assistant_store.dart';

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

  @override
  Future<List<AiModelInfo>> listModels() async => models;

  @override
  Future<void> verifyAccess() async {
    if (accessError != null) throw accessError!;
  }

  @override
  Stream<String> chat({required String system, required List<ChatTurn> messages, int maxTokens = 1024}) async* {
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

  final List<MemoryItem> mems = [];
  final List<StoredMessage> msgs = [];
  final List<(int, String, String?)> reports = [];
  final List<int> chats = [];
  int _id = 0;
  bool failMessages = false;

  @override
  Future<int> addMemory(String text, {String kind = 'fact', bool pinned = false, String source = 'you'}) async {
    final t = text.trim();
    final dup = mems.where((m) => m.text.toLowerCase() == t.toLowerCase());
    if (dup.isNotEmpty) return dup.first.id;
    final id = ++_id;
    mems.add(MemoryItem(id: id, text: t, kind: kind, pinned: pinned, source: source, createdAt: DateTime.now()));
    return id;
  }

  @override
  Future<List<MemoryItem>> listMemories() async => [...mems.where((m) => m.pinned), ...mems.where((m) => !m.pinned).toList().reversed];

  @override
  Future<void> updateMemory(int id, String text) async {
    final i = mems.indexWhere((m) => m.id == id);
    if (i >= 0) mems[i] = mems[i].copyWith(text: text.trim());
  }

  @override
  Future<void> setPinned(int id, bool pinned) async {
    final i = mems.indexWhere((m) => m.id == id);
    if (i >= 0) mems[i] = mems[i].copyWith(pinned: pinned);
  }

  @override
  Future<void> deleteMemory(int id) async => mems.removeWhere((m) => m.id == id);

  @override
  Future<List<MemoryItem>> relevantMemories(String query, {int limit = 8}) async => (await listMemories()).take(limit).toList();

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
    msgs.add(StoredMessage(id: id, chatId: chatId, role: role, body: body, sources: sources, createdAt: DateTime.now()));
    return id;
  }

  @override
  Future<List<StoredMessage>> messages(int chatId) async => msgs.where((m) => m.chatId == chatId).toList();

  @override
  Future<void> addReport(int messageId, String reason, {String? note}) async => reports.add((messageId, reason, note));

  @override
  Future<void> forgetEverything() async {
    mems.clear();
    msgs.clear();
    reports.clear();
    chats.clear();
  }

  @override
  Future<void> deleteDatabaseFile() async => forgetEverything();
}
