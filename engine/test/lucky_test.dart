import 'dart:convert';
import 'dart:io';

import 'package:inkstone_engine/inkstone_engine.dart';
import 'package:test/test.dart';

void main() {
  final crystals = [
    for (final c in (jsonDecode(File('../content/crystals.json').readAsStringSync())['crystals'] as List))
      CrystalItem.fromJson(c as Map<String, Object?>)
  ];
  final rituals = [
    for (final r in (jsonDecode(File('../content/rituals.json').readAsStringSync())['rituals'] as List))
      RitualItem.fromJson(r as Map<String, Object?>)
  ];
  BaziChart chart(DateTime d) => computeBazi(birthLocal: d, utcOffsetHours: 8, hourKnown: false);

  final alexBirth = DateTime(1990, 1, 1, 12);
  final samBirth = DateTime(1992, 1, 1, 12);
  LuckyProfile p(DateTime b, Gender g, int y) => luckyProfile(
      chart: chart(b), kua: computeKua(b, g), year: y, crystals: crystals, rituals: rituals);

  test('He Tu numbers and element colours cover all elements', () {
    expect(heTuNumbers[FiveElement.water], [1, 6]);
    expect(heTuNumbers[FiveElement.metal], [4, 9]);
    expect(heTuNumbers[FiveElement.earth], [5, 0]);
    for (final e in FiveElement.values) {
      expect(elementColours[e], isNotEmpty);
    }
  });

  group('Alex (丙 Fire Day Master, time unknown)', () {
    test('2026: Metal favourable, Fire/Water unfavourable', () {
      final r = p(alexBirth, Gender.male, 2026);
      expect(r.favourable, [FiveElement.metal]);
      expect(r.unfavourable, [FiveElement.fire, FiveElement.water]);
      expect(r.luckyNumbers, [4, 9]);
      expect(r.unluckyNumbers, [2, 7, 1, 6]);
      expect(r.luckyColours, containsAll(['white', 'gold']));
      expect(r.unluckyColours, containsAll(['red', 'blue']));
      // Kua 2: NE, W, NW, SW good. 2026: NW holds the Two Black.
      expect(r.luckyDirections.map((d) => d.info.direction),
          [Direction.ne, Direction.w, Direction.nw, Direction.sw]);
      expect(r.luckyDirections[0].caution, isNull);
      expect(r.luckyDirections.firstWhere((d) => d.info.direction == Direction.nw).caution,
          contains('Two Black'));
      expect(r.luckyCrystals, isNotEmpty);
      expect(r.luckyCrystals.every((c) => r.favourable.contains(c.element)), isTrue);
      expect(r.luckyRituals.any((x) => x.id == 'lucky_red_thread'), isFalse);
      expect(r.avoids.first, contains('South (Tai Sui, Five Yellow) or North (Year Breaker, Three Killings)'));
      expect(r.yearElementNote, contains('Companion'));
    });
    test('2027: no red-thread ritual; Tai Sui sits in a good direction (SW)', () {
      final r = p(alexBirth, Gender.male, 2027);
      expect(r.luckyRituals.any((x) => x.id == 'lucky_red_thread'), isFalse);
      expect(r.luckyDirections.firstWhere((d) => d.info.direction == Direction.sw).caution,
          contains('Tai Sui'));
      expect(r.luckyDirections.firstWhere((d) => d.info.direction == Direction.w).caution,
          allOf(contains('Three Killings'), contains('Two Black')));
    });
  });

  group('Sam (丙 Fire Day Master, time unknown)', () {
    test('2026: Wood/Fire favourable, Water/Metal unfavourable', () {
      final r = p(samBirth, Gender.female, 2026);
      expect(r.favourable, [FiveElement.wood, FiveElement.fire]);
      expect(r.unfavourable, [FiveElement.water, FiveElement.metal]);
      expect(r.luckyNumbers, [3, 8, 2, 7]);
      expect(r.unluckyNumbers, [1, 6, 4, 9]);
      // Kua 6: W, NE, SW, NW good; NW holds the 2026 Two Black.
      expect(r.luckyDirections.firstWhere((d) => d.info.direction == Direction.nw).caution,
          contains('Two Black'));
      expect(r.yearElementNote, contains('Companion'));
    });
    test('2027: W holds Three Killings and Two Black, SW is Tai Sui', () {
      final r = p(samBirth, Gender.female, 2027);
      final w = r.luckyDirections.firstWhere((d) => d.info.direction == Direction.w);
      expect(w.caution, allOf(contains('Three Killings'), contains('Two Black')));
      expect(r.luckyDirections.firstWhere((d) => d.info.direction == Direction.sw).caution,
          contains('Tai Sui'));
      // 2027 is her own Goat year (本命年).
      expect(r.luckyRituals.first.id, 'lucky_red_thread');
      expect(r.avoids.first, contains('South-west (Tai Sui)'));
    });
  });

  test('bundled app copies of content JSON match content/', () {
    for (final f in ['forecast_templates', 'crystals', 'rituals']) {
      expect(File('../flutter_app/assets/content/$f.json').readAsStringSync(),
          File('../content/$f.json').readAsStringSync(),
          reason: '$f.json drifted');
    }
  });

  test('every animal has a 2026 and 2027 template with dos, avoids and Tai Sui note', () {
    final t = jsonDecode(File('../content/forecast_templates.json').readAsStringSync())['yearly'] as Map;
    for (final y in ['2026', '2027']) {
      final animals = (t[y] as Map)['animals'] as Map;
      for (final b in branches) {
        final a = animals[b.animal.toLowerCase()] as Map;
        expect((a['dos'] as List), isNotEmpty);
        expect((a['avoids'] as List), isNotEmpty);
        expect(a['tai_sui_note'], isNotNull);
      }
    }
  });

  test('every animal has a detailed 2028–2035 template with no placeholders', () {
    final t = jsonDecode(File('../content/forecast_templates.json').readAsStringSync())['yearly'] as Map;
    const months = {
      'rat', 'ox', 'tiger', 'rabbit', 'dragon', 'snake',
      'horse', 'goat', 'monkey', 'rooster', 'dog', 'pig',
    };
    const prose = ['overview', 'career', 'money', 'love', 'health_wellbeing', 'tai_sui_note'];
    for (var year = 2028; year <= 2035; year++) {
      final block = t['$year'] as Map;
      expect(block['zh'], isNotEmpty, reason: '$year zh');
      expect(block['en'], isNotEmpty, reason: '$year en');
      final animals = block['animals'] as Map;
      expect(animals.length, 12, reason: '$year animal count');
      for (final b in branches) {
        final key = b.animal.toLowerCase();
        final a = animals[key] as Map;
        for (final f in prose) {
          final text = '${a[f]}'.trim();
          expect(text.length, greaterThanOrEqualTo(80), reason: '$year $key.$f');
          expect(text.toLowerCase().contains('todo'), isFalse, reason: '$year $key.$f');
          expect(text.toLowerCase().contains('lorem'), isFalse, reason: '$year $key.$f');
          expect(text.toLowerCase().contains('placeholder'), isFalse, reason: '$year $key.$f');
        }
        expect((a['dos'] as List).length, greaterThanOrEqualTo(4), reason: '$year $key.dos');
        expect((a['avoids'] as List).length, greaterThanOrEqualTo(4), reason: '$year $key.avoids');
        final lucky = [for (final m in (a['lucky_months'] as List)) '$m'.toLowerCase()];
        expect(lucky.length, greaterThanOrEqualTo(2), reason: '$year $key.lucky_months');
        expect(lucky, everyElement(isIn(months)));
      }
    }
  });

  test('works without content lists (items empty, rest filled)', () {
    final r = luckyProfile(chart: chart(alexBirth), kua: computeKua(alexBirth, Gender.male), year: 2026);
    expect(r.luckyCrystals, isEmpty);
    expect(r.luckyColours, isNotEmpty);
  });
}
