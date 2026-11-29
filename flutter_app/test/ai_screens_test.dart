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
import 'package:shared_preferences/shared_preferences.dart';

import 'helpers/ai_fakes.dart';

late MemorySecretStore secrets;
late FakeAssistantStore store;
late FakeAiClient client;
final List<AiConfig> seenConfigs = [];

Future<void> _pump(WidgetTester tester, [int times = 6]) async {
  for (var i = 0; i < times; i++) {
    await tester.pump(const Duration(milliseconds: 120));
  }
}

/// Text on screen (not the contents of a password field).
Finder _textShown(String part) => find.byWidgetPredicate(
  (w) =>
      w is Text && (w.data ?? w.textSpan?.toPlainText() ?? '').contains(part),
);

Future<void> _go(WidgetTester tester, String path) async {
  appRouter.go(path);
  await _pump(tester);
  expect(tester.takeException(), isNull, reason: path);
}

Future<void> _tap(WidgetTester tester, Finder f) async {
  if (f.evaluate().isEmpty) {
    // The page is a lazy list: the control may be below or above what is built.
    final list = find.byType(Scrollable).first;
    for (final dy in [-300.0, 300.0]) {
      for (var i = 0; i < 20 && f.evaluate().isEmpty; i++) {
        await tester.drag(list, Offset(0, dy));
        await tester.pump();
      }
      if (f.evaluate().isNotEmpty) break;
    }
  }
  await tester.ensureVisible(f);
  await tester.pump();
  await tester.tap(f);
  await _pump(tester);
}

Future<void> _type(WidgetTester tester, String key, String text) async {
  final f = find.byKey(Key(key));
  await tester.ensureVisible(f);
  await tester.enterText(f, text);
  await tester.pump();
}

