import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

import 'ai_settings.dart';

enum AiErrorKind {
  badKey,
  forbidden,
  notFound,
  rateLimit,
  server,
  network,
  timeout,
  badUrl,
  insecureUrl,
  badResponse,
  noModel,

  /// The model or server cannot use tools; the app falls back to plain chat.
  toolsUnsupported,

  /// The model cannot read pictures.
  noVision,
}

/// Anything that goes wrong talking to a provider. [message] is already safe
/// to show: provider text is shortened and any key-looking text is removed.
class AiException implements Exception {
  AiException(this.kind, this.message, {this.status});
  final AiErrorKind kind;
  final String message;
  final int? status;

  @override
  String toString() => message;
}

/// A picture sent with a question. Kept in memory only for the request.
class AiImage {
  const AiImage(this.bytes, {this.mime = 'image/jpeg'});
  final List<int> bytes;
  final String mime;
  String get base64Data => base64Encode(bytes);
}

class ChatTurn {
  const ChatTurn(this.role, this.content, {this.images = const []});

  /// 'user' or 'assistant'.
  final String role;
  final String content;

  /// Pictures for this turn (only the latest question carries any).
  final List<AiImage> images;
}

Object _anthropicContent(String text, List<AiImage> images) => images.isEmpty
    ? text
    : [
        for (final im in images) {'type': 'image', 'source': {'type': 'base64', 'media_type': im.mime, 'data': im.base64Data}},
        {'type': 'text', 'text': text.isEmpty ? '(see the picture)' : text},
      ];

Object _openAiContent(String text, List<AiImage> images) => images.isEmpty
    ? text
    : [
        {'type': 'text', 'text': text.isEmpty ? '(see the picture)' : text},
        for (final im in images) {'type': 'image_url', 'image_url': {'url': 'data:${im.mime};base64,${im.base64Data}'}},
      ];

/// True when an error body says the model cannot take images.
bool _saysNoVision(String body) {
  final b = body.toLowerCase();
  return (b.contains('image') || b.contains('vision') || b.contains('multimodal')) &&
      (b.contains('not support') || b.contains('unsupported') || b.contains('does not support') || b.contains('not available') || b.contains('invalid'));
}

/// A function the model may call, with a JSON Schema for its arguments.
class AiTool {
  const AiTool({required this.name, required this.description, required this.parameters});
  final String name;
  final String description;
  final Map<String, Object?> parameters;
}

class AiToolCall {
  const AiToolCall({required this.id, required this.name, required this.args});
  final String id;
  final String name;
  final Map<String, Object?> args;
}

class AiToolResult {
  const AiToolResult({required this.callId, required this.name, required this.content});
  final String callId;
  final String name;
  final String content;
}

/// One message in a conversation that uses tools.
class AiMessage {
  const AiMessage.user(this.text, {this.images = const []}) : role = 'user', toolCalls = const [], toolResults = const [];
  const AiMessage.assistant(this.text, {this.toolCalls = const []}) : role = 'assistant', toolResults = const [], images = const [];
  const AiMessage.toolResults(this.toolResults) : role = 'tool', text = '', toolCalls = const [], images = const [];
  final String role;
  final String text;
  final List<AiImage> images;
  final List<AiToolCall> toolCalls;
  final List<AiToolResult> toolResults;
}

/// What the model answered in one step: text, tool calls, or both.
class AiStep {
  const AiStep({this.text = '', this.toolCalls = const []});
  final String text;
  final List<AiToolCall> toolCalls;
}

class AiModelInfo {
  const AiModelInfo(this.id, {this.name});
  final String id;
  final String? name;
  String get label => (name == null || name!.isEmpty || name == id) ? id : '$name  ·  $id';
}

/// Hides anything that looks like an API key before text is shown or kept.
String redactSecrets(String text, {String? key}) {
  var t = text;
  if (key != null && key.length >= 6) t = t.replaceAll(key, '[key hidden]');
  t = t.replaceAll(RegExp(r'sk-[A-Za-z0-9_\-\.\*]{4,}'), '[key hidden]');
  t = t.replaceAll(RegExp(r'Bearer\s+[A-Za-z0-9_\-\.]{8,}'), 'Bearer [key hidden]');
  if (t.length > 240) t = '${t.substring(0, 240)}…';
  return t;
}

