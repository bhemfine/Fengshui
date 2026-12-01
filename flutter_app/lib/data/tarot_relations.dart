import 'tarot_reading.dart';

/// Reading the cards together, worked out on the phone: which suit leads or
/// is missing, how many Major Arcana, how many reversed, repeated numbers,
/// court cards, classic pairs and a suit moving forward in number.
/// Returns plain sentences; empty for a single card.
List<String> tarotRelations(List<TarotDrawn> draws, Map<String, Object?> rel) {
  final n = draws.length;
  if (n < 3 || rel.isEmpty) return const [];
  final out = <String>[];
  final suits = (rel['suits'] as Map?) ?? const {};
  final minors = draws.where((d) => !d.card.isMajor).toList();

  // Suits: a suit leads with 2 of 3, or at least 40% of a bigger spread.
  final counts = <String, int>{for (final s in suits.keys) '$s': 0};
  for (final d in minors) {
    counts[d.card.suit] = (counts[d.card.suit] ?? 0) + 1;
  }
  final need = n == 3 ? 2 : (n * 0.4).ceil();
  for (final e in counts.entries) {
    if (e.value >= need) out.add('${(suits[e.key] as Map?)?['many'] ?? ''}');
  }
  if (n >= 5) {
    for (final e in counts.entries) {
      if (e.value == 0) out.add('${(suits[e.key] as Map?)?['missing'] ?? ''}');
    }
  }

  // Major Arcana share.
  final major = (rel['major'] as Map?) ?? const {};
  final share = draws.where((d) => d.card.isMajor).length / n;
  out.add('${major[share > 0.5 ? 'high' : (share >= 0.3 ? 'mid' : 'low')] ?? ''}');

  // Reversals.
  final rev = (rel['reversed'] as Map?) ?? const {};
  final reversed = draws.where((d) => d.reversed).length;
  if (reversed > n / 2) out.add('${rev['most'] ?? ''}');
  if (reversed == 0) out.add('${rev['none'] ?? ''}');

  // Repeated numbers (Minor Arcana), then several court cards.
  final numbers = (rel['numbers'] as Map?) ?? const {};
  final byNumber = <int, int>{};
  for (final d in minors) {
    byNumber[d.card.number] = (byNumber[d.card.number] ?? 0) + 1;
  }
  var courtsSaid = false;
  for (final e in byNumber.entries) {
    if (e.value >= 2 && numbers['${e.key}'] != null) {
      out.add('${numbers['${e.key}']}');
      if (e.key >= 11) courtsSaid = true;
    }
  }
  final courts = minors.where((d) => d.card.isCourt).length;
  if (!courtsSaid && courts >= 3) out.add('${rel['courts'] ?? ''}');

  // Classic pairs anywhere in the spread.
  final ids = {for (final d in draws) d.card.id};
  for (final p in (rel['pairs'] as List? ?? const [])) {
    if (p is List && p.length >= 3 && ids.contains(p[0]) && ids.contains(p[1])) {
      final a = draws.firstWhere((d) => d.card.id == p[0]).card.name;
      final b = draws.firstWhere((d) => d.card.id == p[1]).card.name;
      out.add('$a with $b: ${p[2]}');
    }
  }

  // A suit moving forward in number between neighbours (first one only).
  final prog = '${rel['progression'] ?? ''}';
  for (var i = 0; i + 1 < n && prog.isNotEmpty; i++) {
    final a = draws[i].card, b = draws[i + 1].card;
    if (!a.isMajor && !b.isMajor && a.suit == b.suit && b.number > a.number && !a.isCourt && !b.isCourt) {
      out.add(prog.replaceAll('{a}', a.name).replaceAll('{b}', b.name));
      break;
    }
  }
  return [for (final s in out) if (s.trim().isNotEmpty) s.trim()];
}
