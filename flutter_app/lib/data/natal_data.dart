import 'dart:convert';

import 'package:flutter/services.dart' show rootBundle;
import 'package:inkstone_engine/inkstone_engine.dart' as eng;
import 'package:timezone/data/latest.dart' as tzdata;
import 'package:timezone/timezone.dart' as tz;

import 'household.dart';

/// Everything the natal chart needs, bundled with the app (no network).
class NatalData {
  NatalData({required this.tables, required this.cities, required this.texts});
  final eng.NatalTables tables;
  final List<BirthPlace> cities;
  final Map<String, Object?> texts;

  static Future<NatalData>? _cache;
  static Future<NatalData> load() {
    final c = _cache ??= _load();
    c.catchError((Object _) {
      if (identical(_cache, c)) _cache = null;
      return c;
    }).ignore();
    return c;
  }

  static void setForTest(NatalData d) => _cache = Future.value(d);

  static Future<NatalData> _load() async {
    final bin = await rootBundle.load('assets/natal/positions.bin');
    final cj = jsonDecode(await rootBundle.loadString('assets/natal/cities.json')) as Map<String, Object?>;
    final tj = jsonDecode(await rootBundle.loadString('assets/content/natal_readings.json')) as Map<String, Object?>;
    return NatalData(tables: eng.NatalTables.parse(bin), cities: parseCities(cj), texts: tj);
  }

  static List<BirthPlace> parseCities(Map<String, Object?> j) => [
    for (final r in (j['cities'] as List? ?? const []))
      if (r is List && r.length >= 5)
        BirthPlace(name: '${r[0]}', country: '${r[1]}', lat: (r[2] as num).toDouble(), lon: (r[3] as num).toDouble(), tz: '${r[4]}'),
  ];

  /// Up to [limit] places matching [query] (biggest cities first).
  List<BirthPlace> search(String query, {int limit = 30}) {
    final q = query.trim().toLowerCase();
    if (q.isEmpty) return cities.take(limit).toList();
    final starts = <BirthPlace>[], contains = <BirthPlace>[];
    for (final c in cities) {
      final n = c.name.toLowerCase();
      if (n.startsWith(q) || c.label.toLowerCase().startsWith(q)) {
        starts.add(c);
      } else if (n.contains(q) || c.country.toLowerCase().startsWith(q)) {
        contains.add(c);
      }
      if (starts.length >= limit) break;
    }
    return [...starts, ...contains].take(limit).toList();
  }
}

/// The natal chart for a person and how sure it is.
class PersonNatal {
  const PersonNatal({required this.chart, required this.place, required this.usedDefaultPlace, required this.moonUncertain, required this.birthUtc});
  final eng.NatalChart chart;
  final BirthPlace place;

  /// No birthplace saved: Singapore was assumed for the clock.
  final bool usedDefaultPlace;

  /// Birth time unknown and the Moon changed sign that day.
  final bool moonUncertain;
  final DateTime birthUtc;
}

const singaporePlace = BirthPlace(name: 'Singapore', country: 'Singapore', lat: 1.2897, lon: 103.8501, tz: 'Asia/Singapore');

bool _tzReady = false;

/// Local birth time at [place] to UTC, with the clock offset that applied then.
DateTime birthToUtc(DateTime wall, BirthPlace place) {
  if (place.tz == 'Asia/Singapore' || place.tz == 'Asia/Kuala_Lumpur') {
    // Same history as the BaZi engine (UTC+7:30 before 1982, and earlier offsets).
    final off = eng.singaporeUtcOffsetHours(wall);
    return DateTime.utc(wall.year, wall.month, wall.day, wall.hour, wall.minute).subtract(Duration(minutes: (off * 60).round()));
  }
  if (!_tzReady) {
    tzdata.initializeTimeZones();
    _tzReady = true;
  }
  try {
    final loc = tz.getLocation(place.tz);
    return tz.TZDateTime(loc, wall.year, wall.month, wall.day, wall.hour, wall.minute).toUtc();
  } catch (_) {
    // Unknown zone: a rough offset from the longitude.
    return DateTime.utc(wall.year, wall.month, wall.day, wall.hour, wall.minute).subtract(Duration(minutes: (place.lon / 15 * 60).round()));
  }
}

PersonNatal natalFor(KuaPerson p, NatalData d) {
  final place = p.birthPlace ?? singaporePlace;
  final wall = p.timeKnown ? p.birth : DateTime(p.birth.year, p.birth.month, p.birth.day, 12);
  final utc = birthToUtc(wall, place);
  final chart = eng.computeNatal(
    tables: d.tables,
    birthUtc: utc,
    timeKnown: p.timeKnown && p.birthPlace != null,
    latitude: place.lat,
    longitude: place.lon,
  );
  var moonUncertain = false;
  if (!p.timeKnown) {
    final midnight = birthToUtc(DateTime(p.birth.year, p.birth.month, p.birth.day), place);
    moonUncertain = eng.moonMayChangeSign(d.tables, midnight);
  }
  return PersonNatal(chart: chart, place: place, usedDefaultPlace: p.birthPlace == null, moonUncertain: moonUncertain, birthUtc: utc);
}

class NatalReadingPart {
  const NatalReadingPart(this.title, this.text, this.basis);
  final String title;
  final String text;
  final String basis;
}

/// Sun, Moon and rising sign in words, then each planet in a line.
List<NatalReadingPart> composeNatalReading(PersonNatal n, Map<String, Object?> texts) {
  final signs = (texts['signs'] as Map?) ?? const {};
  final planets = (texts['planets'] as Map?) ?? const {};
  final houses = (texts['houses'] as List?) ?? const [];
  final c = n.chart;
  String s(double lon) => eng.zodiacSigns[eng.signOf(lon)];
  Map signText(double lon) => (signs[s(lon)] as Map?) ?? const {};
  final sun = c.of(eng.NatalBody.sun), moon = c.of(eng.NatalBody.moon);
  final out = <NatalReadingPart>[
    NatalReadingPart('Sun in ${s(sun.longitude)}', '${signText(sun.longitude)['sun'] ?? ''}', 'Sun at ${eng.formatLongitude(sun.longitude)}${sun.house == null ? '' : ', house ${sun.house}'}'),
    NatalReadingPart(
      'Moon in ${s(moon.longitude)}',
      '${signText(moon.longitude)['moon'] ?? ''}${n.moonUncertain ? ' (Without a birth time this is not certain: the Moon changed sign that day.)' : ''}',
      'Moon at ${eng.formatLongitude(moon.longitude)}${moon.house == null ? '' : ', house ${moon.house}'}',
    ),
    if (c.ascendant != null)
      NatalReadingPart('Rising sign ${s(c.ascendant!)}', '${signText(c.ascendant!)['rising'] ?? ''}', 'Ascendant at ${eng.formatLongitude(c.ascendant!)}'),
  ];
  for (final p in c.placements.where((p) => p.body != eng.NatalBody.sun && p.body != eng.NatalBody.moon)) {
    final kw = signText(p.longitude)['keywords'] ?? '';
    final h = p.house == null || p.house! > houses.length ? '' : ' In house ${p.house}: ${houses[p.house! - 1]}.';
    out.add(NatalReadingPart(
      '${p.body.label} in ${s(p.longitude)}${p.retrograde ? ' (retrograde)' : ''}',
      '${p.body.label} is ${planets[p.body.name] ?? ''}; in ${s(p.longitude)} it is $kw.$h',
      '${p.body.label} at ${eng.formatLongitude(p.longitude)}',
    ));
  }
  return out;
}
