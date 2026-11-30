import 'package:flutter/material.dart';

import 'package:inkstone/data/local_store.dart';
import 'package:inkstone/router.dart';
import 'package:inkstone/theme/colors.dart';
import 'package:inkstone/theme/typography.dart';
import 'package:inkstone/widgets/widgets.dart';

/// "Talk to a master": honest coming-soon page. No fake profiles or bookings.
/// The switch is kept on this phone only; nothing is sent anywhere.
class MastersWaitlistScreen extends StatefulWidget {
  const MastersWaitlistScreen({super.key});

  static const interestKey = 'masters.waitlist.v1';

  @override
  State<MastersWaitlistScreen> createState() => _MastersWaitlistScreenState();
}

class _MastersWaitlistScreenState extends State<MastersWaitlistScreen> {
  bool? _on;

  @override
  void initState() {
    super.initState();
    LocalStore.instance.loadBool(MastersWaitlistScreen.interestKey).then((v) {
      if (mounted) setState(() => _on = v ?? false);
    });
  }

  Future<void> _set(bool v) async {
    setState(() => _on = v);
    await LocalStore.instance.saveBool(MastersWaitlistScreen.interestKey, v);
    if (mounted && v) showInkSnack(context, 'Noted. The app will show it here when masters open.');
  }

  @override
  Widget build(BuildContext context) => InkstoneScaffold(
    title: 'Talk to a master',
    showBack: true,
    fallbackRoute: Routes.readings,
    children: [
      InkstoneCard(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Real masters are coming soon', style: InkText.h2),
            const SizedBox(height: 6),
            Text(
              'Sometimes a reading leaves you unsure, or a decision is too big to make from an app. '
              'We are preparing video consultations with verified feng shui and BaZi practitioners in Singapore and Malaysia. '
              'It is not open yet, and no one is booked through the app today.',
              style: InkText.body(height: 1.5),
            ),
          ],
        ),
      ),
      InkstoneCard(
        title: 'What it will offer',
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            for (final t in const [
              'A video call with a verified practitioner about your home, chart or a decision.',
              'You choose what to share from the app (for example your BaZi or home reading).',
              'Remedies are suggestions only; you are never required to buy anything.',
            ])
              Padding(
                padding: const EdgeInsets.only(bottom: 6),
                child: Text('• $t', style: InkText.body(size: 15)),
              ),
          ],
        ),
      ),
      MergeSemantics(
        child: SwitchListTile(
          key: const Key('waitlist-switch'),
          contentPadding: EdgeInsets.zero,
          value: _on ?? false,
          activeThumbColor: AppColors.ink,
          activeTrackColor: AppColors.gold2,
          inactiveThumbColor: AppColors.ivory2,
          inactiveTrackColor: AppColors.field,
          trackOutlineColor: const WidgetStatePropertyAll(AppColors.goldEdge),
          title: Text('Let me know when it opens', style: InkText.body()),
          subtitle: Text('Saved on this phone only. Nothing is sent to us.', style: InkText.small),
          onChanged: _on == null ? null : _set,
        ),
      ),
      const SizedBox(height: 8),
      InkstoneCard(
        borderColor: AppColors.care,
        child: Text(
          'For health, money, legal or safety worries, please speak to a qualified professional. '
          'If you feel unsafe, contact local emergency services.',
          style: InkText.body(size: 15),
        ),
      ),
    ],
  );
}
