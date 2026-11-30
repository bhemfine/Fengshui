import 'almanac.dart';
import 'bazi.dart';
import 'models.dart';
import 'stems_branches.dart';

/// Activities the almanac rates (the tags used by [dayOfficers]).
const dateActivities = ['moving_house', 'wedding', 'signing', 'renovation', 'travel', 'haircut'];

/// A day that suits [activity], with why, and anything to be careful about.
class DateCandidate {
  const DateCandidate({
    required this.date,
    required this.almanac,
    required this.score,
    required this.reasons,
    required this.cautions,
  });
  final DateTime date;
  final AlmanacDay almanac;

  /// 0-100, averaged over everyone taking part (HEURISTIC, like [dailyScore]).
  final int score;
  final List<String> reasons;
  final List<String> cautions;
}

/// Finds days between [from] and [to] (inclusive) that suit [activity] for
/// everyone in [people] (name and chart).
///
/// Rules, all from the Tong Shu almanac as used elsewhere in the engine:
/// - the Day Officer (建除十二神) must list the activity as good, and not as one to avoid;
/// - the day's branch must not clash (六冲) with anyone's birth-year or day branch;
/// - for big events (moving, wedding, signing, renovation) the day must not
///   clash with the year's Tai Sui branch (岁破, Year Breaker day);
/// - the rest are ranked by the average personal day score.
///
/// [weekendsOnly] keeps Saturdays and Sundays. At most [limit] days are returned, best first.
List<DateCandidate> findGoodDates({
  required String activity,
  required DateTime from,
  required DateTime to,
  required List<(String, BaziChart)> people,
  bool weekendsOnly = false,
  int limit = 10,
}) {
  final out = <DateCandidate>[];
  final big = const {'moving_house', 'wedding', 'signing', 'renovation'}.contains(activity);
  var d = DateTime(from.year, from.month, from.day);
  final end = DateTime(to.year, to.month, to.day);
  var guard = 0;
  while (!d.isAfter(end) && guard++ < 800) {
    final day = d;
    d = DateTime(d.year, d.month, d.day + 1);
    if (weekendsOnly && day.weekday != DateTime.saturday && day.weekday != DateTime.sunday) continue;
    final a = computeAlmanac(day);
    if (!a.goodFor.contains(activity) || a.avoid.contains(activity)) continue;
    final db = a.dayPillar.branch.index;
    final clashes = [
      for (final (name, c) in people)
        if (clashPartner(db) == c.year.branch.index || clashPartner(db) == c.day.branch.index) name,
    ];
    if (clashes.isNotEmpty) continue;
    final yearBranch = _yearBranchAt(day);
    if (big && clashPartner(db) == yearBranch) continue;

    final officer = dayOfficers[a.officerIndex];
    final reasons = <String>[
      'Day Officer ${officer.chinese} ${officer.pinyin} (${officer.english}): listed as good for this',
      if (people.isNotEmpty) 'No clash with ${_names([for (final p in people) p.$1])}\'s signs',
    ];
    final cautions = <String>[];
    for (final (name, c) in people) {
      final ub = c.year.branch.index;
      if (sixHarmonyPartner(db) == ub || inThreeHarmony(db, ub)) {
        reasons.add('The day\'s ${a.dayPillar.branch.animal} is in harmony with $name\'s ${c.year.branch.animal}');
      }
      if (!c.favourableElements.contains(a.dayPillar.stem.element)) {
        cautions.add('The day\'s element (${a.dayPillar.stem.element.english}) is not one $name needs');
      }
    }
    final score = people.isEmpty
        ? officer.baseScore
        : (people.map((p) => dailyScore(p.$2, day)).reduce((x, y) => x + y) / people.length).round();
    out.add(DateCandidate(date: day, almanac: a, score: score, reasons: reasons, cautions: cautions));
  }
  out.sort((a, b) => b.score != a.score ? b.score.compareTo(a.score) : a.date.compareTo(b.date));
  return out.take(limit).toList();
}

/// Days in the range whose branch clashes [chart]'s birth-year branch.
List<AlmanacDay> clashDays(BaziChart chart, DateTime from, DateTime to) {
  final out = <AlmanacDay>[];
  var d = DateTime(from.year, from.month, from.day);
  final end = DateTime(to.year, to.month, to.day);
  while (!d.isAfter(end)) {
    final a = computeAlmanac(d);
    if (clashPartner(a.dayPillar.branch.index) == chart.year.branch.index) out.add(a);
    d = DateTime(d.year, d.month, d.day + 1);
  }
  return out;
}

int _yearBranchAt(DateTime day) {
  // Year pillar switches at Li Chun; the chart at noon gives the right year.
  final c = computeBazi(birthLocal: DateTime(day.year, day.month, day.day, 12), utcOffsetHours: 8, hourKnown: false);
  return c.year.branch.index;
}

String _names(List<String> n) => switch (n.length) {
  0 => '',
  1 => n.first,
  2 => '${n[0]} and ${n[1]}',
  _ => '${n.sublist(0, n.length - 1).join(', ')} and ${n.last}',
};
