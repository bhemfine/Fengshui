import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:inkstone_engine/inkstone_engine.dart' show propertyLabel;

import 'package:inkstone/data/current_home.dart';
import 'package:inkstone/data/house_records.dart';
import 'package:inkstone/router.dart';
import 'package:inkstone/screens/home_reading_screen.dart';
import 'package:inkstone/screens/read_home_screen.dart';
import 'package:inkstone/theme/colors.dart';
import 'package:inkstone/theme/typography.dart';
import 'package:inkstone/widgets/widgets.dart';

/// Open a saved reading or continue a draft (Home hub, Saved homes).
Future<void> openHouseRecord(BuildContext context, HouseRecord r) async {
  if (r.isDraft) {
    await context.push(
      Routes.readHome,
      extra: ReadHomeArgs(prefill: r.draft, draftId: r.id, draftName: r.name),
    );
    return;
  }
  final q = r.quickCheck;
  if (q != null) {
    await context.push(
      Routes.homeReading,
      extra: HomeReadingArgs(input: q, recordId: r.id, planRotationDeg: r.home?.planRotationDeg ?? 0),
    );
    return;
  }
  // Older results saved from the floor reading have no inputs: show that home.
  if (r.home != null && !r.home!.example) await setCurrentHome(r.home!);
  if (context.mounted) await context.push(Routes.floorResult);
}

/// The Home tab: your home, its latest reading, drafts and saved homes, and
/// one way in: Read my home. (Before, this tab opened on the floor-plan form.)
class HomeHubScreen extends StatelessWidget {
  const HomeHubScreen({super.key});

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<List<HouseRecord>>(
    valueListenable: houseRecords,
    builder: (context, records, _) => ValueListenableBuilder<CurrentHome>(
      valueListenable: currentHome,
      builder: (context, home, _) => _build(context, records, home),
    ),
  );

  Widget _build(BuildContext context, List<HouseRecord> records, CurrentHome home) {
    final drafts = records.where((r) => r.isDraft).toList();
    final results = records.where((r) => !r.isDraft).toList();
    final hasHome = !home.example;
    HouseRecord? latest;
    for (final r in results) {
      if (r.home != null && r.home!.label == home.label && (r.home!.facingDegrees - home.facingDegrees).abs() < 0.01) {
        latest = r;
        break;
      }
    }
    return InkstoneScaffold(
      children: [
        const ScreenTitle(title: 'Home', subtitle: 'Read a home for the people who live there.'),
        if (hasHome)
          InkstoneCard(
            key: const Key('hub-current'),
            title: latest?.name ?? home.label,
            source: SourceBadge.calculated,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '${home.type == null ? '' : '${propertyLabelFor(home)} · '}faces ${home.facing.label} · Period ${home.period}',
                  style: InkText.body(),
                ),
                if (latest?.summary != null) Text(latest!.summary!, style: InkText.small),
                const SizedBox(height: 8),
                GhostButton(
                  key: const Key('hub-open-reading'),
                  label: 'Open the reading',
                  onPressed: () => latest != null ? openHouseRecord(context, latest) : context.push(Routes.floorResult),
                ),
              ],
            ),
          )
        else
          InkstoneCard(
            key: const Key('hub-empty'),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('No home read yet', style: InkText.h2),
                const SizedBox(height: 4),
                Text(
                  'Four short steps: where it is, who lives there, which way it faces, and a floor plan if you have one. '
                  'About two minutes. Everything stays on this phone.',
                  style: InkText.body(size: 15),
                ),
              ],
            ),
          ),
        const SizedBox(height: 12),
        MidnightButton(
          key: const Key('hub-read'),
          label: hasHome ? 'Read another home' : 'Read my home',
          icon: Icons.home_outlined,
          onPressed: () => context.push(Routes.readHome),
        ),
        if (drafts.isNotEmpty) ...[
          const SectionHeader(title: 'Not finished'),
          for (final d in drafts.take(2))
            _RecordRow(
              key: Key('hub-draft-${d.id}'),
              icon: Icons.edit_note,
              title: d.name,
              sub: 'Continue at step ${((d.draft?.step ?? 0) + 1).clamp(1, 4)} of 4',
              onTap: () => openHouseRecord(context, d),
            ),
        ],
        if (results.isNotEmpty) ...[
          const SectionHeader(title: 'Saved readings'),
          for (final r in results.take(3))
            _RecordRow(
              key: Key('hub-result-${r.id}'),
              icon: Icons.bookmark_border,
              title: r.name,
              sub: r.summary ?? '',
              onTap: () => openHouseRecord(context, r),
            ),
        ],
        if (records.length > 3 || drafts.length > 2)
          LinkButton(key: const Key('hub-all'), label: 'All saved homes', onPressed: () => context.push(Routes.savedHomes)),
        const SectionHeader(title: 'Tools'),
        _RecordRow(
          icon: Icons.explore_outlined,
          title: 'Compass',
          sub: 'Take a bearing at a door',
          onTap: () => context.push(Routes.directionCalculator),
        ),
        _RecordRow(
          icon: Icons.checklist,
          title: 'Home checklist',
          sub: 'HDB, condo and landed: what to look at',
          onTap: () => context.push(Routes.homeChecklist),
        ),
        if (hasHome)
          _RecordRow(
            icon: Icons.map_outlined,
            title: 'Floor plan and facing',
            sub: 'Change the plan photo or nudge the facing',
            onTap: () => context.push(Routes.floorUpload),
          )
        else
          _RecordRow(
            icon: Icons.visibility_outlined,
            title: 'See an example reading',
            sub: 'An example 4-room HDB in Tampines',
            onTap: () => context.push(Routes.floorResult),
          ),
      ],
    );
  }
}

String propertyLabelFor(CurrentHome h) => h.type == null ? '' : (propertyLabel[h.type] ?? '');

class _RecordRow extends StatelessWidget {
  const _RecordRow({super.key, required this.icon, required this.title, required this.sub, required this.onTap});
  final IconData icon;
  final String title;
  final String sub;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: 8),
    child: Semantics(
      button: true,
      label: '$title. $sub',
      child: Material(
        color: AppColors.cardFill,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14), side: const BorderSide(color: AppColors.goldDim)),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: ExcludeSemantics(
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 56),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                child: Row(
                  children: [
                    Icon(icon, color: AppColors.gold2, size: 22),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(title, style: InkText.body(weight: FontWeight.w600), maxLines: 2, overflow: TextOverflow.ellipsis),
                          if (sub.isNotEmpty) Text(sub, style: InkText.small, maxLines: 2, overflow: TextOverflow.ellipsis),
                        ],
                      ),
                    ),
                    const Icon(Icons.chevron_right, color: AppColors.gold),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    ),
  );
}
