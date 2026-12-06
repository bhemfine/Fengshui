import 'package:flutter_test/flutter_test.dart';
import 'package:inkstone/data/household.dart';
import 'package:inkstone/data/user_data.dart';
import 'package:inkstone_engine/inkstone_engine.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    resetHouseholdDefaults();
  });

  tearDown(resetHouseholdDefaults);

  test(
    'active profile is Alex and the partner is Sam, computed by the engine',
    () {
      expect(mainUser.name, 'Alex Tan');
      expect(shortName(mainUser), 'Alex');
      expect(mainUser.birth, DateTime(1990, 1, 1, 12));
      expect(mainUser.gender, Gender.male);
      expect(mainUser.timeKnown, isFalse);
      expect(mainUser.example, isTrue);
      expect(mainUser.kua.kua, computeKua(DateTime(1990, 1, 1, 12), Gender.male).kua);
      expect(mainUser.kua.kua, 2);
      expect(mainUser.kua.eastGroup, isFalse);

      expect(partner.name, 'Sam Lee');
      expect(shortName(partner), 'Sam');
      expect(partner.birth, DateTime(1992, 1, 1, 12));
      expect(partner.gender, Gender.female);
      expect(partner.timeKnown, isFalse);
      expect(partner.example, isTrue);
      expect(
        partner.kua.kua,
        computeKua(DateTime(1992, 1, 1, 12), Gender.female).kua,
      );
      expect(partner.kua.kua, 6);
      expect(partner.kua.eastGroup, isFalse);

      expect(savedProfiles, [mainUser, partner]);
    },
  );

  test(
    'saving a birth profile persists and Delete my data restores the couple',
    () async {
      await setMainUser(
        KuaPerson(
          name: 'Test User',
          birth: DateTime.parse('1985-03-04T08:30:00'),
          gender: Gender.female,
          saved: true,
          example: false,
          timeKnown: true,
        ),
      );
      expect(mainUser.name, 'Test User');
      expect(shortName(mainUser), 'Test User');
      expect(partner.name, 'Sam Lee');
      expect(shortName(partner), 'Sam');

      resetHouseholdDefaults();
      expect(mainUser.name, 'Alex Tan');
      await bootstrapHousehold();
      expect(mainUser.name, 'Test User');
      expect(mainUser.timeKnown, isTrue);
      expect(mainUser.birth, DateTime.parse('1985-03-04T08:30:00'));
      expect(
        mainUser.kua.kua,
        computeKua(DateTime(1985, 3, 4, 8, 30), Gender.female).kua,
      );
      expect(partner.name, 'Sam Lee');

      await deleteAllUserData();
      expect(mainUser.name, 'Alex Tan');
      expect(shortName(mainUser), 'Alex');
      expect(partner.name, 'Sam Lee');
      expect(shortName(partner), 'Sam');
      expect(mainUser.example, isTrue);
      await bootstrapHousehold();
      expect(mainUser.name, 'Alex Tan');
      expect(partner.name, 'Sam Lee');
    },
  );
}
