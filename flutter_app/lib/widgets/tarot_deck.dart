import 'dart:async';
import 'dart:math';

import 'package:flutter/material.dart';

import '../data/tarot_art.dart';
import '../data/tarot_reading.dart';
import '../motion/motion.dart';
import '../theme/colors.dart';
import '../theme/typography.dart';

enum TarotPhase { idle, shuffling, arc, flipping, revealed }

/// Drive the deck from a screen: prepare draws, then shuffle / reset.
///
/// Pending cards and the desired phase live on the controller, not only on
/// [State]. If the widget is remounted mid-shuffle (a new State starts at
/// idle), the new State is rehydrated and can still be forced to the pickable
/// fan. Animation is cosmetic; [forceToArc] is the source of truth for
/// "the cards are ready to pick".
class TarotDeckController extends ChangeNotifier {
  _TarotDeckState? _s;
  List<TarotDrawn> _pending = const [];
  TarotPhase _desired = TarotPhase.idle;

  TarotPhase get phase => _s?._phase ?? _desired;
  bool get isAttached => _s != null;
  int get pickedCount => _s?._picked.length ?? 0;
  bool get hasPending => _pending.isNotEmpty;

  /// Cards to reveal, in pick order. Call before [shuffle].
  void prepare(List<TarotDrawn> draws) {
    _pending = List.of(draws);
    _s?._prepare(draws);
  }

  /// Start the cosmetic shuffle. Does not have to complete for a draw
  /// to become pickable — the parent should also call [forceToArc].
  void shuffle() {
    _desired = TarotPhase.shuffling;
    _s?._shuffle();
  }

  void reset() {
    _desired = TarotPhase.idle;
    _pending = const [];
    _s?._reset();
  }

  /// Jump to the pickable fan from any pre-reveal phase, including a
  /// remounted State that has gone back to idle. Safe to call repeatedly.
  void forceToArc() {
    _desired = TarotPhase.arc;
    _s?._forceToArc();
  }

  /// If a shuffle animation never finished, jump to the pickable arc.
  void completeShuffleIfStuck() => forceToArc();

  /// If a flip animation never finished, complete the current pick.
  void completeFlipIfStuck() => _s?._completeFlipIfStuck();

  void _attach(_TarotDeckState s) {
    _s = s;
    if (_pending.isNotEmpty) {
      s._pending = List.of(_pending);
    }
    // setState is not legal during the new State's initState, so sync
    // the visual phase on the next frame.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_s != s || !s.mounted) return;
      if (_pending.isEmpty) return;
      if (_desired == TarotPhase.arc ||
          _desired == TarotPhase.flipping ||
          _desired == TarotPhase.revealed) {
        if (_desired != TarotPhase.revealed) {
          s._forceToArc();
        }
      } else if (_desired == TarotPhase.shuffling) {
        s._shuffle();
      }
    });
  }

  void _detach(_TarotDeckState s) {
    if (_s == s) _s = null;
  }
}

/// A fan of backs (seven, or more for big spreads): shuffle orbit → arc →
/// tap until the prepared spread is filled.
class TarotDeck extends StatefulWidget {
  const TarotDeck({
    super.key,
    this.controller,
    this.onRevealed,
    this.onPhaseChanged,
    this.height = 280,
    this.cardCount = 7,
  });

  /// How many backs to fan out; at least the number of cards to pick.
  final int cardCount;

  final TarotDeckController? controller;
  final ValueChanged<List<TarotDrawn>>? onRevealed;
  final ValueChanged<TarotPhase>? onPhaseChanged;
  final double height;

  /// Tests can set this to [Duration.zero] (or any short value) to simulate
  /// a device whose animation scale is off. Cleared in test tearDown.
  static Duration? debugDuration;

  @override
  State<TarotDeck> createState() => _TarotDeckState();
}

class _TarotDeckState extends State<TarotDeck> with TickerProviderStateMixin {
  int get _n => max(widget.cardCount, max(3, _pending.length));
  late final AnimationController _orbit = AnimationController(
    vsync: this,
    duration: Motion.tarotShuffle,
  );
  late final AnimationController _settle = AnimationController(
    vsync: this,
    duration: Motion.tarotSettle,
  );
  late final AnimationController _flip = AnimationController(
    vsync: this,
    duration: Motion.tarotFlip,
  );
  TarotPhase _phase = TarotPhase.idle;
  List<TarotDrawn> _pending = const [];
  final _picked = <int, TarotDrawn>{};
  final _order = <int>[];
  Timer? _arcFallback;
  Timer? _flipFallback;
  Timer? _settleFallback;

  @override
  void initState() {
    super.initState();
    widget.controller?._attach(this);
  }

