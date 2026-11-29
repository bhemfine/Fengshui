import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:inkstone/ai/ai_client.dart';
import 'package:inkstone/ai/ai_settings.dart';

import 'helpers/ai_fakes.dart';

AiConfig _claude({String key = 'sk-ant-secret-key-123456', String model = 'claude-test'}) =>
    AiConfig(provider: AiProvider.claude, baseUrl: claudeBaseUrl, model: model, apiKey: key);
AiConfig _or({String key = 'sk-or-secret-key-123456'}) =>
    AiConfig(provider: AiProvider.openRouter, baseUrl: openRouterBaseUrl, model: 'anthropic/claude-test', apiKey: key);
AiConfig _local({String url = 'http://100.100.198.25:11434/v1', String? key}) =>
    AiConfig(provider: AiProvider.custom, baseUrl: url, model: 'llama3.1:8b', apiKey: key);

Future<String> _collect(AiClient c, {String system = 's', String q = 'hi'}) async =>
    (await c.chat(system: system, messages: [ChatTurn('user', q)]).toList()).join();

String _sseClaude(List<String> texts) =>
    [
      'event: message_start\ndata: {"type":"message_start"}\n\n',
      for (final t in texts)
        'event: content_block_delta\ndata: ${jsonEncode({'type': 'content_block_delta', 'index': 0, 'delta': {'type': 'text_delta', 'text': t}})}\n\n',
      'event: message_stop\ndata: {"type":"message_stop"}\n\n',
    ].join();

String _sseOpenAi(List<String> texts, {bool done = true}) =>
    [
      for (final t in texts) 'data: ${jsonEncode({'choices': [{'delta': {'content': t}}]})}\n\n',
      if (done) 'data: [DONE]\n\n',
    ].join();

