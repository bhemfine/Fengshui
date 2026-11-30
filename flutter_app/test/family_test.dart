import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:inkstone/app.dart';
import 'package:inkstone/data/household.dart';
import 'package:inkstone/data/local_store.dart';
import 'package:inkstone/data/onboarding.dart';
import 'package:inkstone/router.dart';
import 'package:inkstone_engine/inkstone_engine.dart';
import 'package:shared_preferences/shared_preferences.dart';

final _mum = KuaPerson(name: 'Tan Mei Ling', birth: DateTime(1962, 3, 9, 12), gender: Gender.female, timeKnown: false, relation: 'parent');

Future<void> _settle(WidgetTester tester) async {
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 400));
}

void main() {
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    resetHouseholdDefaults();
    await markOnboardingComplete();
  });

  test('add, edit and remove family; the main user and partner stay', () async {
    await addFamilyMember(_mum);
    expect(household.value.map((p) => p.name), [defaultMainUser.name, defaultPartner.name, 'Tan Mei Ling']);
    await updateFamilyMember(2, _mum.copyWith(name: 'Mum'));
    expect(household.value[2].name, 'Mum');
    expect(household.value[2].relation, 'parent');
    await setPartner(defaultPartner.copyWith(name: 'Jiahui', example: false));
    expect(partner.name, 'Jiahui');
    expect(partner.relation, 'partner');
    // Changing the main user keeps everyone else.
    await setMainUser(defaultMainUser.copyWith(name: 'Boon Eng', example: false));
    expect(household.value, hasLength(3));
    expect(await removeFamilyMember(1), isNull, reason: 'the partner is replaced, not removed');
    final gone = await removeFamilyMember(2);
    expect(gone!.name, 'Mum');
    expect(household.value, hasLength(2));
    // Saved on the phone and read back.
    await addFamilyMember(_mum);
    final raw = await LocalStore.instance.loadString(householdKey);
    expect((jsonDecode(raw!) as List), hasLength(3));
    household.value = const [];
    await bootstrapHousehold();
    expect(household.value[2].relation, 'parent');
  });

  testWidgets('Me > Family lists everyone; removing someone can be undone', (tester) async {
    await addFamilyMember(_mum);
    tester.view.physicalSize = const Size(412, 915);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    appRouter.go(Routes.today);
    await tester.pumpWidget(const InkstoneApp());
    await _settle(tester);
    appRouter.go(Routes.profile);
    await _settle(tester);
    await tester.tap(find.textContaining('and 1 more'));
    await _settle(tester);
    expect(find.text('Family'), findsWidgets);
    expect(find.text('Tan Mei Ling'), findsOneWidget);
    expect(find.textContaining('Parent ·'), findsOneWidget);
    expect(find.byTooltip('Remove Boon Eng'), findsNothing);
    await tester.tap(find.byTooltip('Remove Tan Mei Ling'));
    await _settle(tester);
    expect(find.text('Tan Mei Ling'), findsNothing);
    await tester.tap(find.text('Undo'));
    await _settle(tester);
    expect(find.text('Tan Mei Ling'), findsOneWidget);
  });

  testWidgets('Read my home offers everyone in the family', (tester) async {
    await addFamilyMember(_mum);
    tester.view.physicalSize = const Size(412, 915);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    appRouter.go(Routes.today);
    await tester.pumpWidget(const InkstoneApp());
    await _settle(tester);
    appRouter.push(Routes.readHome);
    await _settle(tester);
    await tester.tap(find.text('HDB'));
    await tester.enterText(find.byKey(const Key('rh-year')), '2012');
    await _settle(tester);
    await tester.tap(find.byKey(const Key('rh-next')));
    await _settle(tester);
    expect(find.byKey(const Key('rh-person-2')), findsOneWidget);
    expect(find.text('Tan Mei Ling'), findsOneWidget);
  });
}
