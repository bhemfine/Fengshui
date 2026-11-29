// Read my home: the guided path from the Home tab to one saved reading.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:inkstone/app.dart';
import 'package:inkstone/data/current_home.dart';
import 'package:inkstone/data/house_records.dart';
import 'package:inkstone/data/household.dart';
import 'package:inkstone/data/onboarding.dart';
import 'package:inkstone/data/quick_check.dart';
import 'package:inkstone/router.dart';
import 'package:inkstone/screens/map_bearing_screen.dart';
import 'package:inkstone_engine/inkstone_engine.dart';
import 'package:shared_preferences/shared_preferences.dart';

Future<void> _settle(WidgetTester tester) async {
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 400));
}

Future<void> _tap(WidgetTester tester, Finder f) async {
  // Lazy lists only build what is on screen: scroll until it exists.
  for (var i = 0; i < 30 && f.evaluate().isEmpty; i++) {
    await tester.drag(find.byType(Scrollable).first, const Offset(0, -300));
    await tester.pump();
  }
  await tester.ensureVisible(f);
  await tester.pump();
  await tester.tap(f);
  await _settle(tester);
}

Future<void> _boot(WidgetTester tester, {Size size = const Size(412, 915)}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  appRouter.go(Routes.today);
  await tester.pumpWidget(const InkstoneApp());
  await _settle(tester);
}