// ---------------------------------------------------------------------------
// Addresses

/// True for hosts on the user's own network: loopback, home or office LAN,
/// Tailscale (100.64.0.0/10 and *.ts.net), link-local, `.local`/`.lan` names
/// and single-word host names.
bool isPrivateHost(String host) {
  final h = host.toLowerCase();
  if (h.isEmpty) return false;
  if (h == 'localhost' || h.endsWith('.localhost')) return true;
  if (h.endsWith('.local') || h.endsWith('.lan') || h.endsWith('.ts.net') || h.endsWith('.home.arpa')) {
    return true;
  }
  final v4 = RegExp(r'^(\d{1,3})\.(\d{1,3})\.(\d{1,3})\.(\d{1,3})$').firstMatch(h);
  if (v4 != null) {
    final o = [for (var i = 1; i <= 4; i++) int.parse(v4.group(i)!)];
    if (o.any((x) => x > 255)) return false;
    if (o[0] == 10) return true;
    if (o[0] == 127) return true;
    if (o[0] == 192 && o[1] == 168) return true;
    if (o[0] == 172 && o[1] >= 16 && o[1] <= 31) return true;
    if (o[0] == 100 && o[1] >= 64 && o[1] <= 127) return true;
    if (o[0] == 169 && o[1] == 254) return true;
    return false;
  }
  if (h.contains(':')) {
    // IPv6 literal (Uri.host has no brackets).
    return h == '::1' || h.startsWith('fc') || h.startsWith('fd') || h.startsWith('fe8') ||
        h.startsWith('fe9') || h.startsWith('fea') || h.startsWith('feb');
  }
  return !h.contains('.'); // bare host name such as "mypc"
}

/// A cleaned custom base URL, or an [AiException] saying what is wrong.
/// "192.168.1.5:11434" becomes "http://192.168.1.5:11434/v1".
Uri normaliseCustomBaseUrl(String input) {
  var s = input.trim();
  if (s.isEmpty) throw AiException(AiErrorKind.badUrl, 'Enter the server address, for example http://192.168.1.20:11434/v1');
  if (!s.contains('://')) {
    final host = s.split('/').first.split(':').first;
    s = '${isPrivateHost(host) ? 'http' : 'https'}://$s';
  }
  Uri u;
  try {
    u = Uri.parse(s);
  } catch (_) {
    throw AiException(AiErrorKind.badUrl, 'That address is not valid.');
  }
  if ((u.scheme != 'http' && u.scheme != 'https') || u.host.isEmpty) {
    throw AiException(AiErrorKind.badUrl, 'The address must start with http:// or https://');
  }
  if (u.scheme == 'http' && !isPrivateHost(u.host)) {
    throw AiException(
      AiErrorKind.insecureUrl,
      'Plain http is only allowed for servers on your own network (home Wi-Fi, 192.168.x, 10.x or Tailscale). Use https for servers on the internet.',
    );
  }
  var path = u.path;
  for (final tail in const ['/chat/completions', '/models']) {
    if (path.endsWith(tail)) path = path.substring(0, path.length - tail.length);
  }
  while (path.endsWith('/')) {
    path = path.substring(0, path.length - 1);
  }
  if (path.isEmpty) path = '/v1';
  return Uri(scheme: u.scheme, host: u.host, port: u.hasPort ? u.port : null, path: path);
}

/// Shown in the settings screen when the address is plain http.
bool isCleartext(String baseUrl) {
  final s = baseUrl.trim().toLowerCase();
  if (s.startsWith('http://')) return true;
  if (s.contains('://') || s.isEmpty) return false;
  return isPrivateHost(s.split('/').first.split(':').first);
}

// ---------------------------------------------------------------------------
// Clients

abstract class AiClient {
  /// Models the provider offers. Throws [AiException].
  Future<List<AiModelInfo>> listModels();

  /// Checks the address and key, without spending tokens when possible.
  Future<void> verifyAccess();

  /// Streams the answer in small pieces. Throws [AiException] (also mid-stream).
  Stream<String> chat({
    required String system,
    required List<ChatTurn> messages,
    int maxTokens = 1024,
  });

