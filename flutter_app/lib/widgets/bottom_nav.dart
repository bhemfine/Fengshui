import 'package:flutter/material.dart';

import '../theme/colors.dart';
import '../theme/typography.dart';

class _NavItem {
  const _NavItem(this.label, this.icon);
  final String label;
  final IconData icon;
}

const _items = [
  _NavItem('Today', Icons.adjust),
  _NavItem('Home', Icons.home_outlined),
  _NavItem('Readings', Icons.style_outlined),
  _NavItem('Me', Icons.account_circle_outlined),
];

/// Tab bar: Today, Home, the raised "Ask" button (Ask the Oracle) in the
/// middle, Readings, Me. Champagne selected, ivory2 unselected.
class InkBottomNav extends StatelessWidget {
  const InkBottomNav({super.key, required this.currentIndex, required this.onTap, this.onAsk});

  final int currentIndex;
  final ValueChanged<int> onTap;

  /// The centre button. It opens Ask the Oracle on top; it is not a tab.
  final VoidCallback? onAsk;

  @override
  Widget build(BuildContext context) {
    // Material (not a decorated box) so the tap ripple is drawn on the bar.
    return Material(
      color: AppColors.navFill,
      shape: const Border(top: BorderSide(color: AppColors.goldDim)),
      child: SafeArea(
        top: false,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 64),
          child: IntrinsicHeight(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (var i = 0; i < _items.length; i++) ...[
                  if (i == 2) Expanded(child: _AskButton(onTap: onAsk)),
                  Expanded(child: _Tab(item: _items[i], selected: i == currentIndex, onTap: () => onTap(i))),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _Tab extends StatelessWidget {
  const _Tab({required this.item, required this.selected, required this.onTap});
  final _NavItem item;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final color = selected ? AppColors.goldHi : AppColors.ivory2;
    return Semantics(
      button: true,
      selected: selected,
      label: item.label,
      child: InkWell(
        onTap: onTap,
        child: ExcludeSemantics(
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            mainAxisSize: MainAxisSize.min,
            children: [
              const SizedBox(height: 8),
              Icon(item.icon,
                  size: 22,
                  color: color,
                  shadows: selected ? [Shadow(color: AppColors.gold2.withValues(alpha: 0.5), blurRadius: 4)] : null),
              const SizedBox(height: 3),
              // One line at any text size: large text shrinks to fit the tab.
              FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(item.label, maxLines: 1, style: InkText.tab.copyWith(color: color)),
              ),
              const SizedBox(height: 8),
            ],
          ),
        ),
      ),
    );
  }
}

/// The raised gold button in the middle of the bar.
class _AskButton extends StatelessWidget {
  const _AskButton({required this.onTap});
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) => Semantics(
    button: true,
    label: 'Ask the Oracle',
    child: InkResponse(
      key: const Key('nav-ask'),
      onTap: onTap,
      radius: 36,
      child: ExcludeSemantics(
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          mainAxisSize: MainAxisSize.min,
          children: [
            const SizedBox(height: 4),
            Container(
              width: 46,
              height: 46,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                gradient: const LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [AppColors.goldHi, AppColors.gold],
                ),
                boxShadow: [BoxShadow(color: AppColors.gold2.withValues(alpha: 0.45), blurRadius: 10)],
              ),
              child: const Icon(Icons.auto_awesome, size: 24, color: AppColors.ink),
            ),
            const SizedBox(height: 2),
            FittedBox(
              fit: BoxFit.scaleDown,
              child: Text('Ask', maxLines: 1, style: InkText.tab.copyWith(color: AppColors.goldHi)),
            ),
            const SizedBox(height: 4),
          ],
        ),
      ),
    ),
  );
}
