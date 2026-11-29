import 'package:inkstone_engine/inkstone_engine.dart';
import 'package:test/test.dart';

void main() {
  test('Singapore clock offsets follow the time zone history', () {
    expect(singaporeUtcOffsetHours(DateTime(1990, 6, 26)), 8);
    expect(singaporeUtcOffsetHours(DateTime(1982, 1, 1)), 8);
    expect(singaporeUtcOffsetHours(DateTime(1981, 12, 31)), 7.5);
    expect(singaporeUtcOffsetHours(DateTime(1965, 8, 9)), 7.5);
    expect(singaporeUtcOffsetHours(DateTime(1943, 5, 1)), 9);
    expect(singaporeUtcOffsetHours(DateTime(1941, 12, 8)), 7.5);
    expect(singaporeUtcOffsetHours(DateTime(1938, 1, 1)), closeTo(7.333, 0.001));
  });

  test('a 1975 birth 10 minutes after Li Chun (Singapore clock +7:30) is the new year', () {
    final liChun = solarTermUtc(1975, 0);
    // Wall clock in Singapore then: UTC + 7:30, plus 10 minutes.
    final w = liChun.add(const Duration(hours: 7, minutes: 40));
    final birth = DateTime(w.year, w.month, w.day, w.hour, w.minute);
    expect(solarYearForBirth(birth), 1975);
    // The old fixed +8 would have put it 20 minutes before Li Chun.
    expect(solarYearForBirth(birth, utcOffsetHours: 8), 1974);
    final chart = computeBazi(birthLocal: birth, utcOffsetHours: singaporeUtcOffsetHours(birth));
    expect(chart.year.branch.animal, 'Rabbit');
  });

  test('births from 1982 are unchanged', () {
    expect(computeKua(DateTime(1990, 6, 26, 10), Gender.male).kua, 1);
    expect(computeKua(DateTime(1991, 10, 28, 10), Gender.female).kua, 6);
  });
}