void main() {
  group('addresses', () {
    test('private and tailscale hosts are recognised', () {
      for (final h in ['100.100.198.25', '100.64.0.1', '100.127.255.1', '192.168.1.5', '10.0.0.2', '172.16.0.1', '172.31.9.9', '127.0.0.1', 'localhost', 'mypc', 'box.local', 'pc.tailnet-1234.ts.net', '169.254.1.1', '::1', 'fd12::1']) {
        expect(isPrivateHost(h), isTrue, reason: h);
      }
      for (final h in ['8.8.8.8', '100.128.0.1', '100.63.0.1', '172.32.0.1', '172.15.0.1', '11.0.0.1', 'example.com', 'api.openai.com', '300.1.1.1']) {
        expect(isPrivateHost(h), isFalse, reason: h);
      }
    });

    test('custom urls are cleaned up', () {
      expect(normaliseCustomBaseUrl('http://100.100.198.25:11434/v1').toString(), 'http://100.100.198.25:11434/v1');
      expect(normaliseCustomBaseUrl('http://100.100.198.25:11434').toString(), 'http://100.100.198.25:11434/v1');
      expect(normaliseCustomBaseUrl('192.168.1.20:1234/v1/').toString(), 'http://192.168.1.20:1234/v1');
      expect(normaliseCustomBaseUrl('http://pc:11434/v1/chat/completions').toString(), 'http://pc:11434/v1');
      expect(normaliseCustomBaseUrl('https://api.groq.com/openai/v1').toString(), 'https://api.groq.com/openai/v1');
      expect(normaliseCustomBaseUrl('api.example.com/v1').toString(), 'https://api.example.com/v1');
    });

    test('plain http to the public internet is refused', () {
      expect(
        () => normaliseCustomBaseUrl('http://example.com/v1'),
        throwsA(isA<AiException>().having((e) => e.kind, 'kind', AiErrorKind.insecureUrl)),
      );
      expect(() => normaliseCustomBaseUrl(''), throwsA(isA<AiException>()));
      expect(() => normaliseCustomBaseUrl('ftp://192.168.1.1'), throwsA(isA<AiException>()));
    });

    test('isCleartext flags http addresses for the warning', () {
      expect(isCleartext('http://100.100.198.25:11434/v1'), isTrue);
      expect(isCleartext('192.168.1.2:11434'), isTrue);
      expect(isCleartext('https://x.example.com/v1'), isFalse);
      expect(isCleartext(''), isFalse);
    });

    test('redactSecrets hides keys', () {
      expect(redactSecrets('bad key sk-abcdef123456 here'), isNot(contains('abcdef123456')));
      expect(redactSecrets('Authorization: Bearer abcdefgh12345678'), isNot(contains('abcdefgh12345678')));
      expect(redactSecrets('mine is hunter2hunter2', key: 'hunter2hunter2'), isNot(contains('hunter2')));
    });
  });

  group('Claude (Anthropic)', () {
    test('lists models with the right headers and follows pages', () async {
      final fake = FakeHttp((r) async {
        if (r.url.queryParameters['after_id'] == null) {
          return jsonResp({
            'data': [
              {'id': 'claude-a', 'display_name': 'Claude A'},
            ],
            'has_more': true,
            'last_id': 'claude-a',
          });
        }
        return jsonResp({
          'data': [
            {'id': 'claude-b', 'display_name': 'Claude B'},
          ],
          'has_more': false,
        });
      });
      final models = await createAiClient(_claude(), httpClient: fake).listModels();
      expect(models.map((m) => m.id), ['claude-a', 'claude-b']);
      expect(models.first.label, contains('Claude A'));
      final r = fake.requests.first;
      expect(r.url.host, 'api.anthropic.com');
      expect(r.url.path, '/v1/models');
      expect(r.headers['x-api-key'], 'sk-ant-secret-key-123456');
      expect(r.headers['anthropic-version'], '2023-06-01');
    });

    test('streams a chat answer and sends system and messages', () async {
      final fake = FakeHttp((r) async => sseResp([_sseClaude(['Hel', 'lo ', 'there'])]));
      final out = await _collect(createAiClient(_claude(), httpClient: fake), system: 'be kind');
      expect(out, 'Hello there');
      final body = jsonDecode(fake.requests.single.body) as Map;
      expect(fake.requests.single.url.path, '/v1/messages');
      expect(body['model'], 'claude-test');
      expect(body['system'], 'be kind');
      expect(body['stream'], true);
      expect((body['messages'] as List).single, {'role': 'user', 'content': 'hi'});
    });

    test('handles SSE split across chunks', () async {
      final whole = _sseClaude(['Split ', 'answer']);
      final mid = whole.length ~/ 2;
      final fake = FakeHttp((r) async => sseResp([whole.substring(0, mid), whole.substring(mid)]));
      expect(await _collect(createAiClient(_claude(), httpClient: fake)), 'Split answer');
    });

    test('non-streaming JSON answer still works', () async {
      final fake = FakeHttp((r) async => jsonResp({
        'content': [
          {'type': 'text', 'text': 'Plain answer'},
        ],
      }));
      expect(await _collect(createAiClient(_claude(), httpClient: fake)), 'Plain answer');
    });

    test('bad key becomes a friendly error that never contains the key', () async {
      const key = 'sk-ant-secret-key-123456';
      final fake = FakeHttp((r) async => jsonResp({
        'type': 'error',
        'error': {'type': 'authentication_error', 'message': 'invalid x-api-key $key'},
      }, status: 401));
      final c = createAiClient(_claude(), httpClient: fake);
      for (final op in [() => c.verifyAccess(), () => c.listModels(), () => _collect(c)]) {
        try {
          await op();
          fail('should throw');
        } on AiException catch (e) {
          expect(e.kind, AiErrorKind.badKey);
          expect(e.status, 401);
          expect(e.message, isNot(contains(key)));
          expect(e.toString(), isNot(contains('secret-key')));
        }
      }
    });

    test('verifyAccess without a key explains what to do', () async {
      final c = createAiClient(_claude(key: ''), httpClient: FakeHttp((r) async => jsonResp({})));
      expect(() => c.verifyAccess(), throwsA(isA<AiException>().having((e) => e.kind, 'kind', AiErrorKind.badKey)));
    });

    test('rate limit and server errors are mapped', () async {
      for (final (status, kind) in [(429, AiErrorKind.rateLimit), (500, AiErrorKind.server), (529, AiErrorKind.server), (404, AiErrorKind.notFound), (403, AiErrorKind.forbidden)]) {
        final c = createAiClient(_claude(), httpClient: FakeHttp((r) async => jsonResp({'error': {'message': 'x'}}, status: status)));
        await expectLater(_collect(c), throwsA(isA<AiException>().having((e) => e.kind, 'kind $status', kind)));
      }
    });

    test('an error event in the middle of a stream is raised', () async {
      final fake = FakeHttp((r) async => sseResp([
        _sseClaude(['partial ']).split('event: message_stop').first,
        'event: error\ndata: {"type":"error","error":{"type":"overloaded_error","message":"Overloaded"}}\n\n',
      ]));
      final c = createAiClient(_claude(), httpClient: fake);
      final got = <String>[];
      await expectLater(
        () async {
          await for (final p in c.chat(system: 's', messages: const [ChatTurn('user', 'q')])) {
            got.add(p);
          }
        }(),
        throwsA(isA<AiException>().having((e) => e.message, 'msg', contains('Overloaded'))),
      );
      expect(got.join(), 'partial ');
    });

    test('empty answer is an error', () async {
      final fake = FakeHttp((r) async => sseResp([_sseClaude([])]));
      await expectLater(_collect(createAiClient(_claude(), httpClient: fake)), throwsA(isA<AiException>().having((e) => e.kind, 'kind', AiErrorKind.badResponse)));
    });

    test('no model chosen is reported before any request', () async {
      final fake = FakeHttp((r) async => jsonResp({}));
      final c = createAiClient(_claude(model: ''), httpClient: fake);
      await expectLater(_collect(c), throwsA(isA<AiException>().having((e) => e.kind, 'kind', AiErrorKind.noModel)));
      expect(fake.requests, isEmpty);
    });

    test('network failure and timeout are separate friendly errors', () async {
      final down = createAiClient(_claude(), httpClient: FakeHttp((r) async => throw const SocketException('nope')));
      await expectLater(down.listModels(), throwsA(isA<AiException>().having((e) => e.kind, 'kind', AiErrorKind.network)));
      final slow = createAiClient(
        _claude(),
        httpClient: FakeHttp((r) => Completer<http.StreamedResponse>().future),
        timeouts: const AiTimeouts(request: Duration(milliseconds: 30), firstByte: Duration(milliseconds: 30), idle: Duration(milliseconds: 30)),
      );
      await expectLater(slow.listModels(), throwsA(isA<AiException>().having((e) => e.kind, 'kind', AiErrorKind.timeout)));
      await expectLater(_collect(slow), throwsA(isA<AiException>().having((e) => e.kind, 'kind', AiErrorKind.timeout)));
    });

    test('a stream that goes quiet times out', () async {
      final ctrl = StreamController<List<int>>();
      ctrl.add(utf8.encode(_sseClaude(['one ']).split('event: message_stop').first));
      final fake = FakeHttp((r) async => http.StreamedResponse(ctrl.stream, 200, headers: {'content-type': 'text/event-stream'}));
      final c = createAiClient(
        _claude(),
        httpClient: fake,
        timeouts: const AiTimeouts(request: Duration(seconds: 1), firstByte: Duration(seconds: 1), idle: Duration(milliseconds: 50)),
      );
      await expectLater(_collect(c), throwsA(isA<AiException>().having((e) => e.kind, 'kind', AiErrorKind.timeout)));
      await ctrl.close();
    });
  });

  group('OpenRouter', () {
    test('lists models sorted, no model name lost', () async {
      final fake = FakeHttp((r) async => jsonResp({
        'data': [
          {'id': 'z/model', 'name': 'Z Model'},
          {'id': 'a/model', 'name': 'A Model'},
        ],
      }));
      final models = await createAiClient(_or(), httpClient: fake).listModels();
      expect(models.map((m) => m.id), ['a/model', 'z/model']);
      expect(fake.requests.single.url.toString(), 'https://openrouter.ai/api/v1/models');
      expect(fake.requests.single.headers['Authorization'], 'Bearer sk-or-secret-key-123456');
    });

    test('verifyAccess checks the key (models list is public)', () async {
      final ok = FakeHttp((r) async => jsonResp({'data': {'label': 'k'}}));
      await createAiClient(_or(), httpClient: ok).verifyAccess();
      expect(ok.requests.single.url.path, '/api/v1/key');
      final bad = FakeHttp((r) async => jsonResp({'error': {'message': 'No auth credentials found', 'code': 401}}, status: 401));
      await expectLater(
        createAiClient(_or(), httpClient: bad).verifyAccess(),
        throwsA(isA<AiException>().having((e) => e.kind, 'kind', AiErrorKind.badKey)),
      );
      await expectLater(
        createAiClient(_or(key: ''), httpClient: ok).verifyAccess(),
        throwsA(isA<AiException>().having((e) => e.kind, 'kind', AiErrorKind.badKey)),
      );
    });

    test('streams chat, ignoring keep-alive comments, stopping at [DONE]', () async {
      final fake = FakeHttp((r) async => sseResp([
        ': OPENROUTER PROCESSING\n\n',
        _sseOpenAi(['Good ', 'morning']),
        'data: {"choices":[{"delta":{"content":"ignored after done"}}]}\n\n',
      ]));
      final out = await _collect(createAiClient(_or(), httpClient: fake), system: 'sys', q: 'hello');
      expect(out, 'Good morning');
      final r = fake.requests.single;
      expect(r.url.toString(), 'https://openrouter.ai/api/v1/chat/completions');
      final body = jsonDecode(r.body) as Map;
      expect(body['model'], 'anthropic/claude-test');
      expect((body['messages'] as List).first, {'role': 'system', 'content': 'sys'});
      expect((body['messages'] as List).last, {'role': 'user', 'content': 'hello'});
    });

    test('mid-stream error object is raised; 401 is a bad key; 402 says credit', () async {
      final mid = FakeHttp((r) async => sseResp([
        'data: {"choices":[{"delta":{"content":"a"}}]}\n\n',
        'data: {"error":{"code":429,"message":"slow down"}}\n\n',
      ]));
      await expectLater(_collect(createAiClient(_or(), httpClient: mid)), throwsA(isA<AiException>().having((e) => e.kind, 'kind', AiErrorKind.rateLimit)));
      final bad = FakeHttp((r) async => jsonResp({'error': {'message': 'Invalid key sk-or-secret-key-123456'}}, status: 401));
      try {
        await _collect(createAiClient(_or(), httpClient: bad));
        fail('throws');
      } on AiException catch (e) {
        expect(e.kind, AiErrorKind.badKey);
        expect(e.message, isNot(contains('secret-key')));
      }
      final credit = FakeHttp((r) async => jsonResp({'error': {'message': 'Insufficient credits'}}, status: 402));
      await expectLater(_collect(createAiClient(_or(), httpClient: credit)), throwsA(isA<AiException>().having((e) => e.message, 'm', contains('credit'))));
    });

    test('timeout while waiting for the first byte', () async {
      final c = createAiClient(
        _or(),
        httpClient: FakeHttp((r) => Completer<http.StreamedResponse>().future),
        timeouts: const AiTimeouts(request: Duration(milliseconds: 20), firstByte: Duration(milliseconds: 20)),
      );
      await expectLater(_collect(c), throwsA(isA<AiException>().having((e) => e.kind, 'kind', AiErrorKind.timeout)));
    });
  });

  group('Local / custom (Ollama, LM Studio)', () {
    test('lists models from /v1/models and sends no auth header without a key', () async {
      final fake = FakeHttp((r) async => jsonResp({
        'object': 'list',
        'data': [
          {'id': 'qwen3:8b'},
          {'id': 'llama3.1:8b'},
        ],
      }));
      final models = await createAiClient(_local(), httpClient: fake).listModels();
      expect(models.map((m) => m.id), ['llama3.1:8b', 'qwen3:8b']);
      expect(fake.requests.single.url.toString(), 'http://100.100.198.25:11434/v1/models');
      expect(fake.requests.single.headers.containsKey('Authorization'), isFalse);
    });

    test('falls back to Ollama /api/tags when /v1/models is not there', () async {
      final fake = FakeHttp((r) async {
        if (r.url.path == '/v1/models') return jsonResp('not found', status: 404);
        if (r.url.path == '/api/tags') {
          return jsonResp({
            'models': [
              {'name': 'gemma3:4b'},
              {'name': 'mistral:7b'},
            ],
          });
        }
        return jsonResp({}, status: 500);
      });
      final models = await createAiClient(_local(), httpClient: fake).listModels();
      expect(models.map((m) => m.id), ['gemma3:4b', 'mistral:7b']);
      expect(fake.requests.map((r) => r.url.path), ['/v1/models', '/api/tags']);
    });

    test('works with a base url typed without /v1', () async {
      final fake = FakeHttp((r) async => jsonResp({'data': [{'id': 'm'}]}));
      await createAiClient(_local(url: 'http://192.168.1.9:11434'), httpClient: fake).listModels();
      expect(fake.requests.single.url.toString(), 'http://192.168.1.9:11434/v1/models');
    });

    test('streams an Ollama chat answer', () async {
      final fake = FakeHttp((r) async => sseResp([_sseOpenAi(['It ', 'works'])]));
      expect(await _collect(createAiClient(_local(), httpClient: fake)), 'It works');
      final r = fake.requests.single;
      expect(r.url.toString(), 'http://100.100.198.25:11434/v1/chat/completions');
      expect((jsonDecode(r.body) as Map)['model'], 'llama3.1:8b');
    });

    test('server that ignores streaming still answers', () async {
      final fake = FakeHttp((r) async => jsonResp({'choices': [{'message': {'role': 'assistant', 'content': 'Whole answer'}}]}));
      expect(await _collect(createAiClient(_local(), httpClient: fake)), 'Whole answer');
    });

    test('a key is sent when given (LM Studio / hosted OpenAI-compatible)', () async {
      final fake = FakeHttp((r) async => jsonResp({'data': []}));
      await createAiClient(_local(key: 'lm-key-12345678'), httpClient: fake).listModels();
      expect(fake.requests.single.headers['Authorization'], 'Bearer lm-key-12345678');
    });

    test('unreachable server, unknown model and bad key are friendly', () async {
      final down = createAiClient(_local(), httpClient: FakeHttp((r) async => throw http.ClientException('refused')));
      await expectLater(down.listModels(), throwsA(isA<AiException>().having((e) => e.kind, 'kind', AiErrorKind.network)));
      final nomodel = FakeHttp((r) async => jsonResp({'error': {'message': "model 'x' not found"}}, status: 404));
      await expectLater(_collect(createAiClient(_local(), httpClient: nomodel)), throwsA(isA<AiException>().having((e) => e.kind, 'kind', AiErrorKind.notFound)));
      final bad = FakeHttp((r) async => jsonResp({'error': {'message': 'Incorrect API key provided: sk-abcdef123456'}}, status: 401));
      try {
        await createAiClient(_local(), httpClient: bad).listModels();
        fail('throws');
      } on AiException catch (e) {
        expect(e.kind, AiErrorKind.badKey);
        expect(e.message, isNot(contains('abcdef123456')));
      }
    });

    test('public http address is refused before any request', () async {
      final fake = FakeHttp((r) async => jsonResp({}));
      final c = createAiClient(_local(url: 'http://example.com/v1'), httpClient: fake);
      await expectLater(c.listModels(), throwsA(isA<AiException>().having((e) => e.kind, 'kind', AiErrorKind.insecureUrl)));
      expect(fake.requests, isEmpty);
    });

    test('model that never answers times out (still loading)', () async {
      final c = createAiClient(
        _local(),
        httpClient: FakeHttp((r) => Completer<http.StreamedResponse>().future),
        timeouts: const AiTimeouts(request: Duration(milliseconds: 20), firstByte: Duration(milliseconds: 20)),
      );
      await expectLater(_collect(c), throwsA(isA<AiException>().having((e) => e.message, 'm', contains('loading'))));
    });
  });
}
