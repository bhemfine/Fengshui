import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:inkstone/ai/assistant_store.dart';
import 'package:inkstone/ai/notebook.dart';
import 'package:inkstone/ai/secret_store.dart';
import 'package:inkstone/app.dart';
import 'package:inkstone/data/backup.dart';
import 'package:inkstone/data/current_home.dart';
import 'package:inkstone/data/data_cipher.dart';
import 'package:inkstone/data/house_records.dart';
import 'package:inkstone/data/household.dart';
import 'package:inkstone/data/local_store.dart';
import 'package:inkstone/data/onboarding.dart';
import 'package:inkstone/router.dart';
import 'package:inkstone/screens/backup_screen.dart';
import 'package:inkstone_engine/inkstone_engine.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

const _home = CurrentHome(
  label: '303B Anchorvale Link',
  facingDegrees: 142,
  completionYear: 2012,
  period: 8,
  type: PropertyType.hdb,
);

void main() {
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    Backup.iterations = 1000; // fast in tests; the app uses 150,000
    resetHouseholdDefaults();
    resetHouseRecords();
    currentHome.value = exampleHome;
  });

  test('a backup restores on a new phone; the wrong passphrase is refused', () async {
    final store = AssistantStore.inMemory();
    await addFamilyMember(KuaPerson(name: 'Mum', birth: DateTime(1962, 3, 9, 12), gender: Gender.female, timeKnown: false, relation: 'parent'));
    await setCurrentHome(_home);
    await saveHouseResult(name: 'Our flat', home: _home);
    await LocalStore.instance.saveBool('notify.daily.on.v1', false);
    await store.insertNote(section: NotebookSection.people, subject: 'Mum', text: 'Mum moves in next March');

    final bytes = await Backup.create('correct horse', store: store);
    final text = utf8.decode(bytes);
    expect(text, isNot(contains('Mum')), reason: 'the file is encrypted');
    expect(text, isNot(contains('Anchorvale')));
    expect(Backup.createdAt(bytes), isNotNull);

    await expectLater(Backup.open(bytes, 'wrong horse'), throwsA(isA<BackupException>()));

    // A new phone: empty storage and a different device key.
    SharedPreferences.setMockInitialValues({});
    secretStore = MemorySecretStore();
    DataCipher.reset();
    resetHouseholdDefaults();
    resetHouseRecords();
    currentHome.value = exampleHome;
    final store2 = AssistantStore.inMemory();

    await Backup.restore(await Backup.open(bytes, 'correct horse'), store: store2);
    expect(household.value.map((p) => p.name), contains('Mum'));
    expect(currentHome.value.label, '303B Anchorvale Link');
    expect(houseRecords.value.single.name, 'Our flat');
    expect((await store2.listNotes()).single.text, 'Mum moves in next March');
    // Re-encrypted with this phone's key.
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString(householdKey), startsWith('enc1:'));
    await store.close();
    await store2.close();
  });

  test('a short passphrase, or a file that is not a backup, is refused', () async {
    await expectLater(Backup.create('short'), throwsA(isA<BackupException>()));
    expect(() => Backup.createdAt(Uint8List.fromList(utf8.encode('{"hello":1}'))), throwsA(isA<BackupException>()));
  });

  testWidgets('Me shows there is no backup; making one saves the file and the date', (tester) async {
    Uint8List? saved;
    BackupScreen.saveFile = (bytes, name) async {
      saved = bytes;
      expect(name, endsWith('.sgof'));
      return true;
    };
    // No chat database in this widget test.
    AssistantStore.instance = AssistantStore(() async => throw UnimplementedError());
    await markOnboardingComplete();
    tester.view.physicalSize = const Size(412, 915);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    appRouter.go(Routes.today);
    await tester.pumpWidget(const InkstoneApp());
    await tester.pump();
    appRouter.go(Routes.profile);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.textContaining('No backup yet'), findsOneWidget);
    await tester.tap(find.byKey(const Key('me-backup')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    await tester.tap(find.byKey(const Key('bk-make')));
    await tester.pump();
    await tester.enterText(find.byKey(const Key('bk-pass')), 'longenough');
    await tester.enterText(find.byKey(const Key('bk-pass2')), 'different1');
    await tester.tap(find.byKey(const Key('bk-pass-ok')));
    await tester.pump();
    expect(find.text('The two passphrases are different.'), findsOneWidget);
    await tester.enterText(find.byKey(const Key('bk-pass2')), 'longenough');
    await tester.tap(find.byKey(const Key('bk-pass-ok')));
    for (var i = 0; i < 20 && saved == null; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 100)));
      await tester.pump();
    }
    await tester.pump(const Duration(milliseconds: 400));
    expect(saved, isNotNull);
    expect(find.textContaining('Last backup'), findsOneWidget);
  });
}