  /// One non-streamed step with [tools] offered. Throws [AiException];
  /// [AiErrorKind.toolsUnsupported] when the model cannot use tools.
  Future<AiStep> step({
    required String system,
    required List<AiMessage> messages,
    required List<AiTool> tools,
    int maxTokens = 1200,
  });
}

/// True when an error body says the model or server does not do tools.
bool _saysNoTools(String body) {
  final b = body.toLowerCase();
  return b.contains('tool') && (b.contains('not support') || b.contains('unsupported') || b.contains('does not support') || b.contains('not available'));
}

AiClient createAiClient(AiConfig config, {http.Client? httpClient, AiTimeouts timeouts = const AiTimeouts()}) {
  final c = httpClient ?? http.Client();
  return switch (config.provider) {
    AiProvider.claude => AnthropicClient(config, c, timeouts),
    AiProvider.openRouter || AiProvider.custom => OpenAiCompatClient(config, c, timeouts),
  };
}

/// The screens build clients through this, so tests can inject a mocked HTTP client.
AiClient Function(AiConfig) aiClientFactory = (c) => createAiClient(c);

class AiTimeouts {
  const AiTimeouts({
    this.request = const Duration(seconds: 20),
    this.firstByte = const Duration(seconds: 90),
    this.idle = const Duration(seconds: 60),
  });
  final Duration request, firstByte, idle;
}

const _noVisionMessage = 'This model cannot read pictures. Choose a model that can see images in AI assistant settings, or ask without the photo.';

abstract class _BaseClient implements AiClient {
  _BaseClient(this.config, this.client, this.timeouts);
  final AiConfig config;
  final http.Client client;
  final AiTimeouts timeouts;

  String get _key => config.apiKey ?? '';

  AiException _err(AiErrorKind k, String m, {int? status}) =>
      AiException(k, redactSecrets(m, key: config.apiKey), status: status);

  /// Turns an HTTP failure into a readable error.
  AiException _httpError(int status, String body) {
    var detail = '';
    try {
      final j = jsonDecode(body);
      if (j is Map) {
        final e = j['error'];
        if (e is Map && e['message'] != null) {
          detail = '${e['message']}';
        } else if (e is String) {
          detail = e;
        } else if (j['message'] != null) {
          detail = '${j['message']}';
        }
      }
    } catch (_) {
      detail = body.trim();
    }
    detail = redactSecrets(detail, key: config.apiKey);
    final suffix = detail.isEmpty ? '' : ' ($detail)';
    if (status == 401) {
      return _err(AiErrorKind.badKey, 'The key was not accepted. Check it and try again.$suffix', status: status);
    }
    if (status == 403) {
      return _err(AiErrorKind.forbidden, 'This key is not allowed to do that.$suffix', status: status);
    }
    if (status == 404) {
      return _err(AiErrorKind.notFound, 'The server answered but did not recognise that address or model.$suffix', status: status);
    }
    if (status == 402) {
      return _err(AiErrorKind.forbidden, 'The provider says the account has no credit left.$suffix', status: status);
    }
    if (status == 429) {
      return _err(AiErrorKind.rateLimit, 'Too many requests, or no quota left. Wait a moment and retry.$suffix', status: status);
    }
    if (status >= 500) {
      return _err(AiErrorKind.server, 'The AI service had a problem (error $status). Try again shortly.$suffix', status: status);
    }
    return _err(AiErrorKind.badResponse, 'Unexpected answer from the AI service (error $status).$suffix', status: status);
  }

  AiException _netError(Object e) {
    if (e is AiException) return e;
    if (e is TimeoutException) {
      return _err(AiErrorKind.timeout, 'The server took too long to answer. If it is a local model, it may still be loading; try again.');
    }
    return _err(AiErrorKind.network, 'Could not reach the server. Check the address and your connection.');
  }

  Future<http.Response> _get(Uri uri, Map<String, String> headers) async {
    try {
      final r = await client.get(uri, headers: headers).timeout(timeouts.request);
      return r;
    } catch (e) {
      throw _netError(e);
    }
  }

