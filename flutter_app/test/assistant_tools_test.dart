import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:inkstone/ai/ai_client.dart';
import 'package:inkstone/ai/ai_settings.dart';
import 'package:inkstone/ai/assistant_engine.dart';
import 'package:inkstone/ai/assistant_tools.dart';
import 'package:inkstone/data/bazi_reading.dart';
import 'package:inkstone/data/current_home.dart';
import 'package:inkstone/data/household.dart';
import 'package:inkstone/data/natal_data.dart';
import 'package:inkstone_engine/inkstone_engine.dart' show NatalTables;
import 'dart:typed_data';

import 'helpers/ai_fakes.dart';

AssistantInputs _inputs() => AssistantInputs(
  people: [defaultMainUser, defaultPartner],
  home: exampleHome,
  records: const [],
  now: DateTime(2026, 11, 30, 10),
  rng: Random(3),
  baziTexts: BaziTexts(jsonDecode(File('assets/content/bazi_readings.json').readAsStringSync()) as Map<String, Object?>),
  natal: NatalData(
    tables: NatalTables.parse(ByteData.sublistView(File('assets/natal/positions.bin').readAsBytesSync())),
    cities: const [],
    texts: jsonDecode(File('assets/content/natal_readings.json').readAsStringSync()) as Map<String, Object?>,
  ),
);

AiToolCall _call(String name, Map<String, Object?> args, [String id = 'c1']) => AiToolCall(id: id, name: name, args: args);

