import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:google_fonts/google_fonts.dart';

import 'ai/ai_settings.dart';
import 'ai/notebook_keeper.dart';
import 'app.dart';
import 'data/crash_log.dart';
import 'data/current_home.dart';
import 'data/house_records.dart';
import 'data/household.dart';
import 'data/notifications.dart';
import 'data/onboarding.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  // Fonts are bundled in assets/fonts. Never download them: the app promises
  // to work offline and not to call out to Google on its own.
  GoogleFonts.config.allowRuntimeFetching = false;
  LicenseRegistry.addLicense(() async* {
    for (final f in const ['CormorantSC', 'SourceSerif4']) {
      yield LicenseEntryWithLineBreaks([f], await rootBundle.loadString('assets/fonts/OFL-$f.txt'));
    }
  });
  LicenseRegistry.addLicense(() async* {
    yield const LicenseEntryWithLineBreaks(['Birthplaces (GeoNames)'], 'City names and coordinates from GeoNames (https://www.geonames.org), licensed under Creative Commons Attribution 4.0 (CC BY 4.0).');
    yield const LicenseEntryWithLineBreaks(['Planet positions (NASA/JPL DE421)'], 'Planetary and lunar positions computed from the JPL Development Ephemeris DE421 (Folkner, Williams and Boggs, 2009), a public-domain work of NASA/JPL. No endorsement by NASA or JPL is implied.');
  });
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
  // Clash-day and solar-term alerts cover the next 60 days; refresh them.
  unawaited(AlertNotifications.reschedule());
  runApp(const InkstoneApp());
}