  /// POST and stream the response lines. Non-200 answers become errors.
  Future<http.StreamedResponse> _post(Uri uri, Map<String, String> headers, Object body) async {
    final req = http.Request('POST', uri)
      ..headers.addAll(headers)
      ..body = jsonEncode(body);
    http.StreamedResponse resp;
    try {
      resp = await client.send(req).timeout(timeouts.firstByte);
    } catch (e) {
      throw _netError(e);
    }
    if (resp.statusCode != 200) {
      String b = '';
      try {
        b = await resp.stream.bytesToString().timeout(timeouts.request);
      } catch (_) {}
      if ((resp.statusCode == 400 || resp.statusCode == 404 || resp.statusCode == 422) && _saysNoVision(b)) {
        throw _err(AiErrorKind.noVision, _noVisionMessage, status: resp.statusCode);
      }
      throw _httpError(resp.statusCode, b);
    }
    return resp;
  }

  /// POST a JSON body and read the whole JSON answer.
  Future<Map<String, Object?>> _postJson(Uri uri, Map<String, String> headers, Object body) async {
    http.Response r;
    try {
      r = await client.post(uri, headers: headers, body: jsonEncode(body)).timeout(timeouts.firstByte);
    } catch (e) {
      throw _netError(e);
    }
    if (r.statusCode != 200) {
      if ((r.statusCode == 400 || r.statusCode == 404 || r.statusCode == 422) && _saysNoVision(r.body)) {
        throw _err(AiErrorKind.noVision, _noVisionMessage, status: r.statusCode);
      }
      if ((r.statusCode == 400 || r.statusCode == 404 || r.statusCode == 422) && _saysNoTools(r.body)) {
        throw _err(AiErrorKind.toolsUnsupported, 'This model cannot use the app\'s tools.', status: r.statusCode);
      }
      throw _httpError(r.statusCode, r.body);
    }
    try {
      final j = jsonDecode(utf8.decode(r.bodyBytes));
      if (j is Map<String, Object?>) {
        if (j['error'] != null) throw _httpError(500, r.body);
        return j;
      }
    } on AiException {
      rethrow;
    } catch (_) {}
    throw _err(AiErrorKind.badResponse, 'The answer was not in the expected format.');
  }

  static Map<String, Object?> _args(Object? raw) {
    if (raw is Map) return Map<String, Object?>.from(raw);
    if (raw is String && raw.trim().isNotEmpty) {
      try {
        final j = jsonDecode(raw);
        if (j is Map) return Map<String, Object?>.from(j);
      } catch (_) {}
    }
    return const {};
  }

  /// SSE `data:` payloads, or one whole JSON body when the server did not stream.
  Stream<String> _payloads(http.StreamedResponse resp) async* {
    final ct = (resp.headers['content-type'] ?? '').toLowerCase();
    final text = resp.stream.transform(utf8.decoder);
    if (!ct.contains('text/event-stream')) {
      final body = await text.join().timeout(timeouts.firstByte, onTimeout: () => throw _netError(TimeoutException('body')));
      yield body;
      return;
    }
    final lines = text.transform(const LineSplitter()).timeout(
      timeouts.idle,
      onTimeout: (sink) {
        sink.addError(_netError(TimeoutException('idle')));
        sink.close();
      },
    );
    await for (final line in lines) {
      if (line.startsWith('data:')) {
        final d = line.substring(5).trim();
        if (d.isNotEmpty) yield d;
      }
    }
  }

  @override
  Stream<String> chat({required String system, required List<ChatTurn> messages, int maxTokens = 1024}) async* {
    if (config.model.trim().isEmpty) {
      throw _err(AiErrorKind.noModel, 'Choose a model in AI assistant settings first.');
    }
    try {
      yield* doChat(system, messages, maxTokens);
    } catch (e) {
      if (e is AiException) rethrow;
      throw _netError(e);
    }
  }

  Stream<String> doChat(String system, List<ChatTurn> messages, int maxTokens);
}

/// Claude / Anthropic Messages API.
class AnthropicClient extends _BaseClient {
  AnthropicClient(super.config, super.client, super.timeouts);

  Map<String, String> get _headers => {
    'x-api-key': _key,
    'anthropic-version': '2023-06-01',
    'content-type': 'application/json',
  };

  Uri _u(String path, [Map<String, String>? q]) {
    final base = Uri.parse(config.baseUrl);
    return base.replace(path: path, queryParameters: q);
  }

