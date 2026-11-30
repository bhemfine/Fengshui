import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:inkstone/ai/ai_client.dart';
import 'package:inkstone/ai/ai_settings.dart';
import 'package:inkstone/ai/assistant_engine.dart';
import 'package:inkstone/ai/assistant_tools.dart';
import 'package:inkstone/data/current_home.dart';
import 'package:inkstone/data/household.dart';

import 'helpers/ai_fakes.dart';

final _png = Uint8List.fromList([137, 80, 78, 71, 1, 2, 3, 4]);

void main() {
  test('Claude: the photo goes as a base64 image block before the text', () async {
    late Map<String, Object?> sent;
    final mock = MockClient((req) async {
      sent = jsonDecode(req.body) as Map<String, Object?>;
      return http.Response(jsonEncode({'content': [{'type': 'text', 'text': 'A bright room.'}]}), 200, headers: {'content-type': 'application/json'});
    });
    final c = createAiClient(const AiConfig(provider: AiProvider.claude, baseUrl: claudeBaseUrl, model: 'm', apiKey: 'sk-ant-test-123456'), httpClient: mock);
    await c.step(system: 's', tools: assistantTools, messages: [AiMessage.user('What do you see?', images: [AiImage(_png, mime: 'image/png')])]);
    final content = ((sent['messages'] as List).single as Map)['content'] as List;
    expect((content.first as Map)['type'], 'image');
    expect(((content.first as Map)['source'] as Map)['data'], base64Encode(_png));
    expect(((content.first as Map)['source'] as Map)['media_type'], 'image/png');
    expect((content.last as Map)['text'], 'What do you see?');
  });

  test('OpenAI-compatible: the photo goes as a data URL; plain chat too', () async {
    final bodies = <Map<String, Object?>>[];
    final mock = MockClient((req) async {
      bodies.add(jsonDecode(req.body) as Map<String, Object?>);
      return http.Response('data: ${jsonEncode({'choices': [{'delta': {'content': 'ok'}}]})}\n\ndata: [DONE]\n\n', 200, headers: {'content-type': 'text/event-stream'});
    });
    final c = createAiClient(const AiConfig(provider: AiProvider.openRouter, baseUrl: openRouterBaseUrl, model: 'x/y', apiKey: 'sk-or-test-123456'), httpClient: mock);
    await c.chat(system: 's', messages: [ChatTurn('user', 'Is my desk well placed?', images: [AiImage(_png)])]).toList();
    final content = ((bodies.single['messages'] as List).last as Map)['content'] as List;
    expect((content.first as Map)['text'], 'Is my desk well placed?');
    expect(((content.last as Map)['image_url'] as Map)['url'], startsWith('data:image/jpeg;base64,'));
  });

  test('a model that cannot see pictures gives a clear message', () async {
    final mock = MockClient((req) async => http.Response('{"error":{"message":"model llama3 does not support image input"}}', 400));
    final c = createAiClient(const AiConfig(provider: AiProvider.custom, baseUrl: 'http://192.168.1.5:11434/v1', model: 'llama3'), httpClient: mock);
    await expectLater(
      c.chat(system: 's', messages: [ChatTurn('user', 'hi', images: [AiImage(_png)])]).toList(),
      throwsA(isA<AiException>().having((e) => e.kind, 'kind', AiErrorKind.noVision).having((e) => e.message, 'message', contains('cannot read pictures'))),
    );
  });

  test('the session sends the photo once and stores only a note that it was sent', () async {
    final store = FakeAssistantStore();
    final client = FakeAiClient()
      ..steps.addAll([const AiStep(text: 'I see a bed under a window.'), const AiStep(text: 'Sure.')]);
    final session = AssistantSession(
      store: store,
      client: client,
      inputs: () async => AssistantInputs(people: [defaultMainUser], home: exampleHome, records: const [], now: DateTime(2026, 12, 1)),
      toolsKey: 'photos:test',
    );
    final chat = await store.createChat();
    await session.send(chat, 'Is my bed placement ok?', images: [AiImage(_png)]);
    expect(client.stepMessages.first.last.images, hasLength(1));
    expect(store.msgs.first.body, 'Is my bed placement ok?\n[photo sent]');
    expect(store.msgs.first.body, isNot(contains(base64Encode(_png))));
    await session.send(chat, 'And the desk?');
    expect(client.stepMessages.last.expand((m) => m.images), isEmpty, reason: 'the old photo is not sent again');
  });
}
