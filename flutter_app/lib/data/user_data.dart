import 'package:flutter/painting.dart';
import 'package:path_provider/path_provider.dart';

import '../ai/ai_settings.dart';
import '../ai/assistant_store.dart';
import '../ai/notebook_files.dart';
import '../ai/notebook_keeper.dart';
import 'crash_log.dart';
import 'data_cipher.dart';
import 'current_home.dart';
import 'house_records.dart';
import 'household.dart';
import 'home_plan_store.dart';
import 'local_store.dart';
import 'notifications.dart';
import 'onboarding.dart';

/// Clears everything this build stores on the phone and resets the example home.
Future<void> deleteAllUserData() async {
  // Secrets first: API keys (Keystore), provider choice, the notebook and chat history.
  await AiSettingsStore.instance.wipe();
  // The wipe above also deleted the data key; forget the copy in memory so
  // anything saved from now on uses a new key.
  DataCipher.reset();
  try {
    await AssistantStore.instance.deleteDatabaseFile();
  } catch (_) {}
  await NotebookFiles.delete();
  await DailyNotifications.cancel();
  await AlertNotifications.cancelAll();
  await HomePlanStore.remove();
  await _clearCaches();
  await CrashLogStore.clear();
  await LocalStore.instance.clearAll();
  AutoRemember.enabled.value = true;
  currentHome.value = exampleHome;
  resetHouseholdDefaults();
  resetHouseRecords();
  // Do not send the user back through welcome/birth after a wipe.
  await restoreOnboardingComplete();
}

/// Copies other plugins keep in the app's cache folder (the photo picker keeps
/// a copy of each picked floor plan; map tiles are cached there too), and the
/// decoded images held in memory.
Future<void> _clearCaches() async {
  try {
    final tmp = await getTemporaryDirectory();
    if (tmp.existsSync()) {
      for (final e in tmp.listSync()) {
        try {
          e.deleteSync(recursive: true);
        } catch (_) {}
      }
    }
  } catch (_) {
    // No plugin in tests.
  }
  PaintingBinding.instance.imageCache
    ..clear()
    ..clearLiveImages();
}
