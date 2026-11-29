import 'dart:async';

import 'package:flutter/widgets.dart';

import '../data/household.dart';

/// Rebuilds [child] from scratch when what it shows has gone stale:
/// the date changed (midnight passed, or the app came back the next morning),
/// or the household changed (birth details edited, "Delete my data").
///
/// Tab screens stay alive in the bottom-nav stack and read `DateTime.now()`
/// and `mainUser` in `build`, so without this they kept showing yesterday or
/// the person who was just deleted.
class LiveRefresh extends StatefulWidget {
  const LiveRefresh({super.key, required this.child, this.clock});

  final Widget child;

  /// For tests.
  final DateTime Function()? clock;

  @override
  State<LiveRefresh> createState() => _LiveRefreshState();
}

class _LiveRefreshState extends State<LiveRefresh> {
  late final AppLifecycleListener _life;
  Timer? _midnight;
  late DateTime _day;
  int _generation = 0;

  DateTime _now() => (widget.clock ?? DateTime.now)();

  DateTime _dayOf(DateTime t) => DateTime(t.year, t.month, t.day);

  @override
  void initState() {
    super.initState();
    _day = _dayOf(_now());
    household.addListener(_bump);
    _life = AppLifecycleListener(onResume: _checkDay);
    _armMidnight();
  }

  void _armMidnight() {
    _midnight?.cancel();
    final n = _now();
    final next = DateTime(n.year, n.month, n.day + 1);
    // A second past midnight, so the new day is certain.
    _midnight = Timer(next.difference(n) + const Duration(seconds: 1), _checkDay);
  }

  void _checkDay() {
    if (!mounted) return;
    final d = _dayOf(_now());
    if (d != _day) {
      _day = d;
      _bump();
    }
    _armMidnight();
  }

  void _bump() {
    if (mounted) setState(() => _generation++);
  }

  @override
  void dispose() {
    household.removeListener(_bump);
    _life.dispose();
    _midnight?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) =>
      KeyedSubtree(key: ValueKey(_generation), child: widget.child);
}
