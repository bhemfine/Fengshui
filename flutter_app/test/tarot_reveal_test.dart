import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:inkstone/data/tarot_catalog.dart';
import 'package:inkstone/data/tarot_reading.dart';
import 'package:inkstone/theme/app_theme.dart';
import 'package:inkstone/widgets/tarot_deck.dart';
import 'package:inkstone/widgets/tarot_reveal.dart';

Map<String, Object?> _j(String f) => jsonDecode(File(f).readAsStringSync()) as Map<String, Object?>;

void main() {
  final catalog = TarotCatalog.parse(
    readings: _j('assets/content/tarot/readings.json'),
    classifier: _j('assets/content/tarot/classifier.json'),
    spreads: _j('assets/content/tarot/spreads.json'),
  );
  final cards = [
    (TarotDrawn(card: catalog.cards[0], reversed: false), 'Past'),
    (TarotDrawn(card: catalog.cards[1], reversed: true), 'Present'),
    (TarotDrawn(card: catalog.cards[2], reversed: false), 'Future'),
  ];

  Widget host({bool reduced = false}) => MaterialApp(
    theme: buildInkTheme(),
    home: MediaQuery(
      data: MediaQueryData(disableAnimations: reduced, size: const Size(412, 915)),
      child: Scaffold(body: Center(child: TarotReveal(cards: cards))),
    ),
  );

  testWidgets('shuffles, then turns the cards over one by one', (tester) async {
    await tester.pumpWidget(host());
    expect(find.byType(TarotCardBack), findsNWidgets(3));
    expect(find.byType(TarotCardFront), findsNothing);
    await tester.pump(const Duration(milliseconds: 1500));
    expect(find.byType(TarotCardFront), findsWidgets, reason: 'the first cards are face up');
    expect(find.byType(TarotCardBack), findsWidgets, reason: 'the last is still turning');
    await tester.pump(const Duration(seconds: 3));
    expect(find.byType(TarotCardFront), findsNWidgets(3));
    expect(find.bySemanticsLabel(RegExp('Cards drawn: Past, ${catalog.cards[0].name}')), findsOneWidget);
    await tester.tap(find.byKey(const Key('reveal-card-1')));
    await tester.pump();
    expect(find.textContaining('Present: ${catalog.cards[1].name} (reversed)'), findsOneWidget);
  });

  testWidgets('with reduced motion the cards are face up at once', (tester) async {
    await tester.pumpWidget(host(reduced: true));
    await tester.pump();
    expect(find.byType(TarotCardFront), findsNWidgets(3));
  });
}
