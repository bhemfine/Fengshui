// Smoke test: every route builds and lays out without throwing on a small and a large phone.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:inkstone/app.dart';
import 'package:inkstone/router.dart';
import 'package:inkstone/screens/listing_import_screen.dart';
import 'package:inkstone/screens/map_bearing_screen.dart';
import 'package:shared_preferences/shared_preferences.dart';

const paths = [
  '/welcome',
  '/birth',
  '/today',
  '/monthly',
  '/yearly',
  '/floor-upload',
  '/floor-result',
  '/house-check',
  '/readings',
  '/tarot',
  '/ai-settings',
  '/assistant',
  '/memories',
  '/palm',
  '/bazi',
  '/compatibility',
  '/shop',
  '/masters',
  '/master-profile',
  '/booking-pending',
  '/booking-confirm',
  '/prescription',
  '/profile',
  '/paywall',
  '/quick-check',
  '/quick-check-result',
  '/direction-calculator',
  '/home-checklist',
  '/map-bearing',
  '/listing-import',
  '/saved-homes',
  '/home',
  '/read-home',
  '/home-reading',
  '/family',
  '/backup',
  '/good-dates',
  '/natal',
  '/talk-to-a-master',
];

void main() {
  GoogleFonts.config.allowRuntimeFetching = false;
  SharedPreferences.setMockInitialValues({});
  MapBearingScreen.tilesEnabled = false;
  ListingImportScreen.networkEnabled = false;
  for (final size in const [Size(360, 740), Size(412, 915)]) {
    for (final p in paths) {
      testWidgets(
        'route $p builds at ${size.width.toInt()}x${size.height.toInt()}',
        (tester) async {
          tester.view.physicalSize = size;
          tester.view.devicePixelRatio = 1.0;
          addTearDown(tester.view.reset);
          await tester.pumpWidget(const InkstoneApp());
          appRouter.go(p);
          await tester.pump(const Duration(milliseconds: 100));
          await tester.pump(const Duration(seconds: 2));
          expect(find.byType(InkstoneApp), findsOneWidget);
        },
      );
    }
  }

  // Large text on a small phone (largest Android font size):
  // nothing may overflow or throw.
  for (final p in paths) {
    testWidgets('route $p builds at 360x740 with text at 2x', (tester) async {
      tester.view.physicalSize = const Size(360, 740);
      tester.view.devicePixelRatio = 1.0;
      tester.platformDispatcher.textScaleFactorTestValue = 2.0;
      addTearDown(tester.view.reset);
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await tester.pumpWidget(const InkstoneApp());
      appRouter.go(p);
      await tester.pump(const Duration(milliseconds: 100));
      await tester.pump(const Duration(seconds: 2));
      expect(find.byType(InkstoneApp), findsOneWidget);
    });
  }
}