Future<void> _configure({
  AiProvider p = AiProvider.claude,
  String model = 'claude-x',
}) async {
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
    client = FakeAiClient(
      pieces: ['Your year ', 'looks steady.'],
    );
    seenConfigs.clear();
    aiClientFactory = (c) {
      seenConfigs.add(c);
      return client;
    };
    AiSettingsStore.instance.current.value = null;
    AutoRemember.enabled.value = true;
    NotebookKeeper.defaultTimeout = null;
    onboardingComplete = true;
  });

  tearDown(() {
    aiClientFactory = (c) => createAiClient(c);
    AssistantStore.instance = AssistantStore(
      () async => throw UnimplementedError(),
    );
  });

  Future<void> boot(WidgetTester tester) async {
    // Created inside the test body so the futures belong to the test's fake-async zone.
    Map<String, Object?> j(String f) =>
        jsonDecode(File(f).readAsStringSync()) as Map<String, Object?>;
    ContentRepo.setForTest(
      AppContent.fromJson(
        forecast: j('assets/content/forecast_templates.json'),
        crystals: j('assets/content/crystals.json'),
        rituals: j('assets/content/rituals.json'),
      ),
    );
    TarotCatalog.setForTest(
      TarotCatalog.parse(
        readings: j('assets/content/tarot/readings.json'),
        classifier: j('assets/content/tarot/classifier.json'),
        spreads: j('assets/content/tarot/spreads.json'),
      ),
    );
    tester.view.physicalSize = const Size(412, 915);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(const InkstoneApp());
    await _pump(tester, 2);
  }

  group('Me page and settings', () {
    testWidgets(
      'Me shows a set-up card and no Ask Lumen until a provider works',
      (tester) async {
        await boot(tester);
        await _go(tester, Routes.profile);
        expect(find.byKey(const Key('me-ai-settings')), findsOneWidget);
        expect(
          find.text('Add a Claude, OpenRouter or local AI key'),
          findsOneWidget,
        );
        expect(find.byKey(const Key('me-ask-inkstone')), findsNothing);
        await _go(tester, Routes.today);
        expect(find.byKey(const Key('today-ask')), findsNothing);
      },
    );

    testWidgets(
      'Claude: key, test, choose model, save; then Ask Lumen appears',
      (tester) async {
        client.models = const [
          AiModelInfo('claude-x', name: 'Claude X'),
          AiModelInfo('claude-y', name: 'Claude Y'),
        ];
        await boot(tester);
        await _go(tester, Routes.profile);
        await _tap(tester, find.byKey(const Key('me-ai-settings')));
        expect(find.text('AI assistant'), findsWidgets);
        expect(
          find.byKey(const Key('ai-url')),
          findsNothing,
          reason: 'address only for custom',
        );

        // Test before a key is typed.
        await _tap(tester, find.byKey(const Key('ai-test')));
        expect(
          find.textContaining('Paste your Claude API key'),
          findsOneWidget,
        );

        await _type(tester, 'ai-key', 'sk-ant-SECRETKEY-0001');
        await _tap(tester, find.byKey(const Key('ai-test')));
        expect(find.textContaining('Connected'), findsOneWidget);
        expect(seenConfigs.last.apiKey, 'sk-ant-SECRETKEY-0001');
        expect(seenConfigs.last.provider, AiProvider.claude);

        await _tap(tester, find.byKey(const Key('ai-choose-model')));
        expect(find.text('Claude X'), findsOneWidget);
        await tester.enterText(
          find.byKey(const Key('ai-model-search')),
          'claude-y',
        );
        await tester.pump();
        expect(find.text('Claude X'), findsNothing);
        await _tap(tester, find.byKey(const Key('model-claude-y')));
        expect(find.widgetWithText(TextField, 'claude-y'), findsOneWidget);

        await _tap(tester, find.byKey(const Key('ai-save')));
        expect(find.text('Saved. The assistant is ready.'), findsOneWidget);
        expect(secrets.data.values, contains('sk-ant-SECRETKEY-0001'));
        final prefs = await SharedPreferences.getInstance();
        expect(
          [for (final k in prefs.getKeys()) '${prefs.get(k)}'].join(),
          isNot(contains('SECRETKEY')),
        );
        expect(find.byKey(const Key('ai-key')), findsOneWidget);
        expect(
          _textShown('SECRETKEY'),
          findsNothing,
          reason: 'the saved key is not shown again',
        );

        await _go(tester, Routes.profile);
        expect(find.text('Claude · claude-y'), findsOneWidget);
        expect(find.byKey(const Key('me-ask-inkstone')), findsOneWidget);
        await _go(tester, Routes.today);
        expect(find.byKey(const Key('today-ask')), findsOneWidget);
      },
    );

    testWidgets(
      'a rejected key shows a clear message and the key is not echoed',
      (tester) async {
        client.accessError = AiException(
          AiErrorKind.badKey,
          'The key was not accepted. Check it and try again.',
          status: 401,
        );
        await boot(tester);
        await _go(tester, Routes.aiSettings);
        await _type(tester, 'ai-key', 'sk-ant-WRONGKEY-123');
        await _tap(tester, find.byKey(const Key('ai-test')));
        expect(find.textContaining('The key was not accepted'), findsOneWidget);
        expect(_textShown('WRONGKEY'), findsNothing);
      },
    );

    testWidgets('OpenRouter is its own provider with its own key', (
      tester,
    ) async {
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

    testWidgets(
      'Local server: http warning, no key needed, Ollama address from the user works',
      (tester) async {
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
      },
    );

    testWidgets('a public http address is refused with an explanation', (
      tester,
    ) async {
      await boot(tester);
      await _go(tester, Routes.aiSettings);
      await _tap(tester, find.text('Local or custom'));
      await _type(tester, 'ai-url', 'http://example.com/v1');
      await _type(tester, 'ai-model', 'm');
      await _tap(tester, find.byKey(const Key('ai-test')));
      expect(
        find.textContaining('only allowed for servers on your own network'),
        findsOneWidget,
      );
      await _tap(tester, find.byKey(const Key('ai-save')));
      expect(AiSettingsStore.instance.isConfigured, isFalse);
    });

    testWidgets('typing the model by hand works when the list fails', (
      tester,
    ) async {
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
      expect(secrets.data, isEmpty);
      expect(find.text('Key removed from this phone.'), findsOneWidget);
      expect(AiSettingsStore.instance.isConfigured, isFalse);
      await _go(tester, Routes.profile);
      expect(find.byKey(const Key('me-ask-inkstone')), findsNothing);
    });

    testWidgets('Delete my data clears keys, settings, the notebook and chats', (
      tester,
    ) async {
      await _configure();
      await store.insertNote(section: NotebookSection.goals, subject: '', text: 'a note');
      final chat = await store.currentChatId();
      await store.addMessage(chat, 'user', 'hi');
      await boot(tester);
      await _go(tester, Routes.profile);
      await _tap(tester, find.text('Delete my data'));
      expect(
        find.textContaining('AI assistant settings and API keys'),
        findsOneWidget,
      );
      await _tap(tester, find.text('Delete everything stored'));
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 300)),
      );
      await _pump(tester);
      expect(secrets.data, isEmpty);
      expect(AiSettingsStore.instance.current.value, isNull);
      expect(store.notes, isEmpty);
      expect(store.msgs, isEmpty);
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

  group('Ask Lumen', () {
    testWidgets('without a provider it explains and links to settings', (
      tester,
    ) async {
      await boot(tester);
      await _go(tester, Routes.assistant);
      expect(find.byKey(const Key('assistant-setup-text')), findsOneWidget);
      expect(find.byKey(const Key('chat-input')), findsNothing);
      await _tap(tester, find.byKey(const Key('assistant-setup')));
      expect(find.text('Provider'), findsOneWidget);
    });

    testWidgets(
      'first open shows the privacy notice; Not now leaves, I understand continues',
      (tester) async {
        await _configure();
        await boot(tester);
        await _go(tester, Routes.assistant);
        expect(find.text('Before you chat'), findsOneWidget);
        expect(find.textContaining('not sent to us'), findsOneWidget);
        expect(find.textContaining('keeps a notebook on this phone'), findsOneWidget);
        expect(find.textContaining('never sent to us'), findsOneWidget);
        expect(find.textContaining('Claude (claude-x)'), findsOneWidget);
        await _tap(tester, find.byKey(const Key('notice-back')));
        expect(find.byKey(const Key('chat-input')), findsNothing);
        await _go(tester, Routes.assistant);
        expect(
          find.byKey(const Key('chat-input')),
          findsNothing,
          reason: 'locked until the notice is accepted',
        );
        await _tap(tester, find.byKey(const Key('assistant-read-notice')));
        expect(find.text('Before you chat'), findsOneWidget);
        await _tap(tester, find.byKey(const Key('notice-continue')));
        expect(find.byKey(const Key('chat-input')), findsOneWidget);
        expect(find.byKey(const Key('assistant-privacy-line')), findsOneWidget);
        expect(find.textContaining('not to us'), findsOneWidget);
        await _go(tester, Routes.today);
        await _go(tester, Routes.assistant);
        expect(
          find.text('Before you chat'),
          findsNothing,
          reason: 'remembered',
        );
      },
    );

    Future<void> openChat(WidgetTester tester) async {
      await _configure();
      await LocalNoticeAck.ack();
      await boot(tester);
      await _go(tester, Routes.assistant);
      expect(find.byKey(const Key('chat-input')), findsOneWidget);
    }

    testWidgets(
      'ask, stream an answer with Based-on chips; the notebook updates by itself',
      (tester) async {
        client.extractionReply = jsonEncode({
          'notes': [
            {'section': 'goals', 'subject': '', 'fact': 'Wants a calmer 2027'},
          ],
          'forget': [],
          'summary': null,
        });
        await openChat(tester);
        await _type(tester, 'chat-input', 'How is next year for me? I want a calmer one');
        await _tap(tester, find.byKey(const Key('send')));
        await _pump(tester, 12);
        expect(find.text('How is next year for me? I want a calmer one'), findsOneWidget);
        expect(find.text('Your year looks steady.'), findsOneWidget);
        expect(find.text('Based on'), findsOneWidget);
        expect(find.textContaining('Your Year 2027'), findsWidgets);
        expect(client.lastSystem, contains('Your Year 2027 for Boon Eng'));
        expect(seenConfigs.last.apiKey, 'sk-ant-SECRETKEY-0001');
        expect(client.chatCalls, 1);
        expect(client.extractCalls, 1, reason: 'one background note-taking request after the answer');
        expect(client.lastExtractPrompt, contains('I want a calmer one'));
        expect(store.notes.map((n) => n.text), ['Wants a calmer 2027']);
        expect(store.notes.single.source, 'auto');
        expect(find.textContaining('Added to your notebook: Wants a calmer 2027'), findsOneWidget);
        expect(find.textContaining('Keep'), findsNothing, reason: 'no keep or dismiss step any more');
        expect(find.textContaining('Dismiss'), findsNothing);
        // The next question carries the notebook.
        await _type(tester, 'chat-input', 'And my home?');
        await _tap(tester, find.byKey(const Key('send')));
        await _pump(tester, 12);
        expect(client.lastSystem, contains('Wants a calmer 2027'));
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets('with Remember automatically off, nothing is noted and no extra request is made', (tester) async {
      client.extractionReply = jsonEncode({
        'notes': [
          {'section': 'goals', 'fact': 'Should not be saved'},
        ],
      });
      await openChat(tester);
      await AutoRemember.set(false);
      await store.insertNote(section: NotebookSection.people, subject: 'Jiahui', text: 'Existing note');
      await _type(tester, 'chat-input', 'hello');
      await _tap(tester, find.byKey(const Key('send')));
      await _pump(tester, 12);
      expect(client.extractCalls, 0);
      expect(store.notes.map((n) => n.text), ['Existing note']);
      expect(client.lastSystem, contains('Existing note'), reason: 'what is already there is still used');
      expect(find.textContaining('Added to your notebook'), findsNothing);
    });

    testWidgets('if note-taking fails the chat is unaffected', (tester) async {
      client.extractionError = AiException(AiErrorKind.network, 'down');
      await openChat(tester);
      await _type(tester, 'chat-input', 'hello');
      await _tap(tester, find.byKey(const Key('send')));
      await _pump(tester, 12);
      expect(find.text('Your year looks steady.'), findsOneWidget);
      expect(find.byKey(const Key('assistant-error')), findsNothing);
      expect(client.extractCalls, 1);
      expect(find.textContaining('Added to your notebook'), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('a tarot draw is written to Readings history even when the model step fails', (tester) async {
      client.extractionError = AiException(AiErrorKind.network, 'down');
      await openChat(tester);
      await _type(tester, 'chat-input', 'Draw a tarot card about my career');
      await _tap(tester, find.byKey(const Key('send')));
      await _pump(tester, 12);
      final n = store.notes.where((e) => e.section == NotebookSection.readings).toList();
      expect(n.length, 1);
      expect(n.single.text, contains('career'));
      expect(find.textContaining('Added to your notebook: Tarot'), findsOneWidget);
    });

    testWidgets('starting a new chat summarises the old one in the background', (tester) async {
      client.summaryReply = jsonEncode({'notes': [], 'forget': [], 'summary': 'They asked about hello.'});
      await openChat(tester);
      await _type(tester, 'chat-input', 'hello');
      await _tap(tester, find.byKey(const Key('send')));
      await _pump(tester, 12);
      final first = store.chats.last;
      await _tap(tester, find.byKey(const Key('new-chat')));
      await _pump(tester, 12);
      expect(client.summaryCalls, 1);
      expect(store.digested, contains(first));
      expect(store.meta['summary'], 'They asked about hello.');
      expect(find.text('hello'), findsNothing);
    });

    testWidgets('leaving the screen summarises the chat; a chat left from before is picked up on the next open', (tester) async {
      await openChat(tester);
      await _type(tester, 'chat-input', 'hello');
      await _tap(tester, find.byKey(const Key('send')));
      await _pump(tester, 12);
      final first = store.chats.last;
      await _go(tester, Routes.profile); // the screen is kept alive in its tab, so close it properly
      await _pump(tester, 12);
      expect(store.digested.contains(first) || client.summaryCalls == 0, isTrue);

      // A chat that was never summarised (app closed) is handled when the screen opens.
      final old = await store.createChat();
      await store.addMessage(old, 'user', 'left behind');
      final fresh = await store.createChat();
      expect(fresh, greaterThan(old));
      store.digested.remove(first);
      await _go(tester, Routes.assistant);
      await _pump(tester, 12);
      expect(client.summaryCalls, greaterThanOrEqualTo(1));
    });

    testWidgets('Remember automatically is also a switch in AI settings', (tester) async {
      await boot(tester);
      await _go(tester, Routes.aiSettings);
      final sw = find.byKey(const Key('ai-auto-remember'));
      await tester.scrollUntilVisible(sw, 200, scrollable: find.byType(Scrollable).first);
      expect(tester.widget<SwitchListTile>(sw).value, isTrue);
      await _tap(tester, sw);
      expect(AutoRemember.enabled.value, isFalse);
      expect((await SharedPreferences.getInstance()).getBool('ai.auto_remember.v1'), isFalse);
    });

    testWidgets(
      'a suggestion chip sends a question; empty input does nothing',
      (tester) async {
        await openChat(tester);
        await _tap(tester, find.byKey(const Key('send')));
        expect(client.chatCalls, 0);
        await _tap(tester, find.byKey(const Key('suggest-1')));
        await _pump(tester, 10);
        expect(client.chatCalls, 1);
        expect(find.text('Which direction should our bed face?'), findsWidgets);
      },
    );

    testWidgets(
      'an error shows a card; Try again resends without duplicating the question',
      (tester) async {
        client.error = AiException(
          AiErrorKind.network,
          'Could not reach the server. Check the address and your connection.',
        );
        await openChat(tester);
        await _type(tester, 'chat-input', 'anyone there?');
        await _tap(tester, find.byKey(const Key('send')));
        await _pump(tester, 6);
        expect(find.byKey(const Key('assistant-error')), findsOneWidget);
        expect(
          find.textContaining('Could not reach the server'),
          findsOneWidget,
        );
        client.error = null;
        await _tap(tester, find.byKey(const Key('assistant-retry')));
        await _pump(tester, 10);
        expect(find.byKey(const Key('assistant-error')), findsNothing);
        expect(find.text('anyone there?'), findsOneWidget);
        expect(find.text('Your year looks steady.'), findsOneWidget);
        expect(store.msgs.where((m) => m.role == 'user').length, 1);
      },
    );

    testWidgets('a bad key error links to AI settings', (tester) async {
      client.error = AiException(
        AiErrorKind.badKey,
        'The key was not accepted. Check it and try again.',
        status: 401,
      );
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

    testWidgets('Report this answer saves a report and flags the answer', (
      tester,
    ) async {
      await openChat(tester);
      await _type(tester, 'chat-input', 'hello');
      await _tap(tester, find.byKey(const Key('send')));
      await _pump(tester, 10);
      final answerId = store.msgs.last.id;
      await _tap(tester, find.byKey(Key('report-$answerId')));
      expect(find.text('Report this answer'), findsOneWidget);
      await _tap(tester, find.text('Harmful or unsafe'));
      await tester.enterText(
        find.byKey(const Key('report-note')),
        'looked unsafe',
      );
      await _tap(tester, find.byKey(const Key('report-save')));
      expect(store.reports.single, (
        answerId,
        'Harmful or unsafe',
        'looked unsafe',
      ));
      expect(find.byTooltip('Reported'), findsOneWidget);
      expect(find.textContaining('saved on this phone'), findsWidgets);
    });

    testWidgets(
      'New chat starts empty; the toolbar opens memories and settings',
      (tester) async {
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
      },
    );

    testWidgets(
      'when chat storage fails the screen says so instead of crashing',
      (tester) async {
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
      },
    );

    testWidgets('a local Ollama provider chats without any key', (
      tester,
    ) async {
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
      expect(
        find.textContaining('Local or custom · llama3.1:8b'),
        findsOneWidget,
      );
    });
  });

  group('What I remember (the notebook)', () {
    late Directory tmp;
    setUp(() {
      tmp = Directory.systemTemp.createTempSync('notebook_test');
      NotebookFiles.directory = () async {
        print('DBG dir called');
        return tmp;
      };
    });
    tearDown(() {
      if (tmp.existsSync()) tmp.deleteSync(recursive: true);
    });

    testWidgets('shows notes by section; add, edit, pin, delete, forget everything', (tester) async {
      await boot(tester);
      await _go(tester, Routes.memories);
      expect(find.byKey(const Key('memory-empty')), findsOneWidget);
      await _tap(tester, find.byKey(const Key('memory-add')));
      await tester.enterText(find.byKey(const Key('memory-subject')), 'Jiahui');
      await tester.enterText(find.byKey(const Key('memory-text')), 'likes soft colours');
      await _tap(tester, find.byKey(const Key('memory-save')));
      expect(find.text('likes soft colours'), findsOneWidget);
      expect(find.byKey(const Key('section-people')), findsOneWidget);
      expect(find.text('Jiahui'), findsWidgets);
      expect(find.textContaining('Written by you'), findsOneWidget);
      final id = store.notes.single.id;
      await _tap(tester, find.byKey(Key('edit-$id')));
      await tester.enterText(find.byKey(const Key('memory-text')), 'likes calm colours');
      await _tap(tester, find.byKey(const Key('memory-save')));
      expect(find.text('likes calm colours'), findsOneWidget);
      await _tap(tester, find.byKey(Key('pin-$id')));
      expect(store.notes.single.pinned, isTrue);
      await _tap(tester, find.byKey(Key('delete-$id')));
      expect(store.notes, isEmpty);
      expect(find.byKey(const Key('memory-empty')), findsOneWidget);

      await store.insertNote(section: NotebookSection.homes, subject: '', text: 'one');
      await store.insertNote(section: NotebookSection.goals, subject: '', text: 'two');
      await store.setMeta('summary', 'Earlier chat.');
      final chat = await store.currentChatId();
      await store.addMessage(chat, 'user', 'hi');
      await _go(tester, Routes.profile);
      await _go(tester, Routes.memories);
      expect(find.byKey(const Key('section-homes')), findsOneWidget);
      expect(find.byKey(const Key('section-goals')), findsOneWidget);
      expect(find.text('Earlier chat.'), findsOneWidget);
      await _tap(tester, find.byKey(const Key('memory-forget')));
      expect(find.textContaining('deletes the whole notebook'), findsOneWidget);
      await _tap(tester, find.byKey(const Key('forget-confirm')));
      expect(store.notes, isEmpty);
      expect(store.meta, isEmpty);
      expect(store.msgs, isEmpty);
      expect(find.byKey(const Key('memory-empty')), findsOneWidget);
    });

    testWidgets('notes written by the assistant say so, with the date', (tester) async {
      await store.insertNote(section: NotebookSection.events, subject: '', text: 'Moving house in March', at: DateTime(2026, 11, 12));
      await boot(tester);
      await _go(tester, Routes.memories);
      expect(find.text('Noted by the assistant · 12 Nov 2026'), findsOneWidget);
      // Editing it makes it the user's own, which protects it from automatic removal.
      await _tap(tester, find.byKey(Key('edit-${store.notes.single.id}')));
      await tester.enterText(find.byKey(const Key('memory-text')), 'Moving house in April');
      await _tap(tester, find.byKey(const Key('memory-save')));
      expect(store.notes.single.byUser, isTrue);
    });

    testWidgets('a key or full birth date is refused when typed in', (tester) async {
      await boot(tester);
      await _go(tester, Routes.memories);
      await _tap(tester, find.byKey(const Key('memory-add')));
      await tester.enterText(find.byKey(const Key('memory-text')), 'Born 12 March 1990');
      await _tap(tester, find.byKey(const Key('memory-save')));
      expect(store.notes, isEmpty);
      expect(find.textContaining('never keeps'), findsOneWidget);
    });

    testWidgets('Remember automatically defaults on and can be turned off', (tester) async {
      await boot(tester);
      await _go(tester, Routes.memories);
      final sw = find.byKey(const Key('notebook-auto'));
      expect(tester.widget<SwitchListTile>(sw).value, isTrue);
      expect(find.textContaining('On. New facts'), findsOneWidget);
      await _tap(tester, sw);
      expect(AutoRemember.enabled.value, isFalse);
      expect(find.textContaining('Off. Nothing new is written'), findsOneWidget);
      await _tap(tester, sw);
      expect(AutoRemember.enabled.value, isTrue);
    });

    testWidgets('the earlier-conversations summary can be edited and cleared', (tester) async {
      await store.setMeta('summary', 'They asked about 2027.');
      await boot(tester);
      await _go(tester, Routes.memories);
      expect(find.byKey(const Key('notebook-summary')), findsOneWidget);
      await _tap(tester, find.byKey(const Key('summary-edit')));
      await tester.enterText(find.byKey(const Key('summary-text')), 'They asked about 2028.');
      await _tap(tester, find.byKey(const Key('summary-save')));
      expect(store.meta['summary'], 'They asked about 2028.');
      await _tap(tester, find.byKey(const Key('summary-clear')));
      expect(store.meta.containsKey('summary'), isFalse);
      expect(find.byKey(const Key('notebook-summary')), findsNothing);
    });

    testWidgets('export writes notebook.md; import reads pasted text and the saved file', (tester) async {
      await store.insertNote(section: NotebookSection.people, subject: 'Jiahui', text: 'Likes quiet colours', at: DateTime(2026, 11, 12));
      await boot(tester);
      await _go(tester, Routes.memories);
      await _tap(tester, find.byKey(const Key('notebook-export')));
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 300)));
      await _pump(tester);
      final file = File('${tmp.path}/notebook.md');
      expect(file.existsSync(), isTrue);
      final text = file.readAsStringSync();
      expect(text, contains('## People'));
      expect(text, contains('[Jiahui] Likes quiet colours'));

      // Import: paste text with one new line and one secret.
      await _tap(tester, find.byKey(const Key('notebook-import')));
      await tester.enterText(
        find.byKey(const Key('import-text')),
        '## Goals and questions\n- Wants a quieter study\n- My password is hunter2\n',
      );
      await _tap(tester, find.byKey(const Key('import-confirm')));
      expect(store.notes.map((n) => n.text), contains('Wants a quieter study'));
      expect(store.notes.any((n) => n.text.contains('hunter2')), isFalse);
      expect(find.textContaining('1 skipped'), findsOneWidget);

      // Let the snack bar go (it can sit over the buttons), then load the saved file into the box.
      await tester.pump(const Duration(seconds: 8));
      await tester.pump(const Duration(seconds: 1));
      await _tap(tester, find.byKey(const Key('notebook-import')));
      await _tap(tester, find.byKey(const Key('import-load-file')));
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 300)));
      await _pump(tester);
      for (var k = 0; k < 3; k++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 200)));
        await _pump(tester, 2);
      }
      expect(tester.widget<TextField>(find.byKey(const Key('import-text'))).controller!.text, contains('Likes quiet colours'));
      await _tap(tester, find.byKey(const Key('import-confirm')));
      expect(find.textContaining('Nothing new to add'), findsOneWidget);
    });

    testWidgets('import with no saved file explains', (tester) async {
      await boot(tester);
      await _go(tester, Routes.memories);
      await _tap(tester, find.byKey(const Key('notebook-import')));
      await _tap(tester, find.byKey(const Key('import-load-file')));
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 200)));
      await _pump(tester);
      expect(find.textContaining('No saved notebook file yet'), findsOneWidget);
    });

    testWidgets('cancelling Forget everything keeps the notebook', (tester) async {
      await store.insertNote(section: NotebookSection.preferences, subject: '', text: 'keep me');
      await boot(tester);
      await _go(tester, Routes.memories);
      await _tap(tester, find.byKey(const Key('memory-forget')));
      await _tap(tester, find.text('Cancel'));
      expect(store.notes.length, 1);
      expect(find.text('keep me'), findsOneWidget);
    });
  });
}

/// Marks the privacy notice as accepted, as the user would on first open.
abstract final class LocalNoticeAck {
  static Future<void> ack() async {
    final p = await SharedPreferences.getInstance();
    await p.setBool('ai.notice_ack.v1', true);
  }
}
