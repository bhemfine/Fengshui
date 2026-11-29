/// Device / emulator test for the tarot shuffle.
///
/// Run on a phone or Android emulator with:
///   flutter test integration_test/tarot_shuffle_test.dart
/// These same cases also run as widget tests in test/tarot_shuffle_robust_test.dart
/// (this machine has no Android emulator image).
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:inkstone/data/tarot_catalog.dart';
import 'package:inkstone/motion/motion.dart';
import 'package:inkstone/screens/tarot_screen.dart';
import 'package:inkstone/theme/app_theme.dart';
import 'package:inkstone/widgets/gold_button.dart';
import 'package:inkstone/widgets/tarot_deck.dart';
import 'package:integration_test/integration_test.dart';

Widget _screen(
  TarotCatalog cat, {
  bool disableAnimations = false,
  bool tickers = true,
}) {
  final theme = buildInkTheme();
  return MaterialApp.router(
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
  );
}

Future<void> _open(
  WidgetTester tester,
  TarotCatalog cat, {
  bool disableAnimations = false,
  bool tickers = true,
}) async {
  await tester.pumpWidget(
    _screen(cat, disableAnimations: disableAnimations, tickers: tickers),
  );
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 200));
}

Future<void> _pumpUntilPick(WidgetTester tester) async {
  await tester.pump();
  await tester.pump();
  await tester.pump(Motion.tarotShuffle + const Duration(milliseconds: 700));
  await tester.pump(Motion.tarotSettle + const Duration(milliseconds: 250));
}

Future<void> _pick(WidgetTester tester, int i) async {
  await tester.tap(find.byKey(Key('tarot-pick-$i')));
  await tester.pump();
  await tester.pump(Motion.tarotFlip + const Duration(milliseconds: 450));
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  GoogleFonts.config.allowRuntimeFetching = false;

  late TarotCatalog cat;

  setUpAll(() async {
    cat = await TarotCatalog.load();
  });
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

  testWidgets('shuffle reaches a pick when animation duration is zero', (
    tester,
  ) async {
    TarotDeck.debugDuration = Duration.zero;
    await _open(tester, cat);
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
  });
}
