import 'package:flutter/material.dart';

import '../data/bazi_reading.dart';
import '../data/household.dart';
import '../theme/colors.dart';
import '../theme/typography.dart';
import 'example_badge.dart';
import 'gold_button.dart';
import 'inkstone_card.dart';

/// "In plain English": the BaZi reading in words, each part with the chart
/// fact it comes from. Shows the first parts, then "Read all".
class BaziReadingCard extends StatefulWidget {
  const BaziReadingCard({super.key, required this.person, this.now});
  final KuaPerson person;
  final DateTime? now;

  @override
  State<BaziReadingCard> createState() => _BaziReadingCardState();
}

class _BaziReadingCardState extends State<BaziReadingCard> {
  bool _all = false;

  @override
  Widget build(BuildContext context) => FutureBuilder<BaziTexts>(
    future: BaziTexts.load(),
    builder: (context, snap) {
      final t = snap.data;
      if (t == null) return const SizedBox.shrink();
      final r = t.compose(widget.person, now: widget.now);
      final parts = _all ? r.parts : r.parts.take(3).toList();
      return InkstoneCard(
        key: const Key('bazi-reading'),
        title: 'In plain English',
        source: SourceBadge.calculated,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(r.headline, style: InkText.body(weight: FontWeight.w600, height: 1.45)),
            for (final p in parts)
              Padding(
                padding: const EdgeInsets.only(top: 12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(p.title, style: InkText.body(weight: FontWeight.w600, color: AppColors.gold2)),
                    Text(p.text, style: InkText.body(height: 1.5)),
                    Text('Based on: ${p.basis}', style: InkText.caption),
                  ],
                ),
              ),
            if (r.parts.length > 3)
              LinkButton(
                key: const Key('bazi-reading-more'),
                label: _all ? 'Show less' : 'Read all ${r.parts.length} parts',
                center: false,
                onPressed: () => setState(() => _all = !_all),
              ),
            Text('For reflection and entertainment. A chart describes tendencies, not fate.', style: InkText.caption),
          ],
        ),
      );
    },
  );
}
