import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:inkstone/data/bazi_reading.dart';
import 'package:inkstone/data/household.dart';
import 'package:inkstone/theme/app_theme.dart';
import 'package:inkstone/widgets/bazi_reading_card.dart';
import 'package:inkstone_engine/inkstone_engine.dart';

BaziTexts _texts() => BaziTexts(jsonDecode(File('assets/content/bazi_readings.json').readAsStringSync()) as Map<String, Object?>);

void main() {
  test('every Day Master, strength, element and Ten God has text', () {
    final j = _texts().json;
    for (final s in stems) {
      final dm = (j['day_masters'] as Map)[s.pinyin] as Map;
      expect('${dm['image']}', isNotEmpty);
      for (final f in ['nature', 'strengths', 'watch', 'work', 'people']) {
        expect('${dm[f]}'.length, greaterThan(20), reason: '${s.pinyin}.$f');
      }
    }
    for (final st in StrengthLevel.values) {
      expect((j['strength'] as Map)[st.name], isNotNull);
    }
    for (final e in FiveElement.values) {
      expect(((j['elements'] as Map)[e.name] as Map)['missing'], isNotNull);
    }
    for (final g in TenGod.values) {
      expect(((j['ten_gods'] as Map)[g.name] as Map)['decade'], isNotNull, reason: g.name);
    }
  });

  test('Boon Eng: the reading follows his chart and cites it', () {
    final r = _texts().compose(defaultMainUser, now: DateTime(2026, 11, 30));
    final chart = computeBazi(birthLocal: defaultMainUser.birth, utcOffsetHours: 8, hourKnown: false);
    expect(r.headline, contains(chart.dayMaster.pinyin));
    expect(r.parts.first.basis, contains(chart.dayMaster.chinese));
    expect(r.parts.map((p) => p.title), contains(startsWith('This ten-year phase')));
    expect(r.parts.last.title, 'Birth time', reason: 'his birth time is unknown');
    for (final p in r.parts) {
      expect(p.text.trim(), isNotEmpty);
      expect(p.basis.trim(), isNotEmpty);
    }
  });

  testWidgets('the card shows three parts, then all on request', (tester) async {
    BaziTexts.setForTest(_texts());
    await tester.pumpWidget(MaterialApp(
      theme: buildInkTheme(),
      home: Scaffold(body: SingleChildScrollView(child: BaziReadingCard(person: defaultMainUser, now: DateTime(2026, 11, 30)))),
    ));
    await tester.pump();
    expect(find.text('In plain English'), findsOneWidget);
    expect(find.text('Who you are'), findsOneWidget);
    expect(find.text('With people'), findsNothing);
    await tester.tap(find.byKey(const Key('bazi-reading-more')));
    await tester.pump();
    expect(find.text('With people'), findsOneWidget);
  });
}
