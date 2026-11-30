import 'package:flutter/material.dart';
import 'package:inkstone_engine/inkstone_engine.dart' as eng;

import 'package:inkstone/data/content_repo.dart';
import 'package:inkstone/data/household.dart';
import 'package:inkstone/router.dart';
import 'package:inkstone/theme/colors.dart';
import 'package:inkstone/theme/typography.dart';
import 'package:inkstone/widgets/floor_reading_section.dart' show chartForPerson;
import 'package:inkstone/widgets/widgets.dart';

const _activityLabels = {
  'moving_house': 'Moving in',
  'wedding': 'Wedding',
  'signing': 'Signing papers',
  'renovation': 'Starting renovation',
  'travel': 'Travel',
  'haircut': 'Haircut',
};

const _weekdays = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
const _months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];

/// Find a good date: pick what you are planning, when, and who it is for;
/// the almanac and everyone's charts are checked day by day on the phone.
class GoodDatesScreen extends StatefulWidget {
  const GoodDatesScreen({super.key, this.now, this.initialActivity});

  /// Fixed clock for tests.
  final DateTime? now;
  final String? initialActivity;

  @override
  State<GoodDatesScreen> createState() => _GoodDatesScreenState();
}

class _GoodDatesScreenState extends State<GoodDatesScreen> {
  late String _activity = widget.initialActivity ?? 'moving_house';
  int _days = 90;
  bool _weekends = false;
  final Set<int> _who = {0, 1};

  DateTime get _today {
    final n = widget.now ?? DateTime.now();
    return DateTime(n.year, n.month, n.day);
  }

  @override
  Widget build(BuildContext context) {
    final people = household.value;
    final picked = [
      for (final (i, p) in people.indexed)
        if (_who.contains(i)) (shortName(p), chartForPerson(p)),
    ];
    final from = _today.add(const Duration(days: 1));
    final to = _today.add(Duration(days: _days));
    final results = eng.findGoodDates(
      activity: _activity,
      from: from,
      to: to,
      people: picked,
      weekendsOnly: _weekends,
      limit: 8,
    );
    return InkstoneScaffold(
      title: 'Find a good date',
      showBack: true,
      fallbackRoute: Routes.today,
      children: [
        Text(
          'Checked day by day with the Tong Shu almanac (Day Officers and clashes) and each person\'s BaZi. For guidance; practical needs come first.',
          style: InkText.small,
        ),
        FieldBlock(
          label: 'What are you planning?',
          child: ChoicePills<String>(
            options: [for (final a in eng.dateActivities) (a, _activityLabels[a] ?? a)],
            selected: _activity,
            onSelected: (a) => setState(() => _activity = a),
          ),
        ),
        FieldBlock(
          label: 'When?',
          child: ChoicePills<int>(
            options: const [(30, 'Next 30 days'), (90, 'Next 3 months'), (180, 'Next 6 months'), (365, 'Next 12 months')],
            selected: _days,
            onSelected: (d) => setState(() => _days = d),
          ),
        ),
        FieldBlock(
          label: 'Who is it for?',
          hint: 'Days that clash with anyone ticked are left out.',
          child: ChoicePills<int>(
            options: [for (final (i, p) in people.indexed) (i, shortName(p))],
            selected: null,
            isSelected: _who.contains,
            onSelected: (i) => setState(() => _who.contains(i) ? (_who.length > 1 ? _who.remove(i) : null) : _who.add(i)),
          ),
        ),
        SwitchListTile(
          key: const Key('gd-weekends'),
          contentPadding: EdgeInsets.zero,
          value: _weekends,
          activeThumbColor: AppColors.ink,
          activeTrackColor: AppColors.gold2,
          inactiveThumbColor: AppColors.ivory2,
          inactiveTrackColor: AppColors.field,
          trackOutlineColor: const WidgetStatePropertyAll(AppColors.goldEdge),
          title: Text('Weekends only', style: InkText.body()),
          onChanged: (v) => setState(() => _weekends = v),
        ),
        SectionHeader(title: results.isEmpty ? 'No good day found' : 'Best days'),
        if (results.isEmpty)
          Text(
            'Nothing in this window suits ${_activityLabels[_activity]!.toLowerCase()} for everyone ticked. Try a longer window, or not only weekends.',
            style: InkText.body(),
          ),
        for (final (i, d) in results.indexed) _DateCard(key: Key('gd-$i'), c: d),
      ],
    );
  }
}

class _DateCard extends StatelessWidget {
  const _DateCard({super.key, required this.c});
  final eng.DateCandidate c;

  @override
  Widget build(BuildContext context) {
    final d = c.date;
    final hours = c.almanac.luckyHourBranches.map((b) => b.pinyin).join(', ');
    return FutureBuilder<AppContent>(
      future: ContentRepo.load(),
      builder: (context, snap) => InkstoneCard(
        title: '${_weekdays[d.weekday - 1]} ${d.day} ${_months[d.month - 1]} ${d.year}',
        source: SourceBadge.calculated,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Day ${c.almanac.dayPillar.chinese} ${c.almanac.dayPillar.pinyin} · score ${c.score}',
              style: InkText.body(weight: FontWeight.w600, color: AppColors.gold2),
            ),
            for (final r in c.reasons) Text('• $r', style: InkText.body(size: 15, color: AppColors.good)),
            for (final w in c.cautions) Text('• $w', style: InkText.body(size: 15, color: AppColors.care)),
            if (hours.isNotEmpty) Text('Good hours: $hours', style: InkText.small),
          ],
        ),
      ),
    );
  }
}
