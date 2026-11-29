import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// The app must not download fonts at runtime (offline use, and no calls to
/// Google the user did not ask for). Both faces are bundled with their licences.
void main() {
  test('both font families are bundled in every weight the app uses', () {
    for (final f in const [
      'CormorantSC-Regular', 'CormorantSC-SemiBold', 'CormorantSC-Bold',
      'SourceSerif4-Regular', 'SourceSerif4-SemiBold', 'SourceSerif4-Bold',
    ]) {
      expect(File('assets/fonts/$f.ttf').lengthSync(), greaterThan(100000), reason: f);
    }
    expect(File('assets/fonts/OFL-CormorantSC.txt').readAsStringSync(), contains('SIL Open Font License'));
    expect(File('assets/fonts/OFL-SourceSerif4.txt').readAsStringSync(), contains('SIL Open Font License'));
    expect(File('pubspec.yaml').readAsStringSync(), contains('- assets/fonts/'));
  });

  test('runtime font fetching is switched off at startup', () {
    expect(File('lib/main.dart').readAsStringSync(), contains('GoogleFonts.config.allowRuntimeFetching = false'));
  });
}
