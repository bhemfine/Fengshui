import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:inkstone/data/tarot_catalog.dart';
import 'package:inkstone/data/tarot_reading.dart';
import 'package:inkstone/motion/motion.dart';
import 'package:inkstone/screens/tarot_screen.dart';
import 'package:inkstone/theme/app_theme.dart';
import 'package:inkstone/widgets/gold_button.dart';
import 'package:inkstone/widgets/tarot_deck.dart';

Map<String, Object?> _j(String rel) =>
    jsonDecode(File(rel).readAsStringSync()) as Map<String, Object?>;

TarotCatalog _catalog() => TarotCatalog.parse(
  readings: _j('assets/content/tarot/readings.json'),
  classifier: _j('assets/content/tarot/classifier.json'),
  spreads: _j('assets/content/tarot/spreads.json'),
);

Widget _screen(
  TarotCatalog cat, {
  bool disableAnimations = false,
  bool tickers = true,
}) {
  final theme = buildInkTheme();
  return MediaQuery(
    data: MediaQueryData(
      size: const Size(412, 915),
      disableAnimations: disableAnimations,
    ),
    child: TickerMode(
      enabled: tickers,
      child: MaterialApp.router(
        theme: theme,
        darkTheme: theme,
        themeMode: ThemeMode.dark,
        routerConfig: GoRouter(
          initialLocation: '/tarot',
          routes: [
            GoRoute(
              path: '/tarot',
              builder: (context, __) {
                final mq = MediaQuery.of(context);
                return MediaQuery(
                  data: mq.copyWith(disableAnimations: disableAnimations),
                  child: TickerMode(
                    enabled: tickers,
                    child: TarotScreen(catalog: cat),
                  ),
                );
              },
            ),
            GoRoute(path: '/readings', builder: (_, __) => const SizedBox()),
          ],
        ),
      ),
    ),
  );
}

Future<void> _open(
  WidgetTester tester,
  TarotCatalog cat, {
  bool disableAnimations = false,
  bool tickers = true,
}) async {
  tester.view.physicalSize = const Size(412, 915);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    _screen(cat, disableAnimations: disableAnimations, tickers: tickers),
  );
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 200));
}

Future<void> _pumpUntilPick(WidgetTester tester) async {
  await tester.pump();
  await tester.pump();
  // Cover both the reduced-motion 80 ms path and the hard shuffle timeout.
  await tester.pump(Motion.tarotShuffle + const Duration(milliseconds: 700));
  await tester.pump(Motion.tarotSettle + const Duration(milliseconds: 250));
}

Future<void> _pick(WidgetTester tester, int i) async {
  await tester.tap(find.byKey(Key('tarot-pick-$i')));
  await tester.pump();
  await tester.pump(Motion.tarotFlip + const Duration(milliseconds: 50));
  // Flip fallback is flip + 400 ms if the animation never finishes.
  await tester.pump(const Duration(milliseconds: 450));
}

void main() {
  GoogleFonts.config.allowRuntimeFetching = false;
  late TarotCatalog cat;

  setUpAll(() => cat = _catalog());
  tearDown(() => TarotDeck.debugDuration = null);

  testWidgets('shuffle reaches a pick with disableAnimations true', (
    tester,
  ) async {
    await _open(tester, cat, disableAnimations: true);
    expect(find.text('Shuffle'), findsOneWidget);
    await tester.tap(find.text('Shuffle'));
    await tester.pump();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 120));
    expect(find.text('Shuffling…'), findsNothing);
    expect(find.text('Pick one card'), findsOneWidget);
    await _pick(tester, 3);
    expect(find.byKey(const Key('tarot-reading-sheet')), findsOneWidget);
  });

  testWidgets(
    'shuffle reaches a pick when tickers are muted (animation scale off)',
    (tester) async {
      await _open(tester, cat, tickers: false);
      await tester.tap(find.text('Shuffle'));
      await _pumpUntilPick(tester);
      expect(find.text('Shuffling…'), findsNothing);
      expect(find.text('Pick one card'), findsOneWidget);
      final shuffle = tester.widget<MidnightButton>(
        find.widgetWithText(MidnightButton, 'Shuffle'),
      );
      expect(shuffle.onPressed, isNotNull);
      await _pick(tester, 3);
      expect(find.byKey(const Key('tarot-reading-sheet')), findsOneWidget);
    },
  );

  testWidgets('shuffle reaches a pick when animation duration is zero', (
    tester,
  ) async {
    TarotDeck.debugDuration = Duration.zero;
    await _open(tester, cat);
    await tester.tap(find.text('Shuffle'));
    await _pumpUntilPick(tester);
    expect(find.text('Shuffling…'), findsNothing);
    expect(find.text('Pick one card'), findsOneWidget);
    await _pick(tester, 3);
    expect(find.byKey(const Key('tarot-reading-sheet')), findsOneWidget);
  });

  testWidgets(
    'forceToArc recovers after the deck State is remounted mid-shuffle',
    (tester) async {
      final ctrl = TarotDeckController();
      TarotPhase? last;
      var deckKey = UniqueKey();
      final draw = TarotDrawn(card: cat.cards.first, reversed: false);

      Widget app() {
        final theme = buildInkTheme();
        return MaterialApp(
          theme: theme,
          home: Scaffold(
            backgroundColor: Colors.black,
            body: Center(
              child: TarotDeck(
                key: deckKey,
                controller: ctrl,
                height: 280,
                onPhaseChanged: (p) => last = p,
              ),
            ),
          ),
        );
      }

      tester.view.physicalSize = const Size(412, 915);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(app());
      await tester.pump();
      ctrl.prepare([draw]);
      ctrl.shuffle();
      await tester.pump();
      expect(ctrl.phase, TarotPhase.shuffling);

      // New State starts at idle — this is the v8 hole: _goToArc used to
      // no-op unless phase was still shuffling, so the parent timeout
      // could not recover.
      deckKey = UniqueKey();
      await tester.pumpWidget(app());
      await tester.pump(); // allow _attach to run its post-frame callback
      ctrl.forceToArc();
      await tester.pump();
      await tester.pump(Motion.tarotSettle + const Duration(milliseconds: 250));
      expect(ctrl.phase, TarotPhase.arc);
      expect(last, TarotPhase.arc);
      // All seven backs are in the tree and ready to pick. (Tapping is
      // covered on TarotScreen; Transform.translate makes getCenter miss
      // the painted card in this bare-deck harness.)
      for (var i = 0; i < 7; i++) {
        expect(find.byKey(Key('tarot-pick-$i')), findsOneWidget);
      }
    },
  );
}
