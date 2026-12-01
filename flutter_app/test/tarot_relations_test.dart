import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:inkstone/ai/assistant_engine.dart';
import 'package:inkstone/data/tarot_catalog.dart';
import 'package:inkstone/data/tarot_classifier.dart';
import 'package:inkstone/data/tarot_reading.dart';
import 'package:inkstone/data/tarot_relations.dart';

Map<String, Object?> _j(String rel) => jsonDecode(File(rel).readAsStringSync()) as Map<String, Object?>;

void main() {
  late TarotCatalog cat;
  late Map<String, Object?> rel;
  setUpAll(() {
    rel = _j('assets/content/tarot/relations.json');
    cat = TarotCatalog.parse(
      readings: _j('assets/content/tarot/readings.json'),
      classifier: _j('assets/content/tarot/classifier.json'),
      spreads: _j('assets/content/tarot/spreads.json'),
      relations: rel,
    );
  });

  TarotDrawn d(String id, {bool rev = false}) => TarotDrawn(card: cat.cards.firstWhere((c) => c.id == id), reversed: rev);
  String suitText(String suit, String key) => '${((rel['suits'] as Map)[suit] as Map)[key]}';

  test('cards carry their number; courts are 11 to 14', () {
    expect(cat.cards.firstWhere((c) => c.id == 'the-fool').number, 0);
    expect(cat.cards.firstWhere((c) => c.id == 'five-of-cups').number, 5);
    expect(cat.cards.firstWhere((c) => c.id == 'king-of-swords').isCourt, isTrue);
    expect(cat.cards.firstWhere((c) => c.id == 'ten-of-swords').isCourt, isFalse);
    expect(cat.relations, isNotEmpty);
  });

  test('pair ids in relations.json are real cards', () {
    final ids = {for (final c in cat.cards) c.id};
    for (final p in rel['pairs']! as List) {
      expect(ids, containsAll([(p as List)[0], p[1]]));
    }
  });

  test('one card: nothing to read together', () {
    expect(tarotRelations([d('the-fool')], rel), isEmpty);
  });

  test('three cards: leading suit, Major share, no reversals, a classic pair', () {
    final out = tarotRelations([d('the-lovers'), d('two-of-cups'), d('three-of-cups')], rel);
    expect(out, contains(suitText('cups', 'many')));
    expect(out, contains('${(rel['reversed'] as Map)['none']}'));
    expect(out.any((s) => s.startsWith('The Lovers with Two of Cups')), isTrue);
    // Two then Three of Cups next to each other: the suit moves forward.
    expect(out.any((s) => s.startsWith('Two of Cups then Three of Cups')), isTrue);
    expect(out, isNot(contains(suitText('wands', 'missing'))), reason: 'missing suits only from five cards');
  });

  test('five cards: missing suits, repeated numbers, mostly reversed, Major share high', () {
    final out = tarotRelations([
      d('the-tower', rev: true),
      d('the-star', rev: true),
      d('death', rev: true),
      d('five-of-cups'),
      d('five-of-swords'),
    ], rel);
    expect(out, contains(suitText('wands', 'missing')));
    expect(out, contains(suitText('pentacles', 'missing')));
    expect(out, contains('${(rel['numbers'] as Map)['5']}'));
    expect(out, contains('${(rel['reversed'] as Map)['most']}'));
    expect(out, contains('${(rel['major'] as Map)['high']}'));
    expect(out.any((s) => s.startsWith('The Tower with The Star')), isTrue);
  });

  test('several court cards are called out once', () {
    final out = tarotRelations([d('page-of-wands'), d('queen-of-cups'), d('king-of-swords'), d('ace-of-pentacles'), d('the-sun')], rel);
    expect(out, contains('${rel['courts']}'));
  });

  test('five-card and Celtic Cross spreads compose with the cards-together notes', () {
    final q = TarotClassifier(cat.classifier).classify('Should I change jobs?');
    for (final (id, size) in [('five_card', 5), ('celtic_cross', 10)]) {
      final spread = cat.spreads.byId(id);
      expect(spread.positions, hasLength(size));
      final draws = TarotDealer(Random(3)).draw(cat.cards, size);
      final r = TarotComposer(cat.spreads, disclaimer: cat.disclaimer, relations: cat.relations).compose(draws: draws, spread: spread, question: q);
      expect(r.passages, hasLength(size));
      expect(r.together, isNotEmpty, reason: id);
      expect(r.actionNote, isNotEmpty);
    }
  });

  test('the assistant draws 5 and 10 cards and passes the notes to the model', () {
    for (final n in [1, 3, 5, 10]) {
      final res = tarotDraw(cat, 'my career this year', cards: n, rng: Random(n), now: DateTime(2026, 12, 1));
      expect(res.cards, hasLength(n));
      expect(res.text.contains('Reading the cards together'), n >= 3);
    }
    expect(tarotCountFor('do a celtic cross for me'), 10);
    expect(tarotCountFor('five card spread please'), 5);
    expect(tarotCountFor('past present future'), 3);
    expect(tarotCountFor('draw a card'), 1);
  });
}
