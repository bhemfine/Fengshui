import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:inkstone/data/household.dart';
import 'package:inkstone/widgets/live_refresh.dart';

/// Counts how often it is created (a fresh State means a fresh build of the screen).
class _Probe extends StatefulWidget {
  const _Probe();
  static int created = 0;
  @override
  State<_Probe> createState() => _ProbeState();
}

class _ProbeState extends State<_Probe> {
  @override
  void initState() {
    super.initState();
    _Probe.created++;
  }

  @override
  Widget build(BuildContext context) => const SizedBox();
}

void main() {
  setUp(() => _Probe.created = 0);
  tearDown(resetHouseholdDefaults);

  testWidgets('rebuilds the screen after midnight', (tester) async {
    var now = DateTime(2026, 11, 29, 23, 59, 30);
    await tester.pumpWidget(LiveRefresh(clock: () => now, child: const _Probe()));
    expect(_Probe.created, 1);
    now = DateTime(2026, 11, 30, 0, 0, 2);
    await tester.pump(const Duration(seconds: 32));
    expect(_Probe.created, 2);
  });

  testWidgets('rebuilds when the app comes back on a new day, not on the same day', (tester) async {
    var now = DateTime(2026, 11, 29, 9);
    await tester.pumpWidget(LiveRefresh(clock: () => now, child: const _Probe()));
    now = DateTime(2026, 11, 29, 18);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump();
    expect(_Probe.created, 1);
    now = DateTime(2026, 11, 30, 7);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump();
    expect(_Probe.created, 2);
  });

  testWidgets('rebuilds when the household changes', (tester) async {
    await tester.pumpWidget(const LiveRefresh(child: _Probe()));
    household.value = [...household.value];
    await tester.pump();
    expect(_Probe.created, 2);
  });
}
