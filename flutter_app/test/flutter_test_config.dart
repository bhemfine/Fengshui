import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';

/// Runs before every test file. The app's fonts are bundled (assets/fonts),
/// so they are loaded once here; otherwise each test would finish while a
/// font was still arriving and the late relayout would fail the test.
Future<void> testExecutable(FutureOr<void> Function() testMain) async {
  TestWidgetsFlutterBinding.ensureInitialized();
  GoogleFonts.config.allowRuntimeFetching = false;
  setUpAll(() async {
    for (final family in const ['Cormorant SC', 'Source Serif 4']) {
      for (final w in const [FontWeight.w400, FontWeight.w600, FontWeight.w700]) {
        GoogleFonts.getFont(family, fontWeight: w);
      }
    }
    await GoogleFonts.pendingFonts();
  });
  await testMain();
}
