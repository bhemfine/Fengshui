import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:inkstone_engine/inkstone_engine.dart';

import 'package:inkstone/data/current_home.dart';
import 'package:inkstone/data/house_records.dart';
import 'package:inkstone/data/household.dart';
import 'package:inkstone/data/quick_check.dart';
import 'package:inkstone/data/your_year.dart' show currentSolarYear;
import 'package:inkstone/router.dart';
import 'package:inkstone/screens/quick_check_result_screen.dart' show FacingFitCard, PersonKuaCard;
import 'package:inkstone/screens/read_home_screen.dart';
import 'package:inkstone/theme/colors.dart';
import 'package:inkstone/theme/typography.dart';
import 'package:inkstone/widgets/floor_reading_section.dart';
import 'package:inkstone/widgets/house_save.dart';
import 'package:inkstone/widgets/widgets.dart';

/// Route extra for [HomeReadingScreen].
class HomeReadingArgs {
  const HomeReadingArgs({required this.input, this.recordId, this.autoSave = false, this.planRotationDeg = 0});
  final QuickCheckInput input;

  /// The saved draft or result this reading belongs to.
  final String? recordId;

  /// From Read my home: save the reading and make it the current home.
  final bool autoSave;
  final double planRotationDeg;
}

/// One reading for a home: period and facing, who it suits, the Flying Stars
/// grid on the plan, each person's directions and the year ahead. Replaces
/// the separate quick check result, floor reading and house check on the
/// main path. It is saved without asking (rename it from Home).
class HomeReadingScreen extends StatefulWidget {
  const HomeReadingScreen({super.key, required this.args});
  final HomeReadingArgs args;

  @override
  State<HomeReadingScreen> createState() => _HomeReadingScreenState();
}

class _HomeReadingScreenState extends State<HomeReadingScreen> {
  late CurrentHome _home;
  String? _savedName;
  String? _recordId;

  QuickCheckInput get q => widget.args.input;

  @override
  void initState() {
    super.initState();
    _recordId = widget.args.recordId;
    _home = currentHomeFromQuickCheck(q, planRotationDeg: widget.args.planRotationDeg);
    final cur = currentHome.value;
    // A saved reading reopened later keeps the plan rotation of the current home if it is the same place.
    if (!widget.args.autoSave && _sameHome(cur, _home)) _home = _home.copyWith(planRotationDeg: cur.planRotationDeg);
    // After the first frame: saving updates the current home, which other
    // widgets listen to, and that must not happen in the middle of a build.
    if (widget.args.autoSave) WidgetsBinding.instance.addPostFrameCallback((_) => _save());
    if (_recordId != null) {
      for (final r in houseRecords.value) {
        if (r.id == _recordId) _savedName = r.name;
      }
    }
  }

  static bool _sameHome(CurrentHome a, CurrentHome b) =>
      !a.example && a.label == b.label && (a.facingDegrees - b.facingDegrees).abs() < 0.01 && a.completionYear == b.completionYear;

  Future<void> _save() async {
    try {
      await setCurrentHome(_home);
      String? name;
      for (final r in houseRecords.value) {
        if (r.id == _recordId && !r.isDraft) name = r.name;
        if (r.id == _recordId && r.isDraft) name = r.name == 'Untitled home' ? null : r.name;
      }
      final rec = await saveHouseResult(id: _recordId, name: name ?? defaultHouseName(_home, input: q), home: _home, quickCheck: q);
      if (!mounted) return;
      setState(() {
        _recordId = rec.id;
        _savedName = rec.name;
      });
    } catch (_) {
      // The reading still shows; only the save failed.
      if (mounted) showInkSnack(context, 'Could not save this reading on the phone.');
    }
  }

  Future<void> _rename() async {
    final id = _recordId;
    if (id == null) return;
    final name = await showHouseNameDialog(context, title: 'Rename', initial: _savedName ?? defaultHouseName(_home, input: q));
    if (name == null) return;
    await renameHouseRecord(id, name);
    if (mounted) setState(() => _savedName = name.trim());
  }