void main() {
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    resetHouseRecords();
    resetHouseholdDefaults();
    currentHome.value = exampleHome;
    await markOnboardingComplete();
    MapBearingScreen.tilesEnabled = false;
  });

  tearDown(() {
    resetHouseRecords();
    currentHome.value = exampleHome;
  });

  testWidgets('Home tab opens on the hub with one way in, not the floor-plan form', (tester) async {
    await _boot(tester);
    appRouter.go(Routes.homeHub);
    await _settle(tester);
    expect(find.byKey(const Key('hub-empty')), findsOneWidget);
    expect(find.byKey(const Key('hub-read')), findsOneWidget);
    expect(find.text('Add your floor plan'), findsNothing);
  });

  testWidgets('four steps to one saved reading; drafts are saved silently on the way', (tester) async {
    await _boot(tester);
    appRouter.go(Routes.homeHub);
    await _settle(tester);
    await _tap(tester, find.byKey(const Key('hub-read')));
    expect(find.text('Step 1 of 4'), findsOneWidget);

    // Next with nothing filled says what is missing, next to the fields.
    await _tap(tester, find.byKey(const Key('rh-next')));
    expect(find.text('Choose the type of home.'), findsOneWidget);
    expect(find.textContaining('Type the year it was completed'), findsOneWidget);
    expect(find.text('Step 1 of 4'), findsOneWidget);

    await _tap(tester, find.text('Condo'));
    await tester.enterText(find.byKey(const Key('rh-year')), '2016');
    await _settle(tester);
    await _tap(tester, find.byKey(const Key('rh-next')));
    expect(find.text('Step 2 of 4'), findsOneWidget);
    // Saved without a name dialog.
    expect(houseRecords.value.single.isDraft, isTrue);
    expect(houseRecords.value.single.draft!.type, PropertyType.condo);

    // Who lives here: both of the household are ticked; untick the partner.
    expect(find.byKey(const Key('rh-person-0')), findsOneWidget);
    expect(find.byKey(const Key('rh-person-1')), findsOneWidget);
    await _tap(tester, find.text(partner.name));
    await _tap(tester, find.text('Buying'));
    await _tap(tester, find.byKey(const Key('rh-next')));
    expect(find.text('Step 3 of 4'), findsOneWidget);

    // Facing is required.
    await _tap(tester, find.byKey(const Key('rh-next')));
    expect(find.text('Set which way the main door faces.'), findsOneWidget);
    await _tap(tester, find.text('SE').first);
    expect(find.textContaining('135°'), findsOneWidget);
    await _tap(tester, find.byKey(const Key('rh-next')));
    expect(find.text('Step 4 of 4'), findsOneWidget);
    expect(houseRecords.value.single.draft!.facings[FacingMethod.mainDoor], 135);

    // The plan is optional.
    await _tap(tester, find.byKey(const Key('rh-skip')));
    // Clearing the previous home's plan photo is real file I/O.
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 200)));
    await _settle(tester);
    expect(find.text('Your home reading'), findsOneWidget);
    expect(find.text('Saved on this phone'), findsOneWidget);
    expect(find.textContaining('Buying'), findsOneWidget);

    // One record: the draft became the result, and it is the current home.
    expect(houseRecords.value, hasLength(1));
    final r = houseRecords.value.single;
    expect(r.isDraft, isFalse);
    expect(r.quickCheck!.people.map((p) => p.name), [mainUser.name]);
    expect(r.quickCheck!.tenure, Tenure.buying);
    expect(currentHome.value.example, isFalse);
    expect(currentHome.value.facingDegrees, 135);
    expect(currentHome.value.period, 8);

    await _tap(tester, find.byKey(const Key('hr-done')));
    expect(find.byKey(const Key('hub-current')), findsOneWidget);
    expect(find.byKey(Key('hub-result-${r.id}')), findsOneWidget);
  });

  testWidgets('back on a step goes to the previous step, not out of the flow', (tester) async {
    await _boot(tester);
    appRouter.push(Routes.readHome);
    await _settle(tester);
    await _tap(tester, find.text('HDB'));
    await tester.enterText(find.byKey(const Key('rh-year')), '2012');
    await _settle(tester);
    await _tap(tester, find.byKey(const Key('rh-next')));
    expect(find.text('Step 2 of 4'), findsOneWidget);
    await tester.binding.handlePopRoute();
    await _settle(tester);
    expect(find.text('Step 1 of 4'), findsOneWidget);
    expect(tester.widget<TextField>(find.byKey(const Key('rh-year'))).controller!.text, '2012');
  });

  testWidgets('a period-change year asks about Li Chun; an unfinished draft can be continued', (tester) async {
    await _boot(tester);
    appRouter.push(Routes.readHome);
    await _settle(tester);
    await _tap(tester, find.text('HDB'));
    await tester.enterText(find.byKey(const Key('rh-year')), '2024');
    await _settle(tester);
    expect(find.textContaining('Completed before 4 February 2024'), findsOneWidget);
    await _tap(tester, find.text('Before'));
    await _tap(tester, find.byKey(const Key('rh-next')));
    // Close: the draft stays.
    await _tap(tester, find.bySemanticsLabel(RegExp('Close')));
    final d = houseRecords.value.single;
    expect(d.isDraft, isTrue);
    expect(d.draft!.beforeLiChun, isTrue);
    expect(find.byKey(Key('hub-draft-${d.id}')), findsOneWidget);
    expect(find.text('Continue at step 2 of 4'), findsOneWidget);
    await _tap(tester, find.byKey(Key('hub-draft-${d.id}')));
    expect(find.text('Step 2 of 4'), findsOneWidget);
  });

  testWidgets('the wizard fits a small phone with large text', (tester) async {
    tester.platformDispatcher.textScaleFactorTestValue = 2.0;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await _boot(tester, size: const Size(360, 740));
    appRouter.push(Routes.readHome);
    await _settle(tester);
    await _tap(tester, find.text('Landed'));
    await tester.enterText(find.byKey(const Key('rh-year')), '1998');
    await _settle(tester);
    for (var i = 0; i < 2; i++) {
      await _tap(tester, find.byKey(const Key('rh-next')));
    }
    expect(find.text('Step 3 of 4'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('changing who lives here replaces the saved reading instead of adding one', (tester) async {
    final q = QuickCheckInput(
      type: PropertyType.hdb,
      completionYear: 2012,
      method: FacingMethod.mainDoor,
      facings: const {FacingMethod.mainDoor: 142},
      people: [mainUser, partner],
    );
    final home = currentHomeFromQuickCheck(q);
    await setCurrentHome(home);
    final r = await saveHouseResult(name: 'Our flat', home: home, quickCheck: q);
    await _boot(tester);
    appRouter.go(Routes.homeHub);
    await _settle(tester);
    expect(find.text('Our flat'), findsWidgets);
    await _tap(tester, find.byKey(Key('hub-result-${r.id}')));
    expect(find.text('Your home reading'), findsOneWidget);
    await _tap(tester, find.byKey(const Key('hr-people')));
    expect(find.text('Step 2 of 4'), findsOneWidget);
    await _tap(tester, find.text(partner.name)); // untick
    for (var i = 0; i < 2; i++) {
      await _tap(tester, find.byKey(const Key('rh-next')));
    }
    expect(find.text('Step 4 of 4'), findsOneWidget);
    await _tap(tester, find.byKey(const Key('rh-skip')));
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 200)));
    await _settle(tester);
    final results = houseRecords.value.where((x) => !x.isDraft).toList();
    expect(houseRecords.value, hasLength(1));
    expect(results.single.name, 'Our flat');
    expect(results.single.quickCheck!.people.map((p) => p.name), [mainUser.name]);
  });

  testWidgets('closing before typing anything leaves no empty draft', (tester) async {
    await _boot(tester);
    appRouter.go(Routes.homeHub);
    await _settle(tester);
    await _tap(tester, find.byKey(const Key('hub-read')));
    await _tap(tester, find.bySemanticsLabel(RegExp('Close')));
    expect(houseRecords.value, isEmpty);
    expect(find.byKey(const Key('hub-empty')), findsOneWidget);
  });
}
