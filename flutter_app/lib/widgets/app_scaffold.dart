import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../theme/colors.dart';
import '../theme/typography.dart';
import 'example_badge.dart';
import 'sticky_cta.dart';

/// Transparent screen scaffold: optional top bar (back + title + Example),
/// scrolling body padded 20px, optional sticky CTA.
class InkstoneScaffold extends StatelessWidget {
  const InkstoneScaffold({
    super.key,
    this.title,
    this.showBack = false,
    this.example = false,
    this.actions = const [],
    required this.children,
    this.stickyCta,
    this.stickyNote,
    this.controller,
    this.padding = const EdgeInsets.fromLTRB(20, 8, 20, 28),
    this.fallbackRoute = '/today',
    this.overlay,
  });

  final String? title;
  final bool showBack;
  final bool example;
  final List<Widget> actions;
  final List<Widget> children;
  final Widget? stickyCta;
  final String? stickyNote;
  final ScrollController? controller;
  final EdgeInsetsGeometry padding;
  final String fallbackRoute;

  /// Painted above the body (e.g. StarBurst).
  final Widget? overlay;

  @override
  Widget build(BuildContext context) {
    final hasBar = title != null || showBack;
    final body = Column(
      children: [
        if (hasBar)
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 8, 20, 4),
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 48),
              child: Row(
                children: [
                  if (showBack) ...[
                    InkIconButton(
                      icon: Icons.chevron_left,
                      semanticLabel: 'Back',
                      onTap: () => context.canPop() ? context.pop() : context.go(fallbackRoute),
                    ),
                    const SizedBox(width: 4),
                  ],
                  Expanded(
                    child: Text(title ?? '',
                        style: InkText.topBar, maxLines: 1, overflow: TextOverflow.ellipsis),
                  ),
                  ...actions,
                  if (example) const ExampleBadge(),
                ],
              ),
            ),
          ),
        Expanded(
          child: ListView(
            controller: controller,
            padding: padding,
            children: children,
          ),
        ),
        // While typing, the keyboard and a tall footer would leave almost no
        // room for the form, so the footer steps aside until the keyboard closes.
        if (stickyCta != null && MediaQuery.viewInsetsOf(context).bottom == 0)
          StickyCta(note: stickyNote, child: stickyCta!),
      ],
    );
    return Scaffold(
      backgroundColor: Colors.transparent,
      body: SafeArea(
        bottom: stickyCta == null,
        child: overlay == null ? body : Stack(children: [body, Positioned.fill(child: overlay!)]),
      ),
    );
  }
}

/// 40px round icon button with hairline.
class InkIconButton extends StatelessWidget {
  const InkIconButton({super.key, required this.icon, required this.onTap, this.semanticLabel});

  final IconData icon;
  final VoidCallback? onTap;
  final String? semanticLabel;

  @override
  Widget build(BuildContext context) {
    // 40dp circle, 48dp touch target around it (Android minimum).
    final button = Semantics(
      button: true,
      enabled: onTap != null,
      label: semanticLabel,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: SizedBox(
          width: 48,
          height: 48,
          child: Center(
            child: Material(
              color: AppColors.iconFill,
              shape: const CircleBorder(side: BorderSide(color: AppColors.goldEdge)),
              child: InkWell(
                customBorder: const CircleBorder(),
                onTap: onTap,
                child: SizedBox(
                  width: 40,
                  height: 40,
                  child: Icon(icon, color: onTap == null ? AppColors.hint : AppColors.ivory, size: 22),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    return semanticLabel == null ? button : Tooltip(message: semanticLabel!, excludeFromSemantics: true, child: button);
  }
}

/// Snack with an Undo action, for single deletes (longer, so there is time to tap it).
void showUndoSnack(BuildContext context, String text, VoidCallback onUndo) {
  final m = ScaffoldMessenger.of(context);
  m.clearSnackBars();
  m.showSnackBar(SnackBar(
    content: Text(text),
    duration: const Duration(seconds: 6),
    action: SnackBarAction(label: 'Undo', textColor: AppColors.ink, onPressed: onUndo),
  ));
}

/// Snack helper: goldHi bar; clears any previous one.
void showInkSnack(BuildContext context, String text) {
  final m = ScaffoldMessenger.of(context);
  m.clearSnackBars();
  m.showSnackBar(SnackBar(content: Text(text), duration: const Duration(milliseconds: 2600)));
}
