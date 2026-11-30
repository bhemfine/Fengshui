import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:inkstone/data/household.dart';
import 'package:inkstone/data/notifications.dart';
import 'package:inkstone/screens/good_dates_screen.dart';
import 'package:inkstone/theme/app_theme.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    resetHouseholdDefaults();
  });

  testWidgets('lists good days for the couple, best first, and changes with the activity', (tester) async {
    tester.view.physicalSize = const Size(412, 2400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(theme: buildInkTheme(), home: GoodDatesScreen(now: DateTime(2027, 2, 20))));
    await tester.pump();
    expect(find.text('Find a good date'), findsOneWidget);
    expect(find.byKey(const Key('gd-0')), findsOneWidget);
    expect(find.textContaining('No clash with Boon Eng and Jiahui'), findsWidgets);
    await tester.tap(find.text('Wedding'));
    await tester.pump();
    expect(find.byKey(const Key('gd-0')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  test('clash-day and solar-term alerts: dates in the next 60 days, generic text', () {
    final now = DateTime(2027, 1, 10, 9);
    final n = AlertNotifications.plan(clash: true, terms: true, now: now, hour: 8, minute: 0);
    final clash = n.where((x) => x.title == 'Clash day').toList();
    final terms = n.where((x) => x.title.startsWith('Solar term')).toList();
    expect(clash.length, inInclusiveRange(4, 6), reason: "a branch comes round every 12 days");
    expect(terms.length, 4, reason: 'Xiao Han passed; Da Han, Li Chun, Yu Shui, Jing Zhe come within 60 days');
    expect(terms.any((t) => t.title.contains('Li Chun')), isTrue);
    for (final x in n) {
      expect(x.at.isAfter(now), isTrue);
      expect(x.at.isBefore(now.add(const Duration(days: 61))), isTrue);
      expect(x.body, isNot(contains('Boon Eng')));
      expect(x.at.hour, 8);
    }
    expect(n.map((x) => x.id).toSet().length, n.length, reason: 'unique ids');
    expect(AlertNotifications.plan(clash: false, terms: false, now: now, hour: 8, minute: 0), isEmpty);
  });
}