  @override
  Future<List<AiModelInfo>> listModels() async {
    final out = <AiModelInfo>[];
    String? after;
    for (var page = 0; page < 5; page++) {
      final r = await _get(_u('/v1/models', {'limit': '100', 'after_id': ?after}), _headers);
      if (r.statusCode != 200) throw _httpError(r.statusCode, r.body);
      try {
        final j = jsonDecode(r.body) as Map<String, Object?>;
        for (final m in (j['data'] as List? ?? const [])) {
          if (m is Map && m['id'] is String) {
            out.add(AiModelInfo(m['id'] as String, name: m['display_name'] as String?));
          }
        }
        if (j['has_more'] == true && j['last_id'] is String) {
          after = j['last_id'] as String;
        } else {
          break;
        }
      } catch (_) {
        throw _err(AiErrorKind.badResponse, 'The model list was not in the expected format.');
      }
    }
    return out;
  }

  @override
  Future<void> verifyAccess() async {
    if (_key.isEmpty) throw _err(AiErrorKind.badKey, 'Paste your Claude API key first.');
    await listModels();
  }

  @override
  Stream<String> doChat(String system, List<ChatTurn> messages, int maxTokens) async* {
    if (_key.isEmpty) throw _err(AiErrorKind.badKey, 'Paste your Claude API key in AI assistant settings.');
    final resp = await _post(_u('/v1/messages'), _headers, {
      'model': config.model,
      'max_tokens': maxTokens,
      'stream': true,
      'system': system,
      'messages': [
        for (final m in messages) {'role': m.role, 'content': _anthropicContent(m.content, m.images)},
      ],
    });
    final streamed = (resp.headers['content-type'] ?? '').toLowerCase().contains('text/event-stream');
    var got = false;
    await for (final d in _payloads(resp)) {
      Object? j;
      try {
        j = jsonDecode(d);
      } catch (_) {
        if (streamed) continue;
        throw _err(AiErrorKind.badResponse, 'The answer was not in the expected format.');
      }
      if (j is! Map) continue;
      if (!streamed) {
        final parts = j['content'];
        if (parts is List) {
          final t = parts.whereType<Map>().map((p) => p['text']).whereType<String>().join();
          if (t.isNotEmpty) {
            got = true;
            yield t;
          }
        } else if (j['type'] == 'error' || j['error'] != null) {
          throw _httpError(500, d);
        }
        continue;
      }
      switch (j['type']) {
        case 'content_block_delta':
          final delta = j['delta'];
          if (delta is Map && delta['type'] == 'text_delta' && delta['text'] is String) {
            got = true;
            yield delta['text'] as String;
          }
        case 'error':
          final e = j['error'];
          final msg = e is Map ? '${e['message'] ?? ''}' : '';
          final type = e is Map ? '${e['type'] ?? ''}' : '';
          throw _err(
            type == 'rate_limit_error' ? AiErrorKind.rateLimit : AiErrorKind.server,
            'The AI service stopped the answer${msg.isEmpty ? '' : ': $msg'}',
          );
      }
    }
    if (!got) throw _err(AiErrorKind.badResponse, 'The AI service sent an empty answer.');
  }

  @override
  Future<AiStep> step({
    required String system,
    required List<AiMessage> messages,
    required List<AiTool> tools,
    int maxTokens = 1200,
  }) async {
    if (_key.isEmpty) throw _err(AiErrorKind.badKey, 'Paste your Claude API key in AI assistant settings.');
    if (config.model.trim().isEmpty) throw _err(AiErrorKind.noModel, 'Choose a model in AI assistant settings first.');
    final j = await _postJson(_u('/v1/messages'), _headers, {
      'model': config.model,
      'max_tokens': maxTokens,
      'system': system,
      'tools': [
        for (final t in tools) {'name': t.name, 'description': t.description, 'input_schema': t.parameters},
      ],
      'messages': [
        for (final m in messages) {'role': m.role == 'tool' ? 'user' : m.role, 'content': AnthropicClientTools._content(m)},
      ],
    });
    final text = StringBuffer();
    final calls = <AiToolCall>[];
    for (final b in (j['content'] as List? ?? const [])) {
      if (b is! Map) continue;
      if (b['type'] == 'text' && b['text'] is String) text.write(b['text']);
      if (b['type'] == 'tool_use' && b['name'] is String) {
        calls.add(AiToolCall(id: '${b['id']}', name: b['name'] as String, args: _BaseClient._args(b['input'])));
      }
    }
    if (text.isEmpty && calls.isEmpty) throw _err(AiErrorKind.badResponse, 'The AI service sent an empty answer.');
    return AiStep(text: text.toString(), toolCalls: calls);
  }
}