  @override
  void didUpdateWidget(covariant TarotDeck old) {
    super.didUpdateWidget(old);
    if (old.controller != widget.controller) {
      old.controller?._detach(this);
      widget.controller?._attach(this);
    }
  }

  @override
  void dispose() {
    widget.controller?._detach(this);
    _arcFallback?.cancel();
    _flipFallback?.cancel();
    _settleFallback?.cancel();
    _orbit.dispose();
    _settle.dispose();
    _flip.dispose();
    super.dispose();
  }

  bool get _skipMotion {
    if (!mounted) return true;
    if (reduceMotion(context)) return true;
    if (MediaQuery.maybeDisableAnimationsOf(context) ?? false) return true;
    if (!TickerMode.valuesOf(context).enabled) return true;
    return false;
  }

  Duration get _orbitDur =>
      _orbit.duration ?? TarotDeck.debugDuration ?? Motion.tarotShuffle;

  void _applyDebugDuration() {
    final d = TarotDeck.debugDuration;
    if (d == null) return;
    _orbit.duration = d;
    _settle.duration = d;
    _flip.duration = d;
  }

  void _setPhase(TarotPhase p) {
    if (!mounted) return;
    setState(() => _phase = p);
    widget.onPhaseChanged?.call(p);
  }

  void _prepare(List<TarotDrawn> draws) {
    _pending = List.of(draws);
  }

  void _reset() {
    _arcFallback?.cancel();
    _flipFallback?.cancel();
    _settleFallback?.cancel();
    _orbit.stop();
    _settle.stop();
    _flip.stop();
    _orbit.value = 0;
    _settle.value = 0;
    _flip.value = 0;
    _picked.clear();
    _order.clear();
    _setPhase(TarotPhase.idle);
  }

  /// Land on the pickable fan. Does not require [_phase] to be shuffling,
  /// so a remounted idle State can still recover.
  void _forceToArc() {
    if (!mounted) return;
    final stored = widget.controller?._pending ?? const <TarotDrawn>[];
    if (_pending.isEmpty && stored.isNotEmpty) {
      _pending = List.of(stored);
    }
    if (_pending.isEmpty) return;
    if (_phase == TarotPhase.flipping || _phase == TarotPhase.revealed) {
      return;
    }
    _arcFallback?.cancel();
    _arcFallback = null;
    _orbit.stop();
    if (_phase != TarotPhase.arc) {
      _setPhase(TarotPhase.arc);
    }
    _snapOrRunSettle();
  }

  void _snapOrRunSettle() {
    if (!mounted) return;
    _settleFallback?.cancel();
    if (_skipMotion || (_settle.duration ?? Duration.zero) == Duration.zero) {
      _settle.value = 1;
      return;
    }
    _settle.forward(from: 0);
    // If tickers are muted after we start, snap the fan open so the
    // cards are not left stacked on one spot (which looks like idle).
    _settleFallback = Timer(
      (_settle.duration ?? Motion.tarotSettle) +
          const Duration(milliseconds: 200),
      () {
        if (!mounted) return;
        if (_phase == TarotPhase.arc && _settle.value < 1) {
          _settle.value = 1;
          setState(() {});
        }
      },
    );
  }

  void _shuffle() {
    // Do not bounce through idle: that made the parent rebuild the setup
    // panel and could remount this State, leaving the screen stuck on
    // "Shuffling..." with a fresh idle deck.
    final stored = widget.controller?._pending ?? const <TarotDrawn>[];
    if (_pending.isEmpty && stored.isNotEmpty) {
      _pending = List.of(stored);
    }
    if (_pending.isEmpty) return;
    if (_phase == TarotPhase.arc ||
        _phase == TarotPhase.flipping ||
        _phase == TarotPhase.revealed) {
      return;
    }
    _arcFallback?.cancel();
    _flipFallback?.cancel();
    _settleFallback?.cancel();
    _orbit.stop();
    _settle.stop();
    _flip.stop();
    _orbit.value = 0;
    _settle.value = 0;
    _flip.value = 0;
    _picked.clear();
    _order.clear();
    _applyDebugDuration();
    if (_skipMotion) {
      _forceToArc();
      return;
    }
    _setPhase(TarotPhase.shuffling);
    _orbit
        .forward(from: 0)
        .then(
          (_) {
            if (mounted && _phase == TarotPhase.shuffling) _forceToArc();
          },
          onError: (_) {
            if (mounted && _phase == TarotPhase.shuffling) _forceToArc();
          },
        );
    _arcFallback = Timer(_orbitDur + const Duration(milliseconds: 400), () {
      if (mounted && _phase == TarotPhase.shuffling) _forceToArc();
    });
  }

