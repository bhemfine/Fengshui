import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import 'ai/ai_settings.dart';
import 'ai/notebook_keeper.dart';
import 'app.dart';
import 'data/crash_log.dart';
import 'data/current_home.dart';
import 'data/house_records.dart';
import 'data/household.dart';
import 'data/onboarding.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  FlutterError.onError = (details) {
    FlutterError.presentError(details);
    unawaited(CrashLogStore.recordFlutter(details));
  };
  PlatformDispatcher.instance.onError = (error, stack) {
    unawaited(CrashLogStore.record(error, stack));
    return true;
  };
  await bootstrapCurrentHome();
  await bootstrapHousehold();
  await bootstrapHouseRecords();
  await bootstrapOnboarding();
  await AiSettingsStore.instance.load();
  // The "Remember automatically" switch must be read before any chat runs,
  // or a user who turned it off would have notes taken after a restart.
  try {
    await AutoRemember.load();
  } catch (_) {}
  runApp(const InkstoneApp());
}