extension AnthropicClientTools on AnthropicClient {
  static Object _content(AiMessage m) {
    if (m.role == 'tool') {
      return [
        for (final r in m.toolResults) {'type': 'tool_result', 'tool_use_id': r.callId, 'content': r.content},
      ];
    }
    if (m.role == 'assistant' && m.toolCalls.isNotEmpty) {
      return [
        if (m.text.isNotEmpty) {'type': 'text', 'text': m.text},
        for (final c in m.toolCalls) {'type': 'tool_use', 'id': c.id, 'name': c.name, 'input': c.args},
      ];
    }
    return _anthropicContent(m.text, m.images);
  }
}

/// OpenRouter and any OpenAI-compatible server (Ollama, LM Studio, vLLM, ...).
class OpenAiCompatClient extends _BaseClient {
  OpenAiCompatClient(super.config, super.client, super.timeouts);

  bool get _isOpenRouter => config.provider == AiProvider.openRouter;

  Uri get _base => _isOpenRouter ? Uri.parse(openRouterBaseUrl) : normaliseCustomBaseUrl(config.baseUrl);

  Uri _u(String tail) => _base.replace(path: '${_base.path}$tail');

  Map<String, String> get _headers => {
    if (_key.isNotEmpty) 'Authorization': 'Bearer $_key',
    'content-type': 'application/json',
    if (_isOpenRouter) 'X-Title': 'SG Oracle Fate',
  };

  @override
  Future<List<AiModelInfo>> listModels() async {
    final r = await _get(_u('/models'), _headers);
    if (r.statusCode == 200) {
      final list = _parseModels(r.body);
      if (list != null) return list;
      if (_isOpenRouter) throw _err(AiErrorKind.badResponse, 'The model list was not in the expected format.');
    } else if (_isOpenRouter || r.statusCode == 401 || r.statusCode == 403) {
      throw _httpError(r.statusCode, r.body);
    }
    // Ollama native list, one level above /v1.
    final root = _base.replace(path: '/api/tags');
    final t = await _get(root, _headers);
    if (t.statusCode != 200) throw _httpError(r.statusCode == 200 ? t.statusCode : r.statusCode, r.statusCode == 200 ? t.body : r.body);
    try {
      final j = jsonDecode(t.body) as Map<String, Object?>;
      return [
        for (final m in (j['models'] as List? ?? const []))
          if (m is Map && (m['name'] ?? m['model']) is String) AiModelInfo((m['name'] ?? m['model']) as String),
      ];
    } catch (_) {
      throw _err(AiErrorKind.badResponse, 'The server did not return a model list.');
    }
  }

  List<AiModelInfo>? _parseModels(String body) {
    try {
      final j = jsonDecode(body);
      final data = j is Map ? j['data'] : j;
      if (data is! List) return null;
      final out = [
        for (final m in data)
          if (m is Map && m['id'] is String) AiModelInfo(m['id'] as String, name: m['name'] as String?),
      ];
      out.sort((a, b) => a.id.toLowerCase().compareTo(b.id.toLowerCase()));
      return out;
    } catch (_) {
      return null;
    }
  }

  @override
  Future<void> verifyAccess() async {
    if (_isOpenRouter) {
      if (_key.isEmpty) throw _err(AiErrorKind.badKey, 'Paste your OpenRouter API key first.');
      // /models is public, so check the key itself.
      final r = await _get(_u('/key'), _headers);
      if (r.statusCode != 200) throw _httpError(r.statusCode, r.body);
      return;
    }
    await listModels();
  }

