import 'dart:io';

import 'package:flutter/material.dart';
import 'package:inkstone_engine/inkstone_engine.dart';

import '../data/current_home.dart';
import '../data/home_plan_store.dart';
import '../data/household.dart';
import '../data/sample_data.dart' show Palace;
import '../data/your_year.dart' show currentSolarYear;
import '../theme/colors.dart';
import '../theme/typography.dart';
import 'example_badge.dart';
import 'floor_element_card.dart';
import 'floor_plan_overlay.dart';
import 'hdb_scan.dart';
import 'inkstone_card.dart';
import 'gold_button.dart';
import 'term.dart';

/// The plan part of a home reading: the 3x3 Flying Stars grid (on the user's
/// own plan photo when there is one), what a tapped square means, the
/// floor-number note and placement tips for the people who live there.
///
/// Used by the merged home reading and by the older floor reading screen.
class FloorReadingSection extends StatefulWidget {
  const FloorReadingSection({
    super.key,
    required this.home,
    required this.people,
    this.usePlanPhoto = true,
  });

  final CurrentHome home;

  /// Who lives there; the first two drive the element notes.
  final List<KuaPerson> people;

  /// Show the saved plan photo (only right when [home] is the current home).
  final bool usePlanPhoto;

  @override
  State<FloorReadingSection> createState() => _FloorReadingSectionState();
}

class _FloorReadingSectionState extends State<FloorReadingSection> {
  final _scan = HdbScanController();
  int? _sel;
  SavedPlan? _saved;

  @override
  void initState() {
    super.initState();
    if (widget.usePlanPhoto) _loadPlan();
  }

  Future<void> _loadPlan() async {
    final p = await HomePlanStore.load();
    if (mounted) setState(() => _saved = p);
  }

  @override
  void dispose() {
    _scan.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final home = widget.home;
    final palaces = planPalaces(home);
    final tips = placementTips(home, currentSolarYear());
    final hasPhoto = widget.usePlanPhoto && _saved != null && _saved!.file.existsSync();
    final Palace? p;
    if (_sel == null) {
      p = null;
    } else if (hasPhoto) {
      final d = palacesInGridOrder(nearestPalace(home.facingDegrees))[_sel!];
      final stars = home.chart.palaces[d]!;
      p = Palace(
        direction: directionLong[d]!,
        mountain: stars.mountain,
        water: stars.facing,
        tip: palaceTip(stars, home.period),
      );
    } else {
      p = palaces[_sel!];
    }
    final charts = [for (final person in widget.people.take(2)) chartForPerson(person)];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (hasPhoto)
          FloorPlanOverlay(
            home: home,
            image: File(_saved!.file.path),
            selected: _sel,
            onZoneTap: (i) => setState(() => _sel = i),
          )
        else
          HdbScan(
            controller: _scan,
            palaces: palaces,
            selected: _sel,
            onZoneTap: (i) => setState(() => _sel = i),
            onScanComplete: () {},
          ),
        const SizedBox(height: 8),
        Term(
          english: 'Flying Stars',
          chinese: '飞星',
          meaning: 'energy in each area of the home',
          style: InkText.body(size: 14, color: AppColors.ivory2, height: 1.4),
        ),
        Text(
          'Period ${home.period} chart from the engine (mountain·water star). '
          '${home.chart.formations.isEmpty ? '' : 'Chart type: ${home.chart.formations.map(formationName).join(', ')}. '}'
          '${hasPhoto ? 'Your plan is shown with the facing palace at the bottom. ' : 'The plan drawing is a stylised 4-room layout. '}'
          'Tap any square for a tip.',
          style: InkText.small,
        ),
        InkstoneCard(
          child: Semantics(
            liveRegion: true,
            child: p == null
                ? Text('Tap a square on the plan to see what its number means.', style: InkText.body(height: 1.5))
                : Text.rich(
                    TextSpan(
                      children: [
                        TextSpan(text: '${p.direction} · ${p.mountain}·${p.water}', style: InkText.body(weight: FontWeight.w600)),
                        TextSpan(text: ' — ${p.tip}', style: InkText.body(height: 1.5)),
                      ],
                    ),
                  ),
          ),
        ),
        if (charts.isNotEmpty)
          FloorElementCard(
            floorRaw: home.floor,
            favourable: charts.first.favourableElements,
            unfavourable: unfavourableElements(charts.first),
            partnerFavourable: charts.length > 1 ? charts[1].favourableElements : const [],
          ),
        InkstoneCard(
          title: 'Placement tips',
          source: SourceBadge.calculated,
          child: Column(
            children: [
              for (final (i, t) in [for (final x in tips) (room: x.$1, text: x.$2, good: x.$3)].indexed)
                Container(
                  padding: const EdgeInsets.symmetric(vertical: 10),
                  decoration: BoxDecoration(
                    border: i == 0 ? null : const Border(top: BorderSide(color: AppColors.hairline)),
                  ),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      SizedBox(
                        width: 96,
                        child: Row(
                          children: [
                            Icon(t.good ? Icons.circle : Icons.change_history, size: 14, color: t.good ? AppColors.good : AppColors.care),
                            const SizedBox(width: 5),
                            Flexible(
                              child: Text(
                                t.good ? 'Good' : 'Take care',
                                style: InkText.body(size: 14, weight: FontWeight.w600, color: t.good ? AppColors.good : AppColors.care),
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Text.rich(
                          TextSpan(
                            children: [
                              TextSpan(text: t.room, style: InkText.body(weight: FontWeight.w600)),
                              TextSpan(text: ' — ${t.text}', style: InkText.body()),
                            ],
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
            ],
          ),
        ),
        if (!hasPhoto)
          LinkButton(
            label: 'Scan again',
            onPressed: () {
              setState(() => _sel = null);
              _scan.scan();
            },
          ),
      ],
    );
  }
}

/// BaZi chart for a person; an unknown birth time is read at noon with no hour pillar.
BaziChart chartForPerson(KuaPerson p) => computeBazi(
  birthLocal: p.timeKnown ? p.birth : DateTime(p.birth.year, p.birth.month, p.birth.day, 12),
  utcOffsetHours: singaporeUtcOffsetHours(p.birth),
  hourKnown: p.timeKnown,
);

String formationName(String f) => switch (f) {
  'wang_shan_wang_shui' => 'Prosperous Mountain and Water 旺山旺水',
  'shang_shan_xia_shui' => 'Reversed 上山下水',
  'double_facing' => 'Double stars at facing 双星到向',
  'double_sitting' => 'Double stars at sitting 双星到坐',
  'sum_of_ten_mountain' => 'Sum of ten (mountain) 合十',
  'sum_of_ten_facing' => 'Sum of ten (water) 合十',
  _ => f,
};
