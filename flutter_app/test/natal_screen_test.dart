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
}
