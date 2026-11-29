import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:inkstone/data/current_home.dart';
import 'package:inkstone/data/house_records.dart';
import 'package:inkstone/data/household.dart';
import 'package:inkstone/data/your_year.dart' show currentSolarYear;
import 'package:inkstone/router.dart';
import 'package:inkstone/theme/colors.dart';
import 'package:inkstone/theme/typography.dart';
import 'package:inkstone/widgets/house_save.dart';
import 'package:inkstone/widgets/floor_reading_section.dart';
import 'package:inkstone/widgets/widgets.dart';

class FloorResultScreen extends StatefulWidget {
  const FloorResultScreen({super.key});
  @override
  State<FloorResultScreen> createState() => _FloorResultScreenState();
}

class _FloorResultScreenState extends State<FloorResultScreen> {
  @override
  void initState() {
    super.initState();
    currentHome.addListener(_rebuild);
  }

  void _rebuild() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    currentHome.removeListener(_rebuild);
    super.dispose();
  }

  Future<void> _saveResult() async {
    final home = currentHome.value;
    final name = await showHouseNameDialog(
      context,
      title: 'Save this result',
      initial: defaultHouseName(home),
    );
    if (name == null) return;
    await saveHouseResult(name: name, home: home);
    if (mounted) showInkSnack(context, 'Saved $name');
  }

  @override
  Widget build(BuildContext context) {
    final home = currentHome.value;
    final year = currentSolarYear();
    return InkstoneScaffold(
      title: 'Your home reading',
      showBack: true,
      fallbackRoute: Routes.homeHub,
      example: home.example,
      actions: [savedHomesAction(context)],
      children: [
        Wrap(
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: 6,
          runSpacing: 4,
          children: [
            Text(
              '${home.label} · Faces ${home.facing.label} · Period ${home.period} · completed ${home.completionYear}'
              '${home.example ? ' (example; use Read my home for your own)' : ''}',
              style: InkText.small,
            ),
            const SourceBadge(label: SourceBadge.calculated),
          ],
        ),
        if (home.facing.isLineFacing)
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Text(
              'Facing is within 3° of a sector line: some schools use a replacement chart (not shown yet).',
              style: InkText.body(size: 14, color: AppColors.care),
            ),
          ),
        const SizedBox(height: 10),
        FloorReadingSection(
          key: ValueKey('${home.label}-${home.facingDegrees}-${home.planRotationDeg}'),
          home: home,
          people: [mainUser, partner],
        ),
        YearAfflictionsCard(year: year, title: '$year reno tips: directions to respect'),
        YearAfflictionsCard(year: year + 1, title: '${year + 1} (from Li Chun) for planning ahead'),
        const SizedBox(height: 12),
        MidnightButton(label: 'Save result', onPressed: _saveResult),
        const SizedBox(height: 10),
        ButtonRow(
          first: GhostButton(label: 'House check', onPressed: () => context.push(Routes.houseCheck)),
          second: GhostButton(label: 'Change plan', onPressed: () => context.push(Routes.floorUpload)),
        ),
        const SizedBox(height: 8),
        GhostButton(label: 'See optional remedies', onPressed: () => context.push(Routes.shop)),
      ],
    );
  }
}
