import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:inkstone/app.dart';
import 'package:inkstone/data/household.dart';
import 'package:inkstone/data/natal_data.dart';
import 'package:inkstone/data/onboarding.dart';
import 'package:inkstone/router.dart';
import 'package:inkstone_engine/inkstone_engine.dart' as eng;
import 'package:shared_preferences/shared_preferences.dart';

NatalData _data() => NatalData(
  tables: eng.NatalTables.parse(ByteData.sublistView(File('assets/natal/positions.bin').readAsBytesSync())),
  cities: NatalData.parseCities(jsonDecode(File('assets/natal/cities.json').readAsStringSync()) as Map<String, Object?>),
  texts: jsonDecode(File('assets/content/natal_readings.json').readAsStringSync()) as Map<String, Object?>,
);

Future<void> _settle(WidgetTester tester) async {
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 400));
}

void main() {
  final d = _data();
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    resetHouseholdDefaults();
    NatalData.setForTest(d);
    await markOnboardingComplete();
  });

  test('birthplace search finds Singapore and Malaysian towns first by name', () {
    expect(d.search('singa').first.name, 'Singapore');
    expect(d.search('Johor').first.country, 'Malaysia');
    expect(d.search('ipoh').single.name, 'Ipoh');
    expect(d.cities.length, greaterThan(5000));
  });

  test('birth time to UTC uses the clock of the day: Singapore before 1982, Hong Kong summer time', () {
    const sg = singaporePlace;
    expect(birthToUtc(DateTime(1975, 6, 1, 12), sg), DateTime.utc(1975, 6, 1, 4, 30));
    expect(birthToUtc(DateTime(1990, 6, 1, 12), sg), DateTime.utc(1990, 6, 1, 4));
    final hk = d.search('Hong Kong').first;
    // Hong Kong used summer time (UTC+9) in 1975.
    expect(birthToUtc(DateTime(1975, 7, 1, 12), hk), DateTime.utc(1975, 7, 1, 3));
    expect(birthToUtc(DateTime(1990, 7, 1, 12), hk), DateTime.utc(1990, 7, 1, 4));
  });

  test('with time and place there are houses and a rising sign; without, there are not', () {
    final boon = defaultMainUser.copyWith(timeKnown: true, birth: DateTime(1990, 6, 26, 9, 30), birthPlace: singaporePlace);
    final full = natalFor(boon, d);
    expect(full.chart.ascendant, isNotNull);
    expect(eng.zodiacSigns[full.chart.of(eng.NatalBody.sun).sign], 'Cancer');
    final parts = composeNatalReading(full, d.texts);
    expect(parts.map((p) => p.title), contains(startsWith('Rising sign')));
    final none = natalFor(defaultMainUser, d);
    expect(none.chart.ascendant, isNull);
    expect(none.usedDefaultPlace, isTrue);
    expect(composeNatalReading(none, d.texts).map((p) => p.title), isNot(contains(startsWith('Rising'))));
  });

  testWidgets('the screen shows the wheel and reading; setting a birthplace is saved', (tester) async {
    // Created inside the test so the future belongs to its fake clock.
    NatalData.setForTest(d);
    tester.view.physicalSize = const Size(412, 915);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    appRouter.go(Routes.today);
    await tester.pumpWidget(const InkstoneApp());
    await _settle(tester);
    appRouter.push(Routes.natal);
    await _settle(tester);
    expect(find.text('Natal chart'), findsWidgets);
    expect(find.textContaining('birthplace not set'), findsOneWidget);
    await tester.tap(find.byKey(const Key('natal-place')));
    await _settle(tester);
    await tester.enterText(find.byKey(const Key('natal-place-search')), 'Ipoh');
    await _settle(tester);
    await tester.tap(find.byKey(const Key('natal-city-0')));
    await _settle(tester);
    expect(household.value.first.birthPlace!.name, 'Ipoh');
    expect(find.textContaining('Ipoh, Malaysia'), findsOneWidget);
    await tester.scrollUntilVisible(find.byKey(const Key('natal-reading')), 300, scrollable: find.byType(Scrollable).first);
    expect(find.textContaining('Sun in Cancer'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  test('summary: the big three in a sentence each, style, and the strongest links', () {
    final boon = defaultMainUser.copyWith(timeKnown: true, birth: DateTime(1990, 6, 26, 9, 30), birthPlace: singaporePlace);
    final n = natalFor(boon, d);
    final s = composeNatalSummary(n, d.texts);
    expect(s.bigThree.map((p) => p.title), [startsWith('Sun in Cancer'), startsWith('Moon in'), startsWith('Rising sign')]);
    for (final p in s.bigThree) {
      expect('.'.allMatches(p.text).length, lessThanOrEqualTo(1), reason: 'one sentence');
    }
    expect(s.balance, startsWith('Lots of'));
    expect(s.mode, startsWith('Mostly'));
    expect(s.aspects.length, lessThanOrEqualTo(3));
    final b = natalBalance(n.chart);
    expect(b.elements.values.reduce((a, x) => a + x), 10);
    expect(b.modes.values.reduce((a, x) => a + x), 10);
  });

  test('full details: sections for planets, elements, houses, aspects and the glossary', () {
    final boon = defaultMainUser.copyWith(timeKnown: true, birth: DateTime(1990, 6, 26, 9, 30), birthPlace: singaporePlace);
    final full = composeNatalFull(natalFor(boon, d), d.texts);
    expect(full.map((s) => s.heading), ['Your big three', 'Planets', 'Element balance', 'Houses', 'Aspects', 'Words used here']);
    expect(full[1].parts, hasLength(8));
    expect(full[3].parts, hasLength(12));
    expect(full.last.parts.map((p) => p.title), containsAll(['Rising sign', 'House', 'Aspect', 'Retrograde']));
    // Without a birth time there is no houses section.
    expect(composeNatalFull(natalFor(defaultMainUser, d), d.texts).map((s) => s.heading), isNot(contains('Houses')));
  });

  testWidgets('Summary first; Full details on request', (tester) async {
    NatalData.setForTest(d);
    household.value = [defaultMainUser.copyWith(timeKnown: true, birth: DateTime(1990, 6, 26, 9, 30), birthPlace: singaporePlace), defaultPartner];
    tester.view.physicalSize = const Size(412, 915);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    appRouter.go(Routes.today);
    await tester.pumpWidget(const InkstoneApp());
    await _settle(tester);
    appRouter.push(Routes.natal);
    await _settle(tester);
    final list = find.byType(Scrollable).first;
    await tester.scrollUntilVisible(find.text('Your big three'), 300, scrollable: list);
    expect(find.text('Your style'), findsNothing, reason: 'below');
    await tester.scrollUntilVisible(find.byKey(const Key('natal-to-full')), 300, scrollable: list);
    await tester.tap(find.byKey(const Key('natal-to-full')));
    await _settle(tester);
    await tester.scrollUntilVisible(find.text('Words used here'), 400, scrollable: list);
    expect(find.text('Words used here'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
