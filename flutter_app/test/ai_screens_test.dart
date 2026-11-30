// Widget tests for the AI assistant: settings on the Me page, the chat screen,
// memory and delete. HTTP and secure storage are faked; nothing touches a network.
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:inkstone/ai/ai_client.dart';
import 'package:inkstone/ai/ai_settings.dart';
import 'package:inkstone/ai/assistant_store.dart';
import 'package:inkstone/ai/notebook.dart';
import 'package:inkstone/ai/notebook_files.dart';
import 'package:inkstone/ai/notebook_keeper.dart';
import 'package:inkstone/ai/secret_store.dart';
import 'package:inkstone/app.dart';
import 'package:inkstone/data/content_repo.dart';
import 'package:inkstone/data/onboarding.dart';
import 'package:inkstone/data/tarot_catalog.dart';
import 'package:inkstone/router.dart';
import 'package:inkstone/screens/assistant_screen.dart';
import 'package:inkstone/widgets/tarot_reveal.dart';
import 'dart:typed_data';
import 'package:inkstone_engine/inkstone_engine.dart' show NatalTables;
import 'package:inkstone/data/natal_data.dart';
import 'package:inkstone/ai/assistant_engine.dart';
import 'package:inkstone/data/household.dart';
import 'package:inkstone/data/bazi_reading.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'helpers/ai_fakes.dart';

late MemorySecretStore secrets;
late FakeAssistantStore store;
late FakeAiClient client;
late Directory notebookDir;
final List<AiConfig> seenConfigs = [];

Future<void> _pump(WidgetTester tester, [int times = 6]) async {
  for (var i = 0; i < times; i++) {
    await tester.pump(const Duration(milliseconds: 120));
  }
}

/// Text on screen (not the contents of a password field).
Finder _textShown(String part) => find.byWidgetPredicate((w) => w is Text && (w.data ?? w.textSpan?.toPlainText() ?? '').contains(part));

Future<void> _go(WidgetTester tester, String path) async {
  appRouter.go(path);
  await _pump(tester);
  expect(tester.takeException(), isNull, reason: path);
}

/// Scrolls a lazy list until [f] has been built (ensureVisible only works on built widgets).
Future<void> _reveal(WidgetTester tester, Finder f) async {
  for (var i = 0; i < 20 && f.evaluate().isEmpty; i++) {
    await tester.drag(find.byType(Scrollable).first, const Offset(0, -300));
    await tester.pump();
  }
}

Future<void> _toTop(WidgetTester tester) async {
  for (var i = 0; i < 6; i++) {
    await tester.drag(find.byType(Scrollable).first, const Offset(0, 600));
    await tester.pump();
  }
}

Future<void> _tap(WidgetTester tester, Finder f) async {
  await _reveal(tester, f);
  await tester.ensureVisible(f);
  await tester.pump();
  await tester.tap(f);
  await _pump(tester);
}

/// Like [_tap], for buttons that read or write a real file (needs real async).
Future<void> _tapIO(WidgetTester tester, Finder f) async {
  await _reveal(tester, f);
  await tester.ensureVisible(f);
  await tester.pump();
  await tester.runAsync(() async {
    await tester.tap(f);
    await Future<void>.delayed(const Duration(milliseconds: 250));
  });
  // File results come back on the real event loop and are then handled by the app on the next frame.
  for (var i = 0; i < 3; i++) {
    await _pump(tester, 2);
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 150)));
  }
  await _pump(tester);
}

Future<void> _type(WidgetTester tester, String key, String text) async {
  final f = find.byKey(Key(key));
  await tester.ensureVisible(f);
  await tester.enterText(f, text);
  await tester.pump();
}

Future<void> _configure({AiProvider p = AiProvider.claude, String model = 'claude-x'}) async {
  await AiSettingsStore.instance.save(
    provider: p,
    model: model,
    apiKey: p == AiProvider.custom ? null : 'sk-ant-SECRETKEY-0001',
    baseUrl: p == AiProvider.custom ? 'http://100.100.198.25:11434/v1' : null,
  );
}