  void _readAgain({bool samePlace = true}) {
    context.push(
      Routes.readHome,
      extra: ReadHomeArgs(
        sameHome: samePlace && _sameHome(currentHome.value, _home),
        prefill: QuickCheckPrefill(
          type: q.type,
          completionYear: q.completionYear,
          beforeLiChun: q.beforeLiChun,
          home: q.home,
          method: q.method,
          facings: q.facings,
          picked: [
            for (final (i, p) in household.value.indexed)
              if (q.people.any((x) => x.name == p.name && x.birth == p.birth)) i,
          ],
          extraPeople: [
            for (final p in q.people)
              if (!household.value.any((x) => x.name == p.name && x.birth == p.birth)) p,
          ],
          tenure: q.tenure,
          step: 1,
          planRotationDeg: _home.planRotationDeg,
        ),
        draftName: _savedName,
        replacesId: _recordId,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final period = q.period;
    final people = [for (final p in q.people) (p, p.kua)];
    final shared = people.length > 1 ? sharedGoodDirections([for (final p in people) p.$2]) : null;
    final year = currentSolarYear();
    final usePhoto = widget.args.autoSave || _sameHome(currentHome.value, _home);
    return InkstoneScaffold(
      title: 'Your home reading',
      showBack: true,
      fallbackRoute: Routes.homeHub,
      example: q.example,
      stickyCta: MidnightButton(
        key: const Key('hr-done'),
        label: 'Done',
        onPressed: () => context.go(Routes.homeHub),
      ),
      children: [
        InkstoneCard(
          title: _savedName ?? defaultHouseName(_home, input: q),
          source: SourceBadge.calculated,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                '${propertyLabel[q.type]} · completed ${q.completionYear} · Period ${period.period} · faces ${_home.facing.label}',
                style: InkText.body(),
              ),
              if (period.ambiguous)
                Text(
                  'The period changes in ${q.completionYear}. Without the month this assumes it was completed after Li Chun (4 Feb).',
                  style: InkText.body(size: 14, color: AppColors.care),
                ),
              if (q.home?.source != null) Text('From ${q.home!.source}', style: InkText.small),
              if (q.tenure != null) Text('${tenureLabel[q.tenure]} · read for the people who live here', style: InkText.small),
              if (_recordId != null)
                Row(
                  children: [
                    const Icon(Icons.check_circle_outline, size: 16, color: AppColors.good),
                    const SizedBox(width: 6),
                    Expanded(child: Text('Saved on this phone', style: InkText.small)),
                    LinkButton(key: const Key('hr-rename'), label: 'Rename', center: false, onPressed: _rename),
                  ],
                ),
            ],
          ),
        ),
        const SectionHeader(title: 'Who it suits'),
        for (final m in methodsToRead(q.method))
          if (q.facings[m] != null)
            FacingFitCard(methodLabel: facingMethodLabel[m]!, reading: facingFromDegrees(q.facings[m]!), people: people),
        if (q.method == FacingMethod.unsure)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text('Schools disagree on which opening counts for a flat, so both are shown.', style: InkText.small),
          ),
        if (shared != null)
          InkstoneCard(
            title: 'Good for everyone',
            child: Text(
              shared.isEmpty
                  ? 'No direction is good for everyone here (East and West groups). Use each person\'s own bed and desk directions below.'
                  : '${shared.map((d) => directionShort[d]).join(', ')}: good for everyone. Use these for a shared bed headboard or the main door.',
              style: InkText.body(),
            ),
          ),
        const SectionHeader(title: 'Around the home'),
        FloorReadingSection(
          key: ValueKey('${_home.facingDegrees}-${_home.planRotationDeg}-$usePhoto'),
          home: _home,
          people: q.people,
          usePlanPhoto: usePhoto,
        ),
        const SectionHeader(title: 'Each person'),
        for (final (p, k) in people) PersonKuaCard(person: p, kua: k),
        YearAfflictionsCard(year: year, title: '$year: directions to respect (and for renovation)'),
        YearAfflictionsCard(year: year + 1, title: '${year + 1} (from Li Chun) for planning ahead'),
        const SizedBox(height: 12),
        GhostButton(key: const Key('hr-people'), label: 'Change who lives here', icon: Icons.group_outlined, onPressed: _readAgain),
        const SizedBox(height: 8),
        ButtonRow(
          first: GhostButton(label: 'Home checklist', onPressed: () => context.push(Routes.homeChecklist)),
          second: GhostButton(label: 'Remedy ideas', onPressed: () => context.push(Routes.shop)),
        ),
        const SizedBox(height: 10),
        Text('For guidance and entertainment. Not medical, legal or financial advice.', style: InkText.small),
      ],
    );
  }
}