  void _completeFlipIfStuck() {
    if (!mounted) return;
    if (_phase == TarotPhase.flipping) _finishFlip();
  }

  void _finishFlip() {
    if (!mounted) return;
    _flipFallback?.cancel();
    _flipFallback = null;
    if (_phase != TarotPhase.flipping) return;
    _flip.stop();
    if (_flip.value < 1) {
      _flip.value = 1;
    }
    if (_picked.length >= _pending.length) {
      _setPhase(TarotPhase.revealed);
      widget.onRevealed?.call([for (final k in _order) _picked[k]!]);
    } else {
      _setPhase(TarotPhase.arc);
    }
  }

  void _pick(int i) {
    if (_phase != TarotPhase.arc && _phase != TarotPhase.revealed) return;
    if (_phase == TarotPhase.revealed) return;
    if (_picked.containsKey(i)) return;
    if (_picked.length >= _pending.length || _pending.isEmpty) return;
    final drawn = _pending[_picked.length];
    setState(() {
      _picked[i] = drawn;
      _order.add(i);
    });
    _setPhase(TarotPhase.flipping);
    _applyDebugDuration();
    if (_skipMotion) {
      _flip.value = 1;
      _finishFlip();
      return;
    }
    _flip
        .forward(from: 0)
        .then(
          (_) {
            if (mounted && _phase == TarotPhase.flipping) _finishFlip();
          },
          onError: (_) {
            if (mounted && _phase == TarotPhase.flipping) _finishFlip();
          },
        );
    _flipFallback?.cancel();
    _flipFallback = Timer(
      (_flip.duration ?? Motion.tarotFlip) + const Duration(milliseconds: 400),
      _completeFlipIfStuck,
    );
  }

  (Offset, double) _arc(int i) {
    final n = _n;
    if (n <= 7) {
      final o = i - (n - 1) / 2;
      final step = min(44.0, 264.0 / (n - 1));
      return (Offset(o * step, o.abs() * 48 / (n - 1)), o * (42 / (n - 1)) * pi / 180);
    }
    // Big spreads: two fans, one above the other, so each card keeps a wide
    // strip to tap.
    final perRow = (n / 2).ceil();
    final row = i ~/ perRow;
    final o = i % perRow - (perRow - 1) / 2;
    final k = _bigScale;
    return (Offset(o * 44 * k, (row == 0 ? -64 : 64) * k + o.abs() * 6 * k), o * 5 * pi / 180);
  }

  /// Cards shrink a little in the two-fan layout to fit the deck height.
  double get _bigScale => _n <= 7 ? 1.0 : min(1.0, (widget.height - 8) / 256);