  @override
  Stream<String> doChat(String system, List<ChatTurn> messages, int maxTokens) async* {
    if (_isOpenRouter && _key.isEmpty) {
      throw _err(AiErrorKind.badKey, 'Paste your OpenRouter API key in AI assistant settings.');
    }
    final resp = await _post(_u('/chat/completions'), _headers, {
      'model': config.model,
      'stream': true,
      'max_tokens': maxTokens,
      'messages': [
        {'role': 'system', 'content': system},
        for (final m in messages) {'role': m.role, 'content': _openAiContent(m.content, m.images)},
      ],
    });
    final streamed = (resp.headers['content-type'] ?? '').toLowerCase().contains('text/event-stream');
    var got = false;
    await for (final d in _payloads(resp)) {
      if (d == '[DONE]') break;
      Object? j;
      try {
        j = jsonDecode(d);
      } catch (_) {
        if (streamed) continue;
        throw _err(AiErrorKind.badResponse, 'The answer was not in the expected format.');
      }
      if (j is! Map) continue;
      if (j['error'] != null) {
        final e = j['error'];
        final msg = e is Map ? '${e['message'] ?? ''}' : '$e';
        final code = e is Map ? e['code'] : null;
        if (code == 401) throw _err(AiErrorKind.badKey, 'The key was not accepted. Check it and try again.');
        throw _err(code == 429 ? AiErrorKind.rateLimit : AiErrorKind.server, 'The AI service returned an error${msg.isEmpty ? '' : ': $msg'}');
      }
      final choices = j['choices'];
      if (choices is! List || choices.isEmpty || choices.first is! Map) continue;
      final c = choices.first as Map;
      final piece = streamed ? (c['delta'] is Map ? (c['delta'] as Map)['content'] : null) : (c['message'] is Map ? (c['message'] as Map)['content'] : null);
      if (piece is String && piece.isNotEmpty) {
        got = true;
        yield piece;
      }
    }
    if (!got) throw _err(AiErrorKind.badResponse, 'The AI service sent an empty answer. Is the model name right?');
  }

  @override
  Future<AiStep> step({
    required String system,
    required List<AiMessage> messages,
    required List<AiTool> tools,
    int maxTokens = 1200,
  }) async {
    if (_isOpenRouter && _key.isEmpty) {
      throw _err(AiErrorKind.badKey, 'Paste your OpenRouter API key in AI assistant settings.');
    }
    if (config.model.trim().isEmpty) throw _err(AiErrorKind.noModel, 'Choose a model in AI assistant settings first.');
    final j = await _postJson(_u('/chat/completions'), _headers, {
      'model': config.model,
      'max_tokens': maxTokens,
      'stream': false,
      'tools': [
        for (final t in tools)
          {
            'type': 'function',
            'function': {'name': t.name, 'description': t.description, 'parameters': t.parameters},
          },
      ],
      'messages': [
        {'role': 'system', 'content': system},
        for (final m in messages)
          if (m.role == 'tool')
            for (final r in m.toolResults) {'role': 'tool', 'tool_call_id': r.callId, 'content': r.content}
          else if (m.role == 'assistant' && m.toolCalls.isNotEmpty)
            {
              'role': 'assistant',
              'content': m.text.isEmpty ? null : m.text,
              'tool_calls': [
                for (final c in m.toolCalls)
                  {
                    'id': c.id,
                    'type': 'function',
                    'function': {'name': c.name, 'arguments': jsonEncode(c.args)},
                  },
              ],
            }
          else
            {'role': m.role, 'content': _openAiContent(m.text, m.images)},
      ],
    });
    final choices = j['choices'];
    if (choices is! List || choices.isEmpty || choices.first is! Map) {
      throw _err(AiErrorKind.badResponse, 'The AI service sent an empty answer. Is the model name right?');
    }
    final msg = (choices.first as Map)['message'];
    if (msg is! Map) throw _err(AiErrorKind.badResponse, 'The AI service sent an empty answer.');
    final calls = <AiToolCall>[];
    var n = 0;
    for (final c in (msg['tool_calls'] as List? ?? const [])) {
      if (c is! Map) continue;
      final f = c['function'];
      if (f is! Map || f['name'] is! String) continue;
      calls.add(AiToolCall(id: '${c['id'] ?? 'call_${n++}'}', name: f['name'] as String, args: _BaseClient._args(f['arguments'])));
    }
    final text = msg['content'] is String ? msg['content'] as String : '';
    if (text.isEmpty && calls.isEmpty) throw _err(AiErrorKind.badResponse, 'The AI service sent an empty answer.');
    return AiStep(text: text, toolCalls: calls);
  }
}