void main() {
  GoogleFonts.config.allowRuntimeFetching = false;
  TestWidgetsFlutterBinding.ensureInitialized();

    setUp(() {
    SharedPreferences.setMockInitialValues({});
    secrets = MemorySecretStore();
    secretStore = secrets;
    store = FakeAssistantStore();
    AssistantStore.instance = store;
    client = FakeAiClient(pieces: ['Your year ', 'looks steady.']);
    NotebookKeeper.defaultTimeout = null;
    AutoRemember.enabled.value = true;
    notebookDir = Directory.systemTemp.createTempSync('notebook_test');
    NotebookFiles.directory = () async => notebookDir;
    seenConfigs.clear();
    aiClientFactory = (c) {
      seenConfigs.add(c);
      return client;
    };
    AiSettingsStore.instance.current.value = null;
    onboardingComplete = true;
    // Earlier tests' fake model "could not use tools"; start fresh.
    AssistantSession.noTools.clear();
  });

  tearDown(() {
    try {
      notebookDir.deleteSync(recursive: true);
    } catch (_) {}
    aiClientFactory = (c) => createAiClient(c);
    AssistantStore.instance = AssistantStore(() async => throw UnimplementedError());
  });

  Future<void> boot(WidgetTester tester) async {
    // Created inside the test body so the futures belong to the test's fake-async zone.
    Map<String, Object?> j(String f) => jsonDecode(File(f).readAsStringSync()) as Map<String, Object?>;
    ContentRepo.setForTest(AppContent.fromJson(
      forecast: j('assets/content/forecast_templates.json'),
      crystals: j('assets/content/crystals.json'),
      rituals: j('assets/content/rituals.json'),
    ));
    BaziTexts.setForTest(BaziTexts(j('assets/content/bazi_readings.json')));
    NatalData.setForTest(NatalData(
      tables: NatalTables.parse(ByteData.sublistView(File('assets/natal/positions.bin').readAsBytesSync())),
      cities: const [],
      texts: j('assets/content/natal_readings.json'),
    ));
    TarotCatalog.setForTest(TarotCatalog.parse(
      readings: j('assets/content/tarot/readings.json'),
      classifier: j('assets/content/tarot/classifier.json'),
      spreads: j('assets/content/tarot/spreads.json'),
    ));
    tester.view.physicalSize = const Size(412, 915);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    // The router is app-wide; start each test from Today, not where the last one ended.
    appRouter.go(Routes.today);
    await tester.pumpWidget(const InkstoneApp());
    await _pump(tester, 2);
  }

  group('Me page and settings', () {
    testWidgets('Me shows a set-up card and no Ask the Oracle until a provider works', (tester) async {
      await boot(tester);
      await _go(tester, Routes.profile);
      expect(find.byKey(const Key('me-ai-settings')), findsOneWidget);
      expect(find.text('Add a Claude, OpenRouter or local AI key'), findsOneWidget);
      expect(find.byKey(const Key('me-ask-inkstone')), findsNothing);
      await _go(tester, Routes.today);
      expect(find.byKey(const Key('today-ask')), findsNothing);
    });

    testWidgets('Claude: key, test, choose model, save; then Ask the Oracle appears', (tester) async {
      client.models = const [AiModelInfo('claude-x', name: 'Claude X'), AiModelInfo('claude-y', name: 'Claude Y')];
      await boot(tester);
      await _go(tester, Routes.profile);
      await _tap(tester, find.byKey(const Key('me-ai-settings')));
      expect(find.text('AI assistant'), findsWidgets);
      expect(find.byKey(const Key('ai-url')), findsNothing, reason: 'address only for custom');

      // Test before a key is typed.
      await _tap(tester, find.byKey(const Key('ai-test')));
      expect(find.textContaining('Paste your Claude API key'), findsOneWidget);

      await _type(tester, 'ai-key', 'sk-ant-SECRETKEY-0001');
      await _tap(tester, find.byKey(const Key('ai-test')));
      expect(find.textContaining('Connected'), findsOneWidget);
      expect(seenConfigs.last.apiKey, 'sk-ant-SECRETKEY-0001');
      expect(seenConfigs.last.provider, AiProvider.claude);

      await _tap(tester, find.byKey(const Key('ai-choose-model')));
      expect(find.text('Claude X'), findsOneWidget);
      await tester.enterText(find.byKey(const Key('ai-model-search')), 'claude-y');
      await tester.pump();
      expect(find.text('Claude X'), findsNothing);
      await _tap(tester, find.byKey(const Key('model-claude-y')));
      expect(find.widgetWithText(TextField, 'claude-y'), findsOneWidget);

      await _tap(tester, find.byKey(const Key('ai-save')));
      expect(find.text('Saved. The assistant is ready.'), findsOneWidget);
      expect(secrets.data.values, contains('sk-ant-SECRETKEY-0001'));
      final prefs = await SharedPreferences.getInstance();
      expect([for (final k in prefs.getKeys()) '${prefs.get(k)}'].join(), isNot(contains('SECRETKEY')));
      expect(find.byKey(const Key('ai-key')), findsOneWidget);
      expect(_textShown('SECRETKEY'), findsNothing, reason: 'the saved key is not shown again');

      await _go(tester, Routes.profile);
      expect(find.text('Claude · claude-y'), findsOneWidget);
      expect(find.byKey(const Key('me-ask-inkstone')), findsOneWidget);
      await _go(tester, Routes.today);
      expect(find.byKey(const Key('nav-ask')), findsOneWidget, reason: 'the centre button of the bottom bar');
    });

    testWidgets('a rejected key shows a clear message and the key is not echoed', (tester) async {
      client.accessError = AiException(AiErrorKind.badKey, 'The key was not accepted. Check it and try again.', status: 401);
      await boot(tester);
      await _go(tester, Routes.aiSettings);
      await _type(tester, 'ai-key', 'sk-ant-WRONGKEY-123');
      await _tap(tester, find.byKey(const Key('ai-test')));
      expect(find.textContaining('The key was not accepted'), findsOneWidget);
      expect(_textShown('WRONGKEY'), findsNothing);
    });

    testWidgets('OpenRouter is its own provider with its own key', (tester) async {
      await boot(tester);
      await _go(tester, Routes.aiSettings);
      await _tap(tester, find.text('OpenRouter'));
      expect(find.textContaining('openrouter.ai'), findsWidgets);
      await _type(tester, 'ai-key', 'sk-or-ORKEY-0002');
      await _type(tester, 'ai-model', 'anthropic/claude-x');
      await _tap(tester, find.byKey(const Key('ai-save')));
      final s = AiSettingsStore.instance.current.value!;
      expect(s.provider, AiProvider.openRouter);
      expect(s.configured, isTrue);
      final cfg = (await AiSettingsStore.instance.resolve())!;
      expect(cfg.baseUrl, openRouterBaseUrl);
      expect(cfg.apiKey, 'sk-or-ORKEY-0002');
    });

    testWidgets('Local server: http warning, no key needed, Ollama address from the user works', (tester) async {
      client.models = const [AiModelInfo('llama3.1:8b')];
      await boot(tester);
      await _go(tester, Routes.aiSettings);
      await _tap(tester, find.text('Local or custom'));
      expect(find.byKey(const Key('ai-url')), findsOneWidget);
      expect(find.textContaining('Optional'), findsWidgets);
      await _type(tester, 'ai-url', 'http://100.100.198.25:11434/v1');
      expect(find.byKey(const Key('ai-http-warning')), findsOneWidget);
      expect(find.textContaining('Tailscale'), findsWidgets);
      await _type(tester, 'ai-model', 'llama3.1:8b');
      await _tap(tester, find.byKey(const Key('ai-test')));
      expect(find.textContaining('Connected'), findsOneWidget);
      expect(seenConfigs.last.baseUrl, 'http://100.100.198.25:11434/v1');
      expect(seenConfigs.last.apiKey, isNull);
      await _tap(tester, find.byKey(const Key('ai-save')));
      expect(AiSettingsStore.instance.isConfigured, isTrue);
      await _type(tester, 'ai-url', 'https://my.server.example/v1');
      expect(find.byKey(const Key('ai-http-warning')), findsNothing);
    });

    testWidgets('a public http address is refused with an explanation', (tester) async {
      await boot(tester);
      await _go(tester, Routes.aiSettings);
      await _tap(tester, find.text('Local or custom'));
      await _type(tester, 'ai-url', 'http://example.com/v1');
      await _type(tester, 'ai-model', 'm');
      await _tap(tester, find.byKey(const Key('ai-test')));
      expect(find.textContaining('only allowed for servers on your own network'), findsOneWidget);
      await _tap(tester, find.byKey(const Key('ai-save')));
      expect(AiSettingsStore.instance.isConfigured, isFalse);
    });

    testWidgets('typing the model by hand works when the list fails', (tester) async {
      client.models = const [];
      await boot(tester);
      await _go(tester, Routes.aiSettings);
      await _type(tester, 'ai-key', 'sk-ant-SECRETKEY-0001');
      await _tap(tester, find.byKey(const Key('ai-save')));
      expect(find.text('Choose or type a model first.'), findsOneWidget);
      await _type(tester, 'ai-model', 'my-model');
      await _tap(tester, find.byKey(const Key('ai-save')));
      expect(AiSettingsStore.instance.current.value!.model, 'my-model');
    });

    testWidgets('Remove key', (tester) async {
      await _configure();
      await boot(tester);
      await _go(tester, Routes.aiSettings);
      expect(find.byKey(const Key('ai-remove-key')), findsOneWidget);
      await _tap(tester, find.byKey(const Key('ai-remove-key')));
      // (The store also holds the key that encrypts saved data; only the AI key is removed.)
      Iterable<String> aiKeys() => secrets.data.keys.where((k) => k != 'data.key.v1');
      expect(aiKeys(), isNotEmpty, reason: 'asks first');
      await _tap(tester, find.byKey(const Key('ai-remove-confirm')));
      expect(aiKeys(), isEmpty);
      expect(find.text('Key removed from this phone.'), findsOneWidget);
      expect(AiSettingsStore.instance.isConfigured, isFalse);
      await _go(tester, Routes.profile);
      expect(find.byKey(const Key('me-ask-inkstone')), findsNothing);
    });

    testWidgets('Delete my data clears keys, settings, the notebook and chats', (tester) async {
      await _configure();
      await store.insertNote(section: NotebookSection.homes, subject: '', text: 'a note');
      await store.setMeta('summary', 'a summary');
      File('${notebookDir.path}/notebook.md').writeAsStringSync('# Notebook');
      final chat = await store.currentChatId();
      await store.addMessage(chat, 'user', 'hi');
      await boot(tester);
      await _go(tester, Routes.profile);
      await _tap(tester, find.text('Delete my data'));
      expect(find.textContaining('AI assistant settings and API keys'), findsOneWidget);
      await _tap(tester, find.text('Delete everything stored'));
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 300)));
      await _pump(tester);
      expect(secrets.data, isEmpty);
      expect(AiSettingsStore.instance.current.value, isNull);
      expect(store.notes, isEmpty);
      expect(store.meta, isEmpty);
      expect(store.msgs, isEmpty);
      expect(File('${notebookDir.path}/notebook.md').existsSync(), isFalse, reason: 'the exported text file goes too');
      await _go(tester, Routes.profile);
      expect(find.byKey(const Key('me-ask-inkstone')), findsNothing);
    });

    testWidgets('settings screen builds at a small width', (tester) async {
      tester.view.physicalSize = const Size(360, 640);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(const InkstoneApp());
      await _go(tester, Routes.aiSettings);
      await _tap(tester, find.text('Local or custom'));
      await _type(tester, 'ai-url', 'http://100.100.198.25:11434/v1');
      expect(tester.takeException(), isNull);
    });
  });

  group('Ask the Oracle', () {
    testWidgets('without a provider it explains and links to settings', (tester) async {
      await boot(tester);
      await _go(tester, Routes.assistant);
      expect(find.byKey(const Key('assistant-setup-text')), findsOneWidget);
      expect(find.byKey(const Key('chat-input')), findsNothing);
      await _tap(tester, find.byKey(const Key('assistant-setup')));
      expect(find.text('Provider'), findsOneWidget);
    });

    testWidgets('first open shows the privacy notice; Not now leaves, I understand continues', (tester) async {
      await _configure();
      await boot(tester);
      await _go(tester, Routes.assistant);
      expect(find.text('Before you chat'), findsOneWidget);
      expect(find.textContaining('not sent to us'), findsOneWidget);
      expect(find.textContaining('keeps a notebook about you on this phone'), findsOneWidget);
      expect(find.textContaining('The notebook stays on your phone'), findsOneWidget);
      expect(find.textContaining('Claude (claude-x)'), findsOneWidget);
      await _tap(tester, find.byKey(const Key('notice-back')));
      expect(find.byKey(const Key('chat-input')), findsNothing);
      await _go(tester, Routes.assistant);
      // The chat is its own full-screen page now, so opening it again asks again.
      expect(find.text('Before you chat'), findsOneWidget, reason: 'locked until the notice is accepted');
      await _tap(tester, find.byKey(const Key('notice-continue')));
      expect(find.byKey(const Key('chat-input')), findsOneWidget);
      expect(find.byKey(const Key('assistant-privacy-line')), findsOneWidget);
      expect(find.textContaining('not to us'), findsOneWidget);
      await _go(tester, Routes.today);
      await _go(tester, Routes.assistant);
      expect(find.text('Before you chat'), findsNothing, reason: 'remembered');
    });

    Future<void> openChat(WidgetTester tester) async {
      await _configure();
      await LocalNoticeAck.ack();
      await boot(tester);
      await _go(tester, Routes.assistant);
      expect(find.byKey(const Key('chat-input')), findsOneWidget);
    }

    testWidgets('ask, stream an answer with Based-on chips; nothing needs saving by hand', (tester) async {
      await openChat(tester);
      await _type(tester, 'chat-input', 'How is next year for me?');
      await _tap(tester, find.byKey(const Key('send')));
      await _pump(tester, 10);
      expect(find.text('How is next year for me?'), findsOneWidget);
      expect(find.text('Your year looks steady.'), findsOneWidget);
      expect(find.text('Based on'), findsOneWidget);
      expect(find.textContaining('Your Year 2027'), findsWidgets);
      expect(client.lastSystem, contains('Your Year 2027 for Boon Eng'));
      expect(seenConfigs.last.apiKey, 'sk-ant-SECRETKEY-0001');
      expect(find.text('Keep'), findsNothing);
      expect(find.text('Dismiss'), findsNothing);
      expect(find.byKey(const Key('send')), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('after each answer the assistant writes into the notebook by itself and says so', (tester) async {
      client.extractionReply = '{"notes":[{"section":"people","subject":"Mei","fact":"Mei is the user\'s sister","replaces":null}],"forget":[],"summary":null}';
      await openChat(tester);
      await _type(tester, 'chat-input', 'My sister Mei is visiting');
      await _tap(tester, find.byKey(const Key('send')));
      await _pump(tester, 12);
      expect(client.chatCalls, 1);
      expect(client.extractCalls, 1);
      expect(client.lastExtractPrompt, contains('My sister Mei is visiting'));
      expect(store.notes.single.subject, 'Mei');
      expect(store.notes.single.source, 'auto');
      final answerId = store.msgs.last.id;
      expect(find.byKey(Key('noted-$answerId')), findsOneWidget);
      expect(find.textContaining('Added to your notebook: Mei: Mei is the user'), findsOneWidget);
      // The next question carries the notebook.
      await _type(tester, 'chat-input', 'Where should she sleep?');
      await _tap(tester, find.byKey(const Key('send')));
      await _pump(tester, 12);
      expect(client.lastSystem, contains('Mei: Mei is the user'));
      expect(tester.takeException(), isNull);
    });

    testWidgets('with Remember automatically off, nothing is noted', (tester) async {
      client.extractionReply = '{"notes":[{"section":"people","subject":"Mei","fact":"Mei is the user\'s sister"}],"forget":[],"summary":null}';
      await openChat(tester);
      await AutoRemember.set(false);
      await _type(tester, 'chat-input', 'My sister Mei is visiting');
      await _tap(tester, find.byKey(const Key('send')));
      await _pump(tester, 12);
      expect(find.text('Your year looks steady.'), findsOneWidget);
      expect(client.extractCalls, 0);
      expect(store.notes, isEmpty);
    });

    testWidgets('if note-taking fails the chat carries on and shows no error', (tester) async {
      client.extractionError = AiException(AiErrorKind.network, 'offline');
      await openChat(tester);
      await _type(tester, 'chat-input', 'hello');
      await _tap(tester, find.byKey(const Key('send')));
      await _pump(tester, 12);
      expect(find.text('Your year looks steady.'), findsOneWidget);
      expect(find.byKey(const Key('assistant-error')), findsNothing);
      expect(find.textContaining('Added to your notebook'), findsNothing);
      expect(store.notes, isEmpty);
      await _type(tester, 'chat-input', 'still here?');
      await _tap(tester, find.byKey(const Key('send')));
      await _pump(tester, 12);
      expect(find.byKey(const Key('assistant-error')), findsNothing);
      expect(store.msgs.where((m) => m.role == 'assistant').length, 2);
      expect(tester.takeException(), isNull);
    });

    testWidgets('with tools: it looks things up, shows a button for a change, and only does it on tap', (tester) async {
      client.steps.addAll([
        const AiStep(toolCalls: [
          AiToolCall(id: 't1', name: 'propose_add_family_member', args: {'name': 'Mei Ling', 'birth_date': '1962-03-09', 'gender': 'female', 'relation': 'parent'}),
        ]),
        const AiStep(text: 'I can add your mother. Tap Do it below.'),
      ]);
      await openChat(tester);
      final before = household.value.length;
      await _type(tester, 'chat-input', 'Add my mum Mei Ling, born 9 March 1962');
      await _tap(tester, find.byKey(const Key('send')));
      await _pump(tester, 12);
      expect(find.text('I can add your mother. Tap Do it below.'), findsOneWidget);
      expect(find.text('Add Mei Ling to your family'), findsOneWidget);
      expect(household.value.length, before, reason: 'nothing until the user taps');
      await _tap(tester, find.byWidgetPredicate((w) => w.key is ValueKey<String> && (w.key! as ValueKey<String>).value.startsWith('action-do-')));
      expect(household.value.length, before + 1);
      expect(household.value.last.relation, 'parent');
      expect(find.text('Add Mei Ling to your family'), findsNothing);
    });

    testWidgets('add a photo: thumbnail, sent with the question, then gone', (tester) async {
      // A real 1x1 PNG.
      AssistantScreen.pickPhoto = (_) async => Uint8List.fromList(base64Decode('iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNkYPhfDwAChwGA60e6kgAAAABJRU5ErkJggg=='));
      client.steps.add(const AiStep(text: 'I can see a bright bedroom.'));
      await openChat(tester);
      await _tap(tester, find.byKey(const Key('attach-photo')));
      await _tap(tester, find.byKey(const Key('photo-gallery')));
      expect(find.byKey(const Key('photo-thumb-0')), findsOneWidget);
      await _type(tester, 'chat-input', 'How is this bedroom?');
      await _tap(tester, find.byKey(const Key('send')));
      await _pump(tester, 10);
      expect(client.stepMessages.single.last.images, hasLength(1));
      expect(find.byKey(const Key('photo-thumb-0')), findsNothing);
      expect(find.text('How is this bedroom?\n[photo sent]'), findsWidgets);
      expect(find.text('I can see a bright bedroom.'), findsOneWidget);
    });

    testWidgets('a tarot draw lands in Readings history', (tester) async {
      await openChat(tester);
      await _type(tester, 'chat-input', 'Draw a tarot card about my career');
      await _tap(tester, find.byKey(const Key('send')));
      await _pump(tester, 12);
      final n = store.notes.where((x) => x.section == NotebookSection.readings).single;
      expect(n.text, startsWith('Tarot '));
      // The cards are shown in the chat, with the fading note.
      expect(find.byType(TarotReveal), findsOneWidget);
      expect(find.text('Tarot draws are remembered for 3 days.'), findsOneWidget);
    });

    testWidgets('starting a new chat folds the old one into the summary', (tester) async {
      client.summaryReply = '{"notes":[],"forget":[],"summary":"They asked about next year."}';
      await openChat(tester);
      await _type(tester, 'chat-input', 'How is next year for me?');
      await _tap(tester, find.byKey(const Key('send')));
      await _pump(tester, 12);
      final old = store.msgs.first.chatId;
      await _tap(tester, find.byKey(const Key('new-chat')));
      await _pump(tester, 12);
      expect(client.summaryCalls, 1);
      expect(store.digested, contains(old));
      expect(store.meta['summary'], 'They asked about next year.');
      expect(find.text('How is next year for me?'), findsNothing);
    });

    testWidgets('a suggestion chip sends a question; empty input does nothing', (tester) async {
      await openChat(tester);
      await _tap(tester, find.byKey(const Key('send')));
      expect(client.chatCalls, 0);
      await _tap(tester, find.byKey(const Key('suggest-1')));
      await _pump(tester, 10);
      expect(client.chatCalls, 1);
      expect(find.text('Which direction should our bed face?'), findsWidgets);
    });

    testWidgets('an error shows a card; Try again resends without duplicating the question', (tester) async {
      client.error = AiException(AiErrorKind.network, 'Could not reach the server. Check the address and your connection.');
      await openChat(tester);
      await _type(tester, 'chat-input', 'anyone there?');
      await _tap(tester, find.byKey(const Key('send')));
      await _pump(tester, 6);
      expect(find.byKey(const Key('assistant-error')), findsOneWidget);
      expect(find.textContaining('Could not reach the server'), findsOneWidget);
      client.error = null;
      await _tap(tester, find.byKey(const Key('assistant-retry')));
      await _pump(tester, 10);
      expect(find.byKey(const Key('assistant-error')), findsNothing);
      expect(find.text('anyone there?'), findsOneWidget);
      expect(find.text('Your year looks steady.'), findsOneWidget);
      expect(store.msgs.where((m) => m.role == 'user').length, 1);
    });

    testWidgets('a bad key error links to AI settings', (tester) async {
      client.error = AiException(AiErrorKind.badKey, 'The key was not accepted. Check it and try again.', status: 401);
      await openChat(tester);
      await _type(tester, 'chat-input', 'hi');
      await _tap(tester, find.byKey(const Key('send')));
      await _pump(tester, 6);
      await _tap(tester, find.byKey(const Key('assistant-to-settings')));
      expect(find.text('Provider'), findsOneWidget);
    });

    testWidgets('Stop ends an answer that is still arriving', (tester) async {
      client.pieceDelay = const Duration(seconds: 1);
      client.pieces = List.generate(40, (i) => 'word$i ');
      await openChat(tester);
      await _type(tester, 'chat-input', 'long one');
      await tester.tap(find.byKey(const Key('send')));
      await tester.pump(const Duration(milliseconds: 50));
      await tester.pump(const Duration(milliseconds: 1500));
      expect(find.byKey(const Key('stop')), findsOneWidget);
      await tester.tap(find.byKey(const Key('stop')));
      for (var i = 0; i < 6; i++) {
        await tester.pump(const Duration(seconds: 1));
      }
      expect(find.byKey(const Key('send')), findsOneWidget);
      expect(find.textContaining('(stopped)'), findsOneWidget);
    });

    testWidgets('Report this answer saves a report and flags the answer', (tester) async {
      await openChat(tester);
      await _type(tester, 'chat-input', 'hello');
      await _tap(tester, find.byKey(const Key('send')));
      await _pump(tester, 10);
      final answerId = store.msgs.last.id;
      await _tap(tester, find.byKey(Key('report-$answerId')));
      expect(find.text('Report this answer'), findsOneWidget);
      await _tap(tester, find.text('Harmful or unsafe'));
      await tester.enterText(find.byKey(const Key('report-note')), 'looked unsafe');
      await _tap(tester, find.byKey(const Key('report-save')));
      expect(store.reports.single, (answerId, 'Harmful or unsafe', 'looked unsafe'));
      expect(find.byTooltip('Reported'), findsOneWidget);
      expect(find.textContaining('saved on this phone'), findsWidgets);
    });

    testWidgets('New chat starts empty; the toolbar opens memories and settings', (tester) async {
      await openChat(tester);
      await _type(tester, 'chat-input', 'hello');
      await _tap(tester, find.byKey(const Key('send')));
      await _pump(tester, 10);
      expect(find.text('hello'), findsOneWidget);
      await _tap(tester, find.byKey(const Key('new-chat')));
      expect(find.text('hello'), findsNothing);
      expect(find.byKey(const Key('suggest-0')), findsOneWidget);
      await _tap(tester, find.byKey(const Key('open-memories')));
      expect(find.text('What I remember'), findsWidgets);
      await _go(tester, Routes.assistant);
      await _tap(tester, find.byKey(const Key('open-ai-settings')));
      expect(find.text('Provider'), findsOneWidget);
    });

    testWidgets('when chat storage fails the screen says so instead of crashing', (tester) async {
      await _configure();
      await LocalNoticeAck.ack();
      store.failMessages = true;
      await boot(tester);
      await _go(tester, Routes.assistant);
      await _type(tester, 'chat-input', 'hello');
      await _tap(tester, find.byKey(const Key('send')));
      await _pump(tester, 6);
      expect(find.byKey(const Key('assistant-error')), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('a local Ollama provider chats without any key', (tester) async {
      await _configure(p: AiProvider.custom, model: 'llama3.1:8b');
      await LocalNoticeAck.ack();
      await boot(tester);
      await _go(tester, Routes.assistant);
      await _type(tester, 'chat-input', 'hi');
      await _tap(tester, find.byKey(const Key('send')));
      await _pump(tester, 10);
      expect(seenConfigs.last.provider, AiProvider.custom);
      expect(seenConfigs.last.apiKey, isNull);
      expect(seenConfigs.last.baseUrl, 'http://100.100.198.25:11434/v1');
      expect(find.textContaining('Local or custom · llama3.1:8b'), findsOneWidget);
    });
  });

  group('What I remember (the notebook)', () {
    Future<void> seed() async {
      await store.insertNote(section: NotebookSection.people, subject: 'Mei', text: 'Mei is the user\'s sister', at: DateTime(2026, 11, 20));
      await store.insertNote(section: NotebookSection.homes, subject: '', text: 'The flat faces south-east', at: DateTime(2026, 11, 21));
      await store.setMeta('summary', 'They are planning a move.');
    }

    testWidgets('shows the summary and the notes grouped by section, with who wrote them', (tester) async {
      await seed();
      await boot(tester);
      await _go(tester, Routes.memories);
      expect(find.byKey(const Key('notebook-summary')), findsOneWidget);
      expect(find.text('They are planning a move.'), findsOneWidget);
      expect(find.byKey(const Key('section-people')), findsOneWidget);
      expect(find.byKey(const Key('section-homes')), findsOneWidget);
      expect(find.byKey(const Key('section-goals')), findsNothing, reason: 'empty sections are hidden');
      expect(find.text('Mei is the user\'s sister'), findsOneWidget);
      expect(find.textContaining('Noted by the assistant, 20 Nov 2026'), findsOneWidget);
      expect(find.textContaining('It stays on this phone'), findsOneWidget);
      expect(find.byKey(const Key('memory-empty')), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('empty notebook explains itself', (tester) async {
      await boot(tester);
      await _go(tester, Routes.memories);
      expect(find.byKey(const Key('memory-empty')), findsOneWidget);
      expect(find.byKey(const Key('notebook-auto')), findsOneWidget);
    });

    testWidgets('add, edit (it becomes yours), pin, delete', (tester) async {
      await boot(tester);
      await _go(tester, Routes.memories);
      await _tap(tester, find.byKey(const Key('memory-add')));
      await tester.enterText(find.byKey(const Key('memory-subject')), 'Jiahui');
      await tester.enterText(find.byKey(const Key('memory-text')), 'likes soft colours');
      await _tap(tester, find.byKey(const Key('memory-save')));
      expect(find.text('likes soft colours'), findsOneWidget);
      expect(find.textContaining('Added by you'), findsOneWidget);
      final id = store.notes.single.id;
      expect(store.notes.single.subject, 'Jiahui');
      expect(store.notes.single.byUser, isTrue);

      await _tap(tester, find.byKey(Key('edit-$id')));
      await tester.enterText(find.byKey(const Key('memory-text')), 'likes calm colours');
      await _tap(tester, find.byKey(const Key('memory-save')));
      expect(find.text('likes calm colours'), findsOneWidget);
      await _tap(tester, find.byKey(Key('pin-$id')));
      expect(store.notes.single.pinned, isTrue);
      await _tap(tester, find.byKey(Key('delete-$id')));
      expect(store.notes, isEmpty);
      expect(find.byKey(const Key('memory-empty')), findsOneWidget);
      // A single delete can be undone from the snack bar.
      await _tap(tester, find.text('Undo'));
      expect(store.notes.length, 1);
      await _tap(tester, find.byKey(Key('delete-${store.notes.single.id}')));
      expect(store.notes, isEmpty);
    });

    testWidgets('editing a note the assistant wrote makes it yours, so it is protected', (tester) async {
      await seed();
      await boot(tester);
      await _go(tester, Routes.memories);
      final id = store.notes.firstWhere((n) => n.subject == 'Mei').id;
      expect(store.notes.firstWhere((n) => n.id == id).byUser, isFalse);
      await _tap(tester, find.byKey(Key('edit-$id')));
      await tester.enterText(find.byKey(const Key('memory-text')), 'Mei is the user\'s younger sister');
      await _tap(tester, find.byKey(const Key('memory-save')));
      final n = store.notes.firstWhere((x) => x.id == id);
      expect(n.byUser, isTrue);
      expect(n.text, contains('younger'));
    });

    testWidgets('a password, key, ID number or exact birth date is refused', (tester) async {
      await boot(tester);
      await _go(tester, Routes.memories);
      await _tap(tester, find.byKey(const Key('memory-add')));
      await tester.enterText(find.byKey(const Key('memory-text')), 'Mei was born on 12 March 1990');
      await _tap(tester, find.byKey(const Key('memory-save')));
      expect(store.notes, isEmpty);
      expect(find.textContaining('looks like a password'), findsOneWidget);
    });

    testWidgets('the summary can be edited and cleared', (tester) async {
      await seed();
      await boot(tester);
      await _go(tester, Routes.memories);
      await _tap(tester, find.byKey(const Key('summary-edit')));
      await tester.enterText(find.byKey(const Key('summary-text')), 'Now they are decorating.');
      await _tap(tester, find.byKey(const Key('summary-save')));
      expect(store.meta['summary'], 'Now they are decorating.');
      await _tap(tester, find.byKey(const Key('summary-clear')));
      expect(store.meta['summary'], isNull);
      expect(find.byKey(const Key('notebook-summary')), findsNothing);
    });

    testWidgets('Remember automatically can be switched off here and in the AI settings', (tester) async {
      await _configure();
      await boot(tester);
      await _go(tester, Routes.memories);
      expect(AutoRemember.enabled.value, isTrue);
      expect(tester.widget<SwitchListTile>(find.byKey(const Key('notebook-auto'))).value, isTrue);
      await _tap(tester, find.byKey(const Key('notebook-auto')));
      expect(AutoRemember.enabled.value, isFalse);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getBool('ai.auto_remember.v1'), isFalse);
      await _go(tester, Routes.aiSettings);
      await _reveal(tester, find.byKey(const Key('ai-auto-remember')));
      expect(tester.widget<SwitchListTile>(find.byKey(const Key('ai-auto-remember'))).value, isFalse);
      await _tap(tester, find.byKey(const Key('ai-auto-remember')));
      expect(AutoRemember.enabled.value, isTrue);
      expect(find.textContaining('parts that look relevant'), findsWidgets);
      await _tap(tester, find.byKey(const Key('ai-open-notebook')));
      expect(find.text('What I remember'), findsWidgets);
    });

    testWidgets('export writes notebook.md; import reads pasted text and the saved file', (tester) async {
      await seed();
      await boot(tester);
      await _go(tester, Routes.memories);
      await _tapIO(tester, find.byKey(const Key('notebook-export')));
      final f = File('${notebookDir.path}/notebook.md');
      expect(f.existsSync(), isTrue);
      final text = f.readAsStringSync();
      expect(text, contains('# Notebook'));
      expect(text, contains('- [Mei] Mei is the user\'s sister'));
      expect(text, contains('They are planning a move.'));
      expect(find.byKey(const Key('export-text')), findsOneWidget);
      await _tap(tester, find.byKey(const Key('export-done')));

      // Edit the file by hand, then load it back in.
      f.writeAsStringSync('${text.replaceFirst('(nothing yet)', '- [Dad] Dad likes tea')}');
      await _tap(tester, find.byKey(const Key('notebook-import')));
      await _tapIO(tester, find.byKey(const Key('import-load-file')));
      expect(tester.widget<TextField>(find.byKey(const Key('import-text'))).controller!.text, contains('Dad likes tea'));
      await _tap(tester, find.byKey(const Key('import-confirm')));
      await _pump(tester, 6);
      expect(store.notes.any((n) => n.text == 'Dad likes tea'), isTrue);
      expect(find.textContaining('Imported'), findsOneWidget);

      // Pasted text works without any file.
      await _pump(tester, 40);
      await _tap(tester, find.byKey(const Key('notebook-import')));
      await tester.enterText(find.byKey(const Key('import-text')), '## Goals and questions\n- Wants a calmer 2027\n');
      await _tap(tester, find.byKey(const Key('import-confirm')));
      expect(store.notes.any((n) => n.text == 'Wants a calmer 2027' && n.section == NotebookSection.goals), isTrue);
      expect(tester.takeException(), isNull);
    });

    testWidgets('loading the saved file says so when there is none', (tester) async {
      await boot(tester);
      await _go(tester, Routes.memories);
      await _tap(tester, find.byKey(const Key('notebook-import')));
      await _tapIO(tester, find.byKey(const Key('import-load-file')));
      expect(find.textContaining('no saved notebook file'), findsOneWidget);
    });

    testWidgets('Forget everything deletes the notebook, summary, chats and the text file', (tester) async {
      await seed();
      final chat = await store.currentChatId();
      await store.addMessage(chat, 'user', 'hi');
      File('${notebookDir.path}/notebook.md').writeAsStringSync('# Notebook');
      await boot(tester);
      await _go(tester, Routes.memories);
      await _tap(tester, find.byKey(const Key('memory-forget')));
      expect(find.textContaining('deletes the whole notebook'), findsOneWidget);
      await _tapIO(tester, find.byKey(const Key('forget-confirm')));
      expect(store.notes, isEmpty);
      expect(store.meta, isEmpty);
      expect(store.msgs, isEmpty);
      expect(File('${notebookDir.path}/notebook.md').existsSync(), isFalse);
      await _toTop(tester);
      expect(find.byKey(const Key('memory-empty')), findsOneWidget);
    });

    testWidgets('cancelling Forget everything keeps the notebook', (tester) async {
      await seed();
      await boot(tester);
      await _go(tester, Routes.memories);
      await _tap(tester, find.byKey(const Key('memory-forget')));
      await _tap(tester, find.text('Cancel'));
      expect(store.notes.length, 2);
      expect(find.text('The flat faces south-east'), findsOneWidget);
    });

    testWidgets('a broken store shows a message instead of crashing', (tester) async {
      AssistantStore.instance = _BrokenStore();
      await boot(tester);
      await _go(tester, Routes.memories);
      expect(find.textContaining('not available'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });
}

class _BrokenStore extends FakeAssistantStore {
  @override
  Future<List<NoteEntry>> listNotes() async => throw StateError('db down');
}

/// Marks the privacy notice as accepted, as the user would on first open.
abstract final class LocalNoticeAck {
  static Future<void> ack() async {
    final p = await SharedPreferences.getInstance();
    await p.setBool('ai.notice_ack.v2', true);
  }
}
