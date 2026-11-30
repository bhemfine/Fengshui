import 'dart:convert';

import 'package:flutter/services.dart' show rootBundle;
import 'package:inkstone_engine/inkstone_engine.dart' as eng;

import 'household.dart';

/// One part of the plain-English BaZi reading, with the chart fact it rests on.
class BaziReadingPart {
  const BaziReadingPart({required this.title, required this.text, required this.basis});
  final String title;
  final String text;

  /// The rule or chart fact, shown under the text ("Day Master 壬 Ren, Yang Water").
  final String basis;
}

class BaziReading {
  const BaziReading({required this.headline, required this.parts});
  final String headline;
  final List<BaziReadingPart> parts;

  /// Short form for the assistant and summaries.
  String get short => [headline, for (final p in parts.take(3)) '${p.title}: ${p.text}'].join('\n');
}

/// The written texts (content/bazi_readings.json, bundled).
class BaziTexts {
  BaziTexts(this.json);
  final Map<String, Object?> json;

  static Future<BaziTexts>? _cache;
  static Future<BaziTexts> load() {
    final c = _cache ??= rootBundle
        .loadString('assets/content/bazi_readings.json')
        .then((s) => BaziTexts(jsonDecode(s) as Map<String, Object?>));
    c.catchError((Object _) {
      if (identical(_cache, c)) _cache = null;
      return BaziTexts(const {});
    }).ignore();
    return c;
  }

  static void setForTest(BaziTexts t) => _cache = Future.value(t);

  Map<String, Object?> _m(String a, [String? b]) {
    final x = json[a];
    if (x is! Map) return const {};
    if (b == null) return Map<String, Object?>.from(x);
    final y = x[b];
    return y is Map ? Map<String, Object?>.from(y) : const {};
  }

  /// Composes the reading for [person] (at [now], for the current luck phase).
  BaziReading compose(KuaPerson person, {DateTime? now}) {
    final chart = eng.computeBazi(
      birthLocal: person.timeKnown ? person.birth : DateTime(person.birth.year, person.birth.month, person.birth.day, 12),
      utcOffsetHours: eng.singaporeUtcOffsetHours(person.birth),
      hourKnown: person.timeKnown,
    );
    final dmStem = chart.dayMaster;
    final dm = _m('day_masters', dmStem.pinyin);
    final st = _m('strength', chart.strength.name);
    final counts = chart.elementCounts;
    final sorted = eng.FiveElement.values.toList()..sort((a, b) => (counts[b] ?? 0).compareTo(counts[a] ?? 0));
    final most = sorted.first;
    final least = sorted.last;
    final fav = chart.favourableElements.map((e) => e.english).join(', ');
    final name = shortName(person);
    final parts = <BaziReadingPart>[
      if (dm.isNotEmpty)
        BaziReadingPart(
          title: 'Who you are',
          text: '${dm['nature']}',
          basis: 'Day Master ${dmStem.chinese} ${dmStem.pinyin}, ${dmStem.english}: ${dm['image']}',
        ),
      if (dm.isNotEmpty) BaziReadingPart(title: 'Strengths', text: '${dm['strengths']}', basis: 'Day Master ${dmStem.pinyin}'),
      if (dm.isNotEmpty) BaziReadingPart(title: 'Watch out for', text: '${dm['watch']}', basis: 'Day Master ${dmStem.pinyin}'),
      if (st.isNotEmpty)
        BaziReadingPart(
          title: 'Your balance',
          text: '${st['text']} ${st['advice']}',
          basis: 'Strength: ${chart.strength.name} (support ${(chart.strengthRatio * 100).round()}%). Favourable: $fav',
        ),
      BaziReadingPart(
        title: 'Elements',
        text: [
          if ((counts[most] ?? 0) >= 3) '${_m('elements', most.name)['many'] ?? ''}',
          if ((counts[least] ?? 0) <= 1) '${_m('elements', least.name)['missing'] ?? ''}',
        ].where((s) => s.isNotEmpty).join(' ').ifEmpty('Your five elements are fairly even; no single one dominates or is missing.'),
        basis: [for (final e in eng.FiveElement.values) '${e.english} ${counts[e] ?? 0}'].join(' · '),
      ),
      if (dm.isNotEmpty) BaziReadingPart(title: 'Work that tends to suit', text: '${dm['work']}', basis: 'Day Master ${dmStem.pinyin}'),
      if (dm.isNotEmpty) BaziReadingPart(title: 'With people', text: '${dm['people']}', basis: 'Day Master ${dmStem.pinyin}'),
      ?_luckPart(person, chart, now ?? DateTime.now()),
      if (!person.timeKnown)
        BaziReadingPart(
          title: 'Birth time',
          text: 'Without a birth time the hour pillar is left out, so this reads three pillars, not four. Add the time in Me to complete it.',
          basis: 'Hour pillar unknown',
        ),
    ];
    final headline = dm.isEmpty
        ? '$name: ${dmStem.english} Day Master'
        : '$name is ${dmStem.pinyin} ${dmStem.element.english}: ${dm['image']}, with ${st['label'] ?? 'a ${chart.strength.name} Day Master'}.';
    return BaziReading(headline: headline, parts: parts);
  }

  BaziReadingPart? _luckPart(KuaPerson person, eng.BaziChart chart, DateTime now) {
    final birthUtc = DateTime.utc(person.birth.year, person.birth.month, person.birth.day, person.birth.hour, person.birth.minute)
        .subtract(Duration(minutes: (eng.singaporeUtcOffsetHours(person.birth) * 60).round()));
    final list = eng.luckPillarsFor(chart: chart, birthUtc: birthUtc, gender: person.gender, count: 10);
    final age = now.year - person.birth.year - ((now.month < person.birth.month || (now.month == person.birth.month && now.day < person.birth.day)) ? 1 : 0);
    eng.LuckPillarResult? cur;
    for (final l in list) {
      if (age >= l.startAge && age < l.startAge + 10) cur = l;
    }
    if (cur == null) return null;
    final god = eng.tenGodOf(chart.dayMaster, cur.pillar.stem);
    final t = _m('ten_gods', god.name);
    if (t.isEmpty) return null;
    return BaziReadingPart(
      title: 'This ten-year phase (age ${cur.startAge} to ${cur.startAge + 9}): ${t['theme']}',
      text: '${t['decade']}',
      basis: 'Luck pillar ${cur.pillar.chinese} ${cur.pillar.stem.pinyin} ${cur.pillar.branch.pinyin}; ${god.chinese} ${god.english} to the Day Master',
    );
  }
}

extension on String {
  String ifEmpty(String other) => isEmpty ? other : this;
}