void main() {
  group('tools run the app\'s engines', () {
    test('good dates for the couple, with reasons', () {
      final run = ToolRun();
      final out = runAssistantTool(
        _call('find_good_dates', {'activity': 'moving_house', 'from': '2027-03-01', 'to': '2027-05-31', 'people': ['Boon Eng', 'Jiahui']}),
        _inputs(),
        run,
      );
      expect(out, startsWith('Best days for moving_house (Boon Eng, Jiahui)'));
      expect(out, contains('No clash with Boon Eng and Jiahui'));
      expect(run.sources, ['Good dates · moving house']);
    });

    test('almanac for several days; BaZi with the plain-English reading; a person not in the family', () {
      final run = ToolRun();
      final alm = runAssistantTool(_call('get_almanac', {'date': '2027-02-04', 'days': 3}), _inputs(), run);
      expect('Almanac for'.allMatches(alm).length, 3);
      final bazi = runAssistantTool(_call('get_bazi', {'person': 'Jiahui'}), _inputs(), run);
      expect(bazi, contains('BaZi for Jiahui'));
      expect(bazi, contains('Plain-English reading'));
      final nobody = runAssistantTool(_call('get_bazi', {'person': 'Mei Ling'}), _inputs(), run);
      expect(nobody, contains('No one called "Mei Ling"'));
      expect(runAssistantTool(_call('get_almanac', {'date': 'next friday'}), _inputs(), run), contains('YYYY-MM-DD'));
    });

    test('the natal chart says what is missing', () {
      final out = runAssistantTool(_call('get_natal_chart', {'person': 'Boon Eng'}), _inputs(), ToolRun());
      expect(out, contains('Sun in Cancer'));
      expect(out, contains('Birthplace not set'));
      expect(out, contains('no rising sign'));
    });

    test('any facing can be checked; the family is listed without birth dates', () {
      final run = ToolRun();
      final f = runAssistantTool(_call('check_home_facing', {'degrees': 220, 'completion_year': 2025}), _inputs(), run);
      expect(f, contains('Period 9'));
      expect(f, contains('Facing vs Kua'));
      final fam = runAssistantTool(_call('get_family', {}), _inputs(), run);
      expect(fam, contains('Boon Eng (the user'));
      expect(fam, isNot(contains('1990')));
    });

    test('changes are only proposed, never done', () {
      final run = ToolRun();
      final before = List.of(household.value);
      final out = runAssistantTool(
        _call('propose_add_family_member', {'name': 'Mei Ling', 'birth_date': '1962-03-09', 'gender': 'female', 'relation': 'parent'}),
        _inputs(),
        run,
      );
      expect(out, contains('nothing is saved until they do'));
      expect(run.actions.single.kind, 'add_family_member');
      expect(household.value, before);
      expect(runAssistantTool(_call('propose_daily_reminder', {'time': '25:00'}), _inputs(), run), contains('HH:MM'));
    });
  });

  group('the session loop', () {
    test('look up, then answer: results go back to the model, sources and actions come out', () async {
      final store = FakeAssistantStore();
      final client = FakeAiClient()
        ..steps.addAll([
          AiStep(toolCalls: [
            _call('find_good_dates', {'activity': 'wedding', 'from': '2027-01-01', 'to': '2027-06-30'}, 'a'),
            _call('propose_open_screen', {'screen': 'good_dates'}, 'b'),
          ]),
          const AiStep(text: 'Saturday 6 March looks best.'),
        ]);
      final session = AssistantSession(store: store, client: client, inputs: () async => _inputs(), toolsKey: 'test:tools');
      final chat = await store.createChat();
      final statuses = <String>[];
      final r = await session.send(chat, 'When should we get married next year?', onStatus: statuses.add);
      expect(r.text, 'Saturday 6 March looks best.');
      expect(r.usedTools, isTrue);
      expect(r.sources, contains('Good dates · wedding'));
      expect(r.actions.single.args['screen'], 'good_dates');
      expect(statuses.first, startsWith('Searched'));
      final second = client.stepMessages[1];
      expect(second.last.role, 'tool');
      expect(second.last.toolResults.first.content, startsWith('Best days for wedding'));
      expect(client.lastTools!.map((t) => t.name), contains('find_good_dates'));
      expect(client.lastStepSystem, contains('You have TOOLS'));
      expect(store.msgs.last.body, 'Saturday 6 March looks best.');
    });

    test('a model without tools falls back to plain chat, and is remembered', () async {
      final store = FakeAssistantStore();
      final client = FakeAiClient(pieces: ['Plain ', 'answer.']);
      final session = AssistantSession(store: store, client: client, inputs: () async => _inputs(), toolsKey: 'test:notools');
      final chat = await store.createChat();
      final r = await session.send(chat, 'Hello');
      expect(r.text, 'Plain answer.');
      expect(r.usedTools, isFalse);
      expect(AssistantSession.noTools, contains('test:notools'));
    });

    test('a model that keeps calling tools is made to answer', () async {
      final store = FakeAssistantStore();
      final client = FakeAiClient();
      for (var i = 0; i < AssistantSession.maxToolRounds; i++) {
        client.steps.add(AiStep(toolCalls: [_call('get_family', {}, 'x$i')]));
      }
      client.steps.add(const AiStep(text: 'Here is what I found.'));
      final session = AssistantSession(store: store, client: client, inputs: () async => _inputs(), toolsKey: 'test:loop');
      final r = await session.send(await store.createChat(), 'Tell me everything');
      expect(r.text, 'Here is what I found.');
      expect(client.stepMessages.last.last.text, contains('Answer now'));
    });
  });

  group('provider formats', () {
    test('Claude: tools and tool results in Anthropic format; tool_use comes back as calls', () async {
      late Map<String, Object?> sent;
      final mock = MockClient((req) async {
        sent = jsonDecode(req.body) as Map<String, Object?>;
        return http.Response(
          jsonEncode({
            'content': [
              {'type': 'text', 'text': 'Let me check.'},
              {'type': 'tool_use', 'id': 'toolu_1', 'name': 'get_almanac', 'input': {'date': '2027-02-04'}},
            ],
          }),
          200,
          headers: {'content-type': 'application/json'},
        );
      });
      final c = createAiClient(
        const AiConfig(provider: AiProvider.claude, baseUrl: claudeBaseUrl, model: 'claude-test', apiKey: 'sk-ant-test-123456'),
        httpClient: mock,
      );
      final step = await c.step(
        system: 's',
        tools: assistantTools,
        messages: [
          const AiMessage.user('hi'),
          AiMessage.assistant('', toolCalls: [_call('get_family', {}, 'toolu_0')]),
          const AiMessage.toolResults([AiToolResult(callId: 'toolu_0', name: 'get_family', content: 'Boon Eng')]),
        ],
      );
      expect(step.text, 'Let me check.');
      expect(step.toolCalls.single.name, 'get_almanac');
      expect(step.toolCalls.single.args['date'], '2027-02-04');
      expect((sent['tools'] as List).first, containsPair('input_schema', isA<Map>()));
      final msgs = sent['messages'] as List;
      expect(((msgs[1] as Map)['content'] as List).single, containsPair('type', 'tool_use'));
      expect((msgs[2] as Map)['role'], 'user');
      expect(((msgs[2] as Map)['content'] as List).single, containsPair('tool_use_id', 'toolu_0'));
    });

    test('OpenAI-compatible: function tools, tool_calls with JSON arguments, tool role results', () async {
      late Map<String, Object?> sent;
      final mock = MockClient((req) async {
        sent = jsonDecode(req.body) as Map<String, Object?>;
        return http.Response(
          jsonEncode({
            'choices': [
              {
                'message': {
                  'content': null,
                  'tool_calls': [
                    {'id': 'call_9', 'type': 'function', 'function': {'name': 'get_bazi', 'arguments': '{"person":"Jiahui"}'}},
                  ],
                },
              },
            ],
          }),
          200,
          headers: {'content-type': 'application/json'},
        );
      });
      final c = createAiClient(
        const AiConfig(provider: AiProvider.openRouter, baseUrl: openRouterBaseUrl, model: 'x/y', apiKey: 'sk-or-test-123456'),
        httpClient: mock,
      );
      final step = await c.step(
        system: 's',
        tools: assistantTools,
        messages: [
          const AiMessage.user('hi'),
          AiMessage.assistant('', toolCalls: [_call('get_family', {}, 'call_1')]),
          const AiMessage.toolResults([AiToolResult(callId: 'call_1', name: 'get_family', content: 'x')]),
        ],
      );
      expect(step.toolCalls.single.args['person'], 'Jiahui');
      expect(((sent['tools'] as List).first as Map)['type'], 'function');
      final msgs = sent['messages'] as List;
      expect((msgs[2] as Map)['tool_calls'], isA<List>());
      expect((msgs[3] as Map)['role'], 'tool');
      expect((msgs[3] as Map)['tool_call_id'], 'call_1');
    });

    test('a server that cannot do tools says so as toolsUnsupported', () async {
      final mock = MockClient((req) async => http.Response('{"error":{"message":"registry.ollama.ai/library/gemma:2b does not support tools"}}', 400));
      final c = createAiClient(
        const AiConfig(provider: AiProvider.custom, baseUrl: 'http://192.168.1.5:11434/v1', model: 'gemma:2b'),
        httpClient: mock,
      );
      await expectLater(
        c.step(system: 's', messages: const [AiMessage.user('hi')], tools: assistantTools),
        throwsA(isA<AiException>().having((e) => e.kind, 'kind', AiErrorKind.toolsUnsupported)),
      );
    });
  });
}
