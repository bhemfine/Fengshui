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

// ---------------------------------------------------------------------------
// Summary and full details

const _elementOfSign = ['fire', 'earth', 'air', 'water'];
const _modeOfSign = ['cardinal', 'fixed', 'mutable'];

/// Counts of the four elements and three modes over the ten planets.
({Map<String, int> elements, Map<String, int> modes}) natalBalance(eng.NatalChart c) {
  final el = {for (final e in _elementOfSign) e: 0};
  final mo = {for (final m in _modeOfSign) m: 0};
  for (final p in c.placements) {
    el[_elementOfSign[p.sign % 4]] = el[_elementOfSign[p.sign % 4]]! + 1;
    mo[_modeOfSign[p.sign % 3]] = mo[_modeOfSign[p.sign % 3]]! + 1;
  }
  return (elements: el, modes: mo);
}

String _firstSentence(String s) {
  final m = RegExp(r'^(.+?[.!?])(\s|$)').firstMatch(s.trim());
  return m == null ? s.trim() : m.group(1)!;
}

class NatalSummary {
  const NatalSummary({required this.bigThree, required this.balance, required this.mode, required this.aspects});

  /// (title, one sentence, based on).
  final List<NatalReadingPart> bigThree;
  final String balance;
  final String mode;
  final List<String> aspects;
}

/// A short read: Sun, Moon and rising in a sentence each, the element and
/// mode balance in a line each, and the three closest aspects in plain words.
NatalSummary composeNatalSummary(PersonNatal n, Map<String, Object?> texts) {
  final full = composeNatalReading(n, texts);
  final big = full.where((p) => p.title.startsWith('Sun ') || p.title.startsWith('Moon ') || p.title.startsWith('Rising')).toList();
  final b = natalBalance(n.chart);
  final els = (texts['elements'] as Map?) ?? const {};
  final modes = (texts['modes'] as Map?) ?? const {};
  final sorted = b.elements.entries.toList()..sort((x, y) => y.value.compareTo(x.value));
  final most = sorted.first, least = sorted.last;
  final balance = [
    '${(els[most.key] as Map?)?['many'] ?? ''}',
    if (least.value <= 1) '${(els[least.key] as Map?)?['few'] ?? ''}',
  ].where((s) => s.isNotEmpty).join(' ');
  final topMode = (b.modes.entries.toList()..sort((x, y) => y.value.compareTo(x.value))).first.key;
  final aspectTexts = (texts['aspects'] as Map?) ?? const {};
  return NatalSummary(
    bigThree: [for (final p in big) NatalReadingPart(p.title, _firstSentence(p.text), p.basis)],
    balance: balance,
    mode: '${(modes[topMode] as Map?)?['text'] ?? ''}',
    aspects: [
      for (final a in n.chart.aspects.take(3))
        '${a.a.label} and ${a.b.label} ${aspectTexts[a.kind.name] ?? ''} (${a.kind.label.toLowerCase()}).',
    ],
  );
}

class NatalSection {
  const NatalSection(this.heading, this.parts, {this.intro});
  final String heading;
  final String? intro;
  final List<NatalReadingPart> parts;
}

/// Everything, in sections with headings: the big three, each planet, the
/// houses, every aspect, and a short glossary.
List<NatalSection> composeNatalFull(PersonNatal n, Map<String, Object?> texts) {
  final c = n.chart;
  final all = composeNatalReading(n, texts);
  final big = all.where((p) => p.title.startsWith('Sun ') || p.title.startsWith('Moon ') || p.title.startsWith('Rising')).toList();
  final planets = all.where((p) => !big.contains(p)).toList();
  final retro = '${texts['retrograde'] ?? ''}';
  final houses = (texts['houses'] as List?) ?? const [];
  final aspectTexts = (texts['aspects'] as Map?) ?? const {};
  final els = (texts['elements'] as Map?) ?? const {};
  final b = natalBalance(c);
  return [
    NatalSection('Your big three', big, intro: 'The Sun, Moon and rising sign are the core of a chart.'),
    NatalSection('Planets', [
      for (final p in planets)
        NatalReadingPart(p.title, p.title.contains('retrograde') && retro.isNotEmpty ? '${p.text} $retro' : p.text, p.basis),
    ]),
    NatalSection('Element balance', [
      for (final e in b.elements.entries)
        NatalReadingPart(
          '${(els[e.key] as Map?)?['label'] ?? e.key}: ${e.value} of 10',
          e.value >= 4 ? '${(els[e.key] as Map?)?['many'] ?? ''}' : (e.value <= 1 ? '${(els[e.key] as Map?)?['few'] ?? ''}' : 'A balanced amount.'),
          'Planets in ${(els[e.key] as Map?)?['signs'] ?? ''}',
        ),
    ]),
    if (c.cusps != null)
      NatalSection('Houses', [
        for (var h = 1; h <= 12 && h <= houses.length; h++)
          NatalReadingPart(
            'House $h: ${houses[h - 1]}',
            () {
              final inside = [for (final p in c.placements) if (p.house == h) p.body.label];
              return inside.isEmpty ? 'No planets here; this area runs quietly in the background.' : 'Planets here: ${inside.join(', ')}.';
            }(),
            'Starts at ${eng.formatLongitude(c.cusps![h - 1])}',
          ),
      ], intro: 'Placidus houses, from your birth time and place.'),
    NatalSection('Aspects', [
      for (final a in c.aspects)
        NatalReadingPart(
          '${a.a.label} ${a.kind.label.toLowerCase()} ${a.b.label}',
          '${a.a.label} and ${a.b.label} ${aspectTexts[a.kind.name] ?? ''}.',
          'Orb ${a.orb.toStringAsFixed(1)}°',
        ),
    ], intro: c.aspects.isEmpty ? 'No close aspects.' : 'Closest first.'),
    NatalSection('Words used here', [
      for (final g in (texts['glossary'] as List? ?? const []))
        if (g is List && g.length >= 2) NatalReadingPart('${g[0]}', '${g[1]}', ''),
    ]),
  ];
}
