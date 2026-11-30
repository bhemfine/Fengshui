import 'package:inkstone_engine/inkstone_engine.dart';
import 'package:test/test.dart';

BaziChart _c(DateTime b) => computeBazi(birthLocal: b, utcOffsetHours: 8, hourKnown: false);

void main() {
  final alex = ('Alex', _c(DateTime(1990, 1, 1, 12)));
  final sam = ('Sam', _c(DateTime(1992, 1, 1, 12)));

  test('every day found is good for the activity, never avoided, and clashes no one', () {
    final r = findGoodDates(
      activity: 'moving_house',
      from: DateTime(2027, 3, 1),
      to: DateTime(2027, 5, 31),
      people: [alex, sam],
      limit: 50,
    );
    expect(r, isNotEmpty);
    for (final d in r) {
      expect(d.almanac.goodFor, contains('moving_house'));
      expect(d.almanac.avoid, isNot(contains('moving_house')));
      final db = d.almanac.dayPillar.branch.index;
      for (final p in [alex, sam]) {
        expect(clashPartner(db), isNot(p.$2.year.branch.index), reason: '${d.date} clashes ${p.$1}');
        expect(clashPartner(db), isNot(p.$2.day.branch.index));
      }
      expect(d.date.isBefore(DateTime(2027, 3, 1)), isFalse);
      expect(d.date.isAfter(DateTime(2027, 5, 31)), isFalse);
    }
    for (var i = 1; i < r.length; i++) {
      expect(r[i - 1].score >= r[i].score, isTrue, reason: 'best first');
    }
  });

  test('weekends only, and the limit', () {
    final r = findGoodDates(activity: 'wedding', from: DateTime(2027, 1, 1), to: DateTime(2027, 12, 31), people: [alex], weekendsOnly: true, limit: 5);
    expect(r.length, lessThanOrEqualTo(5));
    for (final d in r) {
      expect([DateTime.saturday, DateTime.sunday], contains(d.date.weekday));
    }
  });

  test('clash days are the days whose branch opposes the birth-year branch', () {
    final days = clashDays(alex.$2, DateTime(2027, 1, 1), DateTime(2027, 1, 31));
    // A branch comes round every 12 days: two or three clash days a month.
    expect(days.length, inInclusiveRange(2, 3));
    for (final a in days) {
      expect(clashPartner(a.dayPillar.branch.index), alex.$2.year.branch.index);
    }
  });
}
