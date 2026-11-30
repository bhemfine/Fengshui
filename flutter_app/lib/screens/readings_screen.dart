import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:inkstone/ai/ai_settings.dart';
import 'package:inkstone/data/household.dart';
import 'package:inkstone/router.dart';
import 'package:inkstone/theme/colors.dart';
import 'package:inkstone/theme/typography.dart';
import 'package:inkstone/widgets/widgets.dart';

class ReadingsScreen extends StatelessWidget {
  const ReadingsScreen({super.key});

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<AiSettings?>(
    valueListenable: AiSettingsStore.instance.current,
    builder: (context, settings, _) => _build(context, settings?.configured ?? false),
  );

  Widget _build(BuildContext context, bool ai) {
    final rows = [
      (Icons.style_outlined, 'Tarot', 'Ask a question, draw one or three cards', Routes.tarot),
      (Icons.view_column_outlined, 'Your BaZi', 'Four pillars, in plain English', Routes.bazi),
      (Icons.brightness_7_outlined, 'Natal chart', 'Sun, Moon, rising sign and planets', Routes.natal),
      (Icons.calendar_month_outlined, 'Your year', 'Zodiac, Tai Sui and lucky lists', Routes.yearly),
      (Icons.event_available_outlined, 'Find a good date', 'Moving, wedding, signing, renovation', Routes.goodDates),
      (
        Icons.favorite_border,
        'Compatibility',
        '${shortName(mainUser)} and ${shortName(partner)}',
        Routes.compatibility,
      ),
      (
        Icons.forum_outlined,
        'Ask the Oracle',
        ai ? 'Chat about your year, home and cards' : 'Set up with your own AI key first',
        ai ? Routes.assistant : Routes.aiSettings,
      ),
      (Icons.back_hand_outlined, 'Palm reading', 'Example only — not a real reading yet', Routes.palm),
      (Icons.support_agent_outlined, 'Talk to a master', 'Coming soon', Routes.mastersWaitlist),
    ];
    return InkstoneScaffold(
      children: [
        const ScreenTitle(
          title: 'Readings',
          subtitle: 'Pick one. Each says where its answer comes from.',
        ),
        for (final r in rows)
          _NavRow(
            glyph: r.$1,
            title: r.$2,
            sub: r.$3,
            onTap: () => context.push(r.$4),
          ),
        const SizedBox(height: 12),
        Text(
          'Tarot, BaZi, Your year and Compatibility are worked out on this phone. Palm reading is still an example.',
          style: InkText.small,
        ),
      ],
    );
  }
}

class _NavRow extends StatelessWidget {
  const _NavRow({
    required this.glyph,
    required this.title,
    required this.sub,
    required this.onTap,
  });
  final IconData glyph;
  final String title;
  final String sub;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: 10),
    child: Semantics(
      button: true,
      label: '$title, $sub',
      child: Material(
        color: AppColors.cardFill,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(16),
          side: const BorderSide(color: AppColors.goldDim),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: ExcludeSemantics(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
              child: Row(
                children: [
                  Container(
                    width: 40,
                    height: 40,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      border: Border.all(color: AppColors.goldDim),
                    ),
                    child: Icon(glyph, size: 20, color: AppColors.gold2),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(title, style: InkText.display(size: 20)),
                        Text(
                          sub,
                          style: InkText.body(
                            size: 15,
                            color: AppColors.ivory2,
                          ),
                        ),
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
  );
}
