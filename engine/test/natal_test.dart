import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:inkstone_engine/inkstone_engine.dart';
import 'package:test/test.dart';

double _diff(double a, double b) => ((a - b + 540) % 360) - 180;

void main() {
  final tables = NatalTables.parse(ByteData.sublistView(File('../flutter_app/assets/natal/positions.bin').readAsBytesSync()));

  test('interpolated positions match DE421 computed directly, to well under 0.001°', () {
    final ref = jsonDecode(File('test/fixtures/natal/reference.json').readAsStringSync()) as Map<String, Object?>;
    for (final r in (ref['rows'] as List).cast<Map<String, Object?>>()) {
      final b = NatalBody.values.firstWhere((x) => x.name == r['body']);
      final got = tables.longitude(b, (r['jd'] as num).toDouble());
      expect(_diff(got, (r['lon'] as num).toDouble()).abs(), lessThan(0.0005), reason: '${r['body']} at ${r['jd']}');
    }
  });

  test('1 Jan 2000, 12:00 TT: the published positions', () {
    const jd = 2451545.0;
    final want = {
      NatalBody.sun: 280.37, NatalBody.moon: 223.32, NatalBody.mercury: 271.89, NatalBody.venus: 241.56,
      NatalBody.mars: 327.96, NatalBody.jupiter: 25.25, NatalBody.saturn: 40.40, NatalBody.uranus: 314.81,
      NatalBody.neptune: 303.19, NatalBody.pluto: 251.45,
    };
    for (final e in want.entries) {
      expect(_diff(tables.longitude(e.key, jd), e.value).abs(), lessThan(0.02), reason: e.key.name);
    }
    expect(formatLongitude(280.37), '10°22′ Capricorn');
  });

  test('the engine Sun agrees with the solar-term Sun used for BaZi', () {
    for (final d in [DateTime.utc(1975, 2, 4, 6), DateTime.utc(1990, 6, 26, 4), DateTime.utc(2027, 9, 23)]) {
      final jdUT = julianDayUtc(d);
      final jdTT = jdUT + deltaTForYear(d.year.toDouble()) / 86400;
      expect(_diff(tables.longitude(NatalBody.sun, jdTT), sunApparentLongitude(d)).abs(), lessThan(0.02), reason: '$d');
    }
  });

  test('at local noon the Midheaven is close to the Sun; at sunrise the Ascendant is', () {
    // Singapore 26 Jun 1990, longitude 103.85: the Sun crosses the meridian near 13:05 local (05:05 UTC).
    final noon = computeNatal(tables: tables, birthUtc: DateTime.utc(1990, 6, 26, 5, 5), timeKnown: true, latitude: 1.29, longitude: 103.85);
    expect(_diff(noon.midheaven!, noon.of(NatalBody.sun).longitude).abs(), lessThan(2.0));
    // Sunrise in Singapore that day is about 07:01 local (23:01 UTC the day before).
    final rise = computeNatal(tables: tables, birthUtc: DateTime.utc(1990, 6, 25, 23, 1), timeKnown: true, latitude: 1.29, longitude: 103.85);
    expect(_diff(rise.ascendant!, rise.of(NatalBody.sun).longitude).abs(), lessThan(2.0));
  });

  test('Placidus cusps go round the zodiac in order; every body has one house', () {
    for (final lat in [1.29, 22.3, 51.5, -33.9]) {
      final c = computeNatal(tables: tables, birthUtc: DateTime.utc(1985, 3, 14, 9, 30), timeKnown: true, latitude: lat, longitude: 103.85);
      final cusps = c.cusps!;
      var total = 0.0;
      for (var i = 0; i < 12; i++) {
        final span = (cusps[(i + 1) % 12] - cusps[i] + 360) % 360;
        expect(span, greaterThan(0));
        expect(span, lessThan(90), reason: 'lat $lat house ${i + 1}');
        total += span;
      }
      expect(total, closeTo(360, 1e-6));
      expect(_diff(cusps[6], cusps[0] + 180).abs(), lessThan(1e-9));
      for (final p in c.placements) {
        expect(p.house, inInclusiveRange(1, 12));
      }
    }
  });

  test('no birth time: no houses, no Ascendant, no Moon aspects; outside 1900-2050 is refused', () {
    final c = computeNatal(tables: tables, birthUtc: DateTime.utc(1990, 6, 26, 4), timeKnown: false);
    expect(c.ascendant, isNull);
    expect(c.placements.every((p) => p.house == null), isTrue);
    expect(c.aspects.any((a) => a.a == NatalBody.moon || a.b == NatalBody.moon), isFalse);
    expect(() => computeNatal(tables: tables, birthUtc: DateTime.utc(1890, 1, 1), timeKnown: false), throwsRangeError);
  });

  test('retrograde: Mercury was retrograde on 1 Apr 2024 and direct on 1 Jun 2024', () {
    double jd(DateTime d) => julianDayUtc(d) + 69 / 86400;
    expect(tables.speed(NatalBody.mercury, jd(DateTime.utc(2024, 4, 10))), isNegative);
    expect(tables.speed(NatalBody.mercury, jd(DateTime.utc(2024, 6, 1))), isPositive);
  });

  test('eclipses: Sun and Moon line up at the published new and full moon times', () {
    double jd(DateTime d) => julianDayUtc(d) + deltaTForYear(d.year + 0.3) / 86400;
    // Total solar eclipse, new moon 8 Apr 2024 18:21 UTC.
    final nm = jd(DateTime.utc(2024, 4, 8, 18, 21));
    expect(_diff(tables.longitude(NatalBody.moon, nm), tables.longitude(NatalBody.sun, nm)).abs(), lessThan(0.05));
    // Total lunar eclipse, full moon 14 Mar 2025 06:55 UTC.
    final fm = jd(DateTime.utc(2025, 3, 14, 6, 55));
    expect((_diff(tables.longitude(NatalBody.moon, fm), tables.longitude(NatalBody.sun, fm)).abs() - 180).abs(), lessThan(0.05));
    // Spring equinox 20 Mar 2024 03:06 UTC: the Sun at 0° Aries.
    expect(_diff(tables.longitude(NatalBody.sun, jd(DateTime.utc(2024, 3, 20, 3, 6))), 0).abs(), lessThan(0.01));
  });
}
