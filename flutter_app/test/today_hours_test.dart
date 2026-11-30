import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:inkstone/data/content_repo.dart';
import 'package:inkstone/data/household.dart';
import 'package:inkstone/screens/today_screen.dart';
import 'package:inkstone/theme/app_theme.dart';
import 'package:inkstone_engine/inkstone_engine.dart' as eng;

void main() {
  setUp(resetHouseholdDefaults);

  Future<void> pumpToday(WidgetTester tester, DateTime now, {Size size = const Size(412, 2600), double text = 1}) async {
    Map<String, Object?> j(String f) => jsonDecode(File(f).readAsStringSync()) as Map<String, Object?>;
    ContentRepo.setForTest(AppContent.fromJson(
      forecast: j('assets/content/forecast_templates.json'),
      crystals: j('assets/content/crystals.json'),
      rituals: j('assets/content/rituals.json'),
    ));
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1.0;
    tester.platformDispatcher.textScaleFactorTestValue = text;
    addTearDown(tester.view.reset);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await tester.pumpWidget(MaterialApp(theme: buildInkTheme(), home: TodayScreen(now: now)));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 600));
  }

  testWidgets('the hours card explains itself and says now and the next good hour', (tester) async {
    final now = DateTime(2026, 12, 1, 15, 20); // 3-5pm is the Monkey (Shen) hour
    await pumpToday(tester, now);
    expect(find.text('Good hours today'), findsOneWidget);
    expect(find.text('Double hours'), findsNothing);
    expect(find.textContaining('12 two-hour periods'), findsOneWidget);
    final line = tester.widget<Text>(find.byKey(const Key('today-hours-now'))).data!;
    expect(line, startsWith('Now: 3–5pm (Monkey)'));
    final alm = eng.computeAlmanac(DateTime(2026, 12, 1));
    final good = alm.luckyHourBranches.map((b) => b.animal).toSet();
    if (line.contains('Next good:')) {
      final animal = RegExp(r'Next good: .* \((\w+)\)').firstMatch(line)!.group(1);
      expect(good, contains(animal));
    }
  });

  testWidgets('tapping an hour explains why it is good or not', (tester) async {
    await pumpToday(tester, DateTime(2026, 12, 1, 9));
    // 9am is the Snake (Si) hour, index 5, scrolled into view.
    await tester.ensureVisible(find.byKey(const Key('hour-5')));
    await tester.tap(find.byKey(const Key('hour-5')));
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.byKey(const Key('hour-why')), findsOneWidget);
    expect(find.textContaining('9–11am'), findsWidgets);
    expect(find.text('This is the hour now.'), findsOneWidget);
  });

  testWidgets('fits a small phone with large text', (tester) async {
    await pumpToday(tester, DateTime(2026, 12, 1, 9), size: const Size(360, 2600), text: 2.0);
    expect(tester.takeException(), isNull);
  });
}
