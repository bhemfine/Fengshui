import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../data/tarot_reading.dart';
import '../motion/motion.dart';
import '../theme/typography.dart';
import 'app_scaffold.dart' show showInkSnack;
import 'tarot_deck.dart' show TarotCardBack, TarotCardFront;

/// The cards the assistant drew, shown in the chat: a short shuffle of the
/// backs, then each card turns over in turn. Instant when the phone asks for
/// reduced motion. Tap a card for its name and place in the spread.
class TarotReveal extends StatefulWidget {
  const TarotReveal({super.key, required this.cards, this.animate = true});

  /// Each card with its position label ("Past", "Your card"...).
  final List<(TarotDrawn, String)> cards;

  /// False for answers loaded from history (shown face up at once).
  final bool animate;

  @override
  State<TarotReveal> createState() => _TarotRevealState();
}

class _TarotRevealState extends State<TarotReveal> with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(
    vsync: this,
    duration: Duration(milliseconds: 700 + (widget.cards.length > 3 ? 320 : 650) * widget.cards.length),
  );
  bool _started = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_started) return;
    _started = true;
    if (!widget.animate || reduceMotion(context)) {
      _c.value = 1;
    } else {
      _c.forward();
    }
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  /// 0 to 1 over the whole animation: the first part shuffles, then one flip per card.
  double get _shuffleEnd => 700 / (_c.duration!.inMilliseconds);

  double _flipOf(int i) {
    final n = widget.cards.length;
    final per = (1 - _shuffleEnd) / n;
    final start = _shuffleEnd + per * i;
    return ((_c.value - start) / per).clamp(0.0, 1.0);
  }

  @override
  Widget build(BuildContext context) {
    final cards = widget.cards;
    return Semantics(
      label: 'Cards drawn: ${[for (final (d, pos) in cards) '$pos, ${d.card.name}${d.reversed ? ' reversed' : ''}'].join('; ')}',
      child: AnimatedBuilder(
        animation: _c,
        builder: (context, _) {
          final shuffling = _c.value < _shuffleEnd;
          // Wraps onto more rows for the five-card and Celtic Cross spreads.
          return Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final (i, (d, pos)) in cards.indexed) ExcludeSemantics(child: _card(i, d, pos, shuffling)),
            ],
          );
        },
      ),
    );
  }

  Widget _card(int i, TarotDrawn d, String pos, bool shuffling) {
    // During the shuffle each back sways a little, out of step with the others.
    final t = _c.value / _shuffleEnd;
    final sway = shuffling ? math.sin((t * 3 + i * 0.7) * math.pi) * 6 : 0.0;
    final f = _flipOf(i);
    final angle = f * math.pi; // 0 = back, pi = face
    final showFace = angle > math.pi / 2;
    final card = SizedBox(
      width: 64,
      height: 101,
      child: showFace ? TarotCardFront(draw: d) : const TarotCardBack(),
    );
    return GestureDetector(
      key: Key('reveal-card-$i'),
      onTap: f < 1 ? null : () => showInkSnack(context, '$pos: ${d.card.name}${d.reversed ? ' (reversed)' : ''}'),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Transform.translate(
            offset: Offset(sway, shuffling ? -sway.abs() / 2 : 0),
            child: Transform(
              alignment: Alignment.center,
              transform: Matrix4.identity()
                ..setEntry(3, 2, 0.0015)
                ..rotateY(showFace ? angle - math.pi : angle),
              child: card,
            ),
          ),
          const SizedBox(height: 4),
          SizedBox(
            width: 70,
            child: Text(pos, textAlign: TextAlign.center, maxLines: 1, overflow: TextOverflow.ellipsis, style: InkText.caption),
          ),
        ],
      ),
    );
  }
}
