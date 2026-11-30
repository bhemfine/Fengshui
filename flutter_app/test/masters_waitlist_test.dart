import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:inkstone/app.dart';
import 'package:inkstone/ai/ai_client.dart';
import 'package:inkstone/ai/assistant_engine.dart';
import 'package:inkstone/ai/assistant_tools.dart';
import 'package:inkstone/data/current_home.dart';
import 'package:inkstone/data/household.dart';
import 'package:inkstone/data/local_store.dart';
import 'package:inkstone/data/onboarding.dart';
import 'package:inkstone/router.dart';
import 'package:inkstone/screens/masters_waitlist_screen.dart';
import 'package:shared_preferences/shared_preferences.dart';

Future<void> _settle(WidgetTester tester) async {
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 400));
}

void main() {
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    await markOnboardingComplete();
  });

  testWidgets('Talk to a master is an honest coming-soon page; the switch is kept on the phone', (tester) async {
    tester.view.physicalSize = const Size(412, 915);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    appRouter.go(Routes.today);
    await tester.pumpWidget(const InkstoneApp());
    await _settle(tester);
    appRouter.push(Routes.mastersWaitlist);
    await _settle(tester);
    expect(find.text('Real masters are coming soon'), findsOneWidget);
    expect(find.textContaining('no one is booked through the app today'), findsOneWidget);
    expect(find.textContaining('Master Tan'), findsNothing);
    await tester.tap(find.byKey(const Key('waitlist-switch')));
    await _settle(tester);
    expect(await LocalStore.instance.loadBool(MastersWaitlistScreen.interestKey), isTrue);
  });

  test('the assistant can offer the page as a button', () {
    final run = ToolRun();
    final out = runAssistantTool(
      const AiToolCall(id: 'm', name: 'propose_open_screen', args: {'screen': 'masters_waitlist'}),
      AssistantInputs(people: [defaultMainUser], home: exampleHome, records: const [], now: DateTime(2026, 12, 1)),
      run,
    );
    expect(out, contains('Talk to a master'));
    expect(run.actions.single.title, 'Open Talk to a master');
  });
}