  @override
  Widget build(BuildContext context) {
    final rm = reduceMotion(context);
    return SizedBox(
      height: widget.height,
      child: AnimatedBuilder(
        animation: Listenable.merge([_orbit, _settle, _flip]),
        builder: (context, _) {
          return Stack(
            alignment: Alignment.center,
            clipBehavior: Clip.none,
            children: [
              if (_phase == TarotPhase.shuffling && !rm)
                Container(
                  width: 260,
                  height: 260,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    border: Border.all(
                      color: AppColors.gold.withValues(alpha: 0.5),
                    ),
                  ),
                ),
              for (var i = 0; i < _n; i++)
                if (!_order.contains(i)) _buildCard(i, rm),
              for (final i in _order) _buildCard(i, rm),
            ],
          );
        },
      ),
    );
  }

  Widget _buildCard(int i, bool rm) {
    Offset pos;
    double rot = 0;
    double scale = 1;
    double opacity = 1;
    double angle = 0;
    final drawn = _picked[i];
    final isLatest =
        _order.isNotEmpty && _order.last == i && _phase == TarotPhase.flipping;
    final alreadyFront = drawn != null && !isLatest;
    switch (_phase) {
      case TarotPhase.idle:
        pos = Offset(i * 0.6, -i * 0.6);
      case TarotPhase.shuffling:
        final k = _orbit.value;
        final a = k * pi * 4 + i * (pi * 2 / _n);
        final rad = 60 * sin(k * pi);
        pos = Offset(cos(a) * rad, sin(a) * rad * 0.5);
        rot = a * 20 * pi / 180;
      case TarotPhase.arc:
        final (p, r) = _arc(i);
        final s = Curves.ease.transform(_settle.value);
        pos = Offset.lerp(Offset.zero, p, s)!;
        rot = r * s;
        if (alreadyFront) {
          angle = pi;
        }
      case TarotPhase.flipping:
      case TarotPhase.revealed:
        final (p, r) = _arc(i);
        if (isLatest) {
          final m = rm
              ? 1.0
              : const Interval(
                  0,
                  0.4,
                  curve: Curves.ease,
                ).transform(_flip.value);
          pos = Offset.lerp(
            p,
            Offset(0, -10.0 * (_pending.length == 1 ? 1 : 0)),
            m,
          )!;
          rot = r * (1 - m);
          scale = 1 + 0.12 * m;
          angle = rm
              ? pi
              : const Interval(
                      0.4,
                      1,
                      curve: Motion.flip,
                    ).transform(_flip.value) *
                    pi;
        } else if (drawn != null) {
          pos = p;
          rot = r;
          angle = pi;
        } else {
          pos = p;
          rot = r;
          if (_phase == TarotPhase.revealed) opacity = 0.12;
        }
    }

    final showFront = (angle > pi / 2 || alreadyFront) && drawn != null;
    Widget face;
    if (rm && (isLatest || alreadyFront)) {
      face = AnimatedSwitcher(
        duration: const Duration(milliseconds: 300),
        child: showFront
            ? TarotCardFront(key: ValueKey('f$i'), draw: drawn)
            : const TarotCardBack(key: ValueKey('b')),
      );
    } else {
      final m = Matrix4.identity()
        ..setEntry(3, 2, 0.0012)
        ..rotateY(showFront ? (isLatest ? angle - pi : 0) : angle);
      face = Transform(
        alignment: Alignment.center,
        transform: m,
        child: showFront ? TarotCardFront(draw: drawn) : const TarotCardBack(),
      );
    }

    return Transform.translate(
      offset: pos,
      child: Transform.rotate(
        angle: rot,
        child: Transform.scale(
          scale: scale * _bigScale,
          child: AnimatedOpacity(
            opacity: opacity,
            duration: Duration(milliseconds: rm ? 200 : 500),
            child: Semantics(
              button: _phase == TarotPhase.arc && !_picked.containsKey(i),
              label: 'Card ${i + 1}',
              child: GestureDetector(
                key: Key('tarot-pick-$i'),
                behavior: HitTestBehavior.opaque,
                onTap: _phase == TarotPhase.arc ? () => _pick(i) : null,
                child: SizedBox(width: 76, height: 120, child: face),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// The back of a tarot card (shared art).
class TarotCardBack extends StatelessWidget {
  const TarotCardBack({super.key});

  @override
  Widget build(BuildContext context) => Container(
    decoration: BoxDecoration(
      borderRadius: BorderRadius.circular(9),
      border: Border.all(color: AppColors.gold.withValues(alpha: 0.7)),
      boxShadow: const [
        BoxShadow(
          color: Color(0x80000000),
          blurRadius: 16,
          offset: Offset(0, 6),
        ),
      ],
    ),
    clipBehavior: Clip.antiAlias,
    child: Image.asset(
      TarotArt.backAsset,
      fit: BoxFit.cover,
      errorBuilder: (_, __, ___) => const ColoredBox(color: Color(0xFF0F1636)),
    ),
  );
}

/// The face of a drawn card, upright or reversed, with its name.
class TarotCardFront extends StatelessWidget {
  const TarotCardFront({super.key, required this.draw});
  final TarotDrawn draw;

  @override
  Widget build(BuildContext context) {
    final art = Image.asset(
      TarotArt.assetFor(draw.card.id),
      fit: BoxFit.cover,
      width: 76,
      height: 120,
      errorBuilder: (_, __, ___) => const ColoredBox(color: Color(0xFF0F1636)),
    );
    return Container(
      decoration: BoxDecoration(
        color: const Color(0xFF0F1636),
        borderRadius: BorderRadius.circular(9),
        border: Border.all(color: AppColors.gold2),
        boxShadow: [
          BoxShadow(
            color: const Color(0xFFE4DCC8).withValues(alpha: 0.12),
            blurRadius: 10,
          ),
        ],
      ),
      clipBehavior: Clip.antiAlias,
      child: Stack(
        fit: StackFit.expand,
        children: [
          draw.reversed ? Transform.rotate(angle: pi, child: art) : art,
          const Align(
            alignment: Alignment.bottomCenter,
            child: IgnorePointer(
              child: DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [Color(0x000B1026), Color(0xCC0B1026)],
                  ),
                ),
                child: SizedBox(width: double.infinity, height: 36),
              ),
            ),
          ),
          Align(
            alignment: Alignment.bottomCenter,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(3, 0, 3, 4),
              child: Text(
                draw.card.name,
                textAlign: TextAlign.center,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: InkText.display(
                  size: 11,
                  height: 1.05,
                  letterSpacing: 0.2,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
