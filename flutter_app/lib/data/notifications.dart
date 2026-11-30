import 'package:flutter/foundation.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:inkstone_engine/inkstone_engine.dart' as eng;
import 'package:timezone/data/latest.dart' as tzdata;
import 'package:timezone/timezone.dart' as tz;

import 'household.dart';
import 'local_store.dart';

/// Opt-in daily reminder. Inexact (no exact-alarm permission). The text is
/// generic and carries no name, birth data or address.
class DailyNotifications {
  DailyNotifications._();
  static final _plugin = FlutterLocalNotificationsPlugin();
  static var _ready = false;
  static const _id = 1001;
  static const onKey = 'notify.daily.on.v1';
  static const hourKey = 'notify.daily.hour.v1';
  static const minuteKey = 'notify.daily.minute.v1';
  static const defaultHour = 7;
  static const defaultMinute = 0;

  static Future<void> _ensure() async {
    if (_ready) return;
    tzdata.initializeTimeZones();
    try {
      tz.setLocalLocation(tz.getLocation('Asia/Singapore'));
    } catch (_) {
      tz.setLocalLocation(tz.UTC);
    }
    const android = AndroidInitializationSettings('@mipmap/ic_launcher');
    await _plugin.initialize(const InitializationSettings(android: android));
    _ready = true;
  }

  static Future<({bool on, int hour, int minute})> loadPrefs() async {
    final s = LocalStore.instance;
    return (
      on: await s.loadBool(onKey) ?? false,
      hour: await s.loadInt(hourKey) ?? defaultHour,
      minute: await s.loadInt(minuteKey) ?? defaultMinute,
    );
  }

  static Future<bool> requestPermission() async {
    await _ensure();
    final android = _plugin
        .resolvePlatformSpecificImplementation<
          AndroidFlutterLocalNotificationsPlugin
        >();
    if (android == null) return true;
    return await android.requestNotificationsPermission() ?? false;
  }

  static Future<void> saveTime({required int hour, required int minute}) async {
    final s = LocalStore.instance;
    await s.saveInt(hourKey, hour);
    await s.saveInt(minuteKey, minute);
  }

  static Future<void> enable({required int hour, required int minute}) async {
    await _ensure();
    const details = NotificationDetails(
      android: AndroidNotificationDetails(
        'daily_card',
        'Daily card',
        channelDescription: 'A once-a-day reminder to open today’s reading.',
        importance: Importance.defaultImportance,
        priority: Priority.defaultPriority,
      ),
    );
    final next = _next(hour, minute);
    await _plugin.zonedSchedule(
      _id,
      'SG Oracle Fate',
      'Today’s card is ready. Open the app for your reading.',
      next,
      details,
      androidScheduleMode: AndroidScheduleMode.inexactAllowWhileIdle,
      matchDateTimeComponents: DateTimeComponents.time,
    );
    // Persist only after the schedule succeeds, so a failure cannot leave
    // the toggle saved as On with no reminder.
    await saveTime(hour: hour, minute: minute);
    await LocalStore.instance.saveBool(onKey, true);
  }

  static Future<void> cancel() async {
    try {
      await _ensure();
      await _plugin.cancel(_id);
    } catch (e) {
      debugPrint('DailyNotifications.cancel: $e');
    }
    await LocalStore.instance.saveBool(onKey, false);
  }

  static tz.TZDateTime _next(int hour, int minute) {
    final now = tz.TZDateTime.now(tz.local);
    var scheduled = tz.TZDateTime(
      tz.local,
      now.year,
      now.month,
      now.day,
      hour,
      minute,
    );
    if (!scheduled.isAfter(now)) {
      scheduled = scheduled.add(const Duration(days: 1));
    }
    return scheduled;
  }
}


/// Opt-in alerts for coming days: days that clash with your zodiac sign, and
/// the 24 solar terms (each one starts or splits a feng shui month).
///
/// Local notifications for the next [windowDays] days are set whenever the
/// app starts or a switch changes, so they stay current while the app is
/// used at least every couple of months. The text names no one.
class AlertNotifications {
  AlertNotifications._();
  static const clashKey = 'notify.clash.on.v1';
  static const termKey = 'notify.terms.on.v1';
  static const windowDays = 60;
  static const _clashBase = 2000;
  static const _termBase = 2100;
  static const _slots = 60;

  /// For tests: what would be scheduled, without the plugin.
  static List<({int id, DateTime at, String title, String body})> plan({
    required bool clash,
    required bool terms,
    required DateTime now,
    required int hour,
    required int minute,
  }) {
    final out = <({int id, DateTime at, String title, String body})>[];
    final end = DateTime(now.year, now.month, now.day + windowDays);
    DateTime at(DateTime d) => DateTime(d.year, d.month, d.day, hour, minute);
    if (clash) {
      final me = mainUser;
      final chart = eng.computeBazi(
        birthLocal: me.timeKnown ? me.birth : DateTime(me.birth.year, me.birth.month, me.birth.day, 12),
        utcOffsetHours: eng.singaporeUtcOffsetHours(me.birth),
        hourKnown: me.timeKnown,
      );
      var i = 0;
      for (final a in eng.clashDays(chart, now, end)) {
        final when = at(a.date);
        if (!when.isAfter(now) || i >= _slots) continue;
        out.add((
          id: _clashBase + i++,
          at: when,
          title: 'Clash day',
          body: 'Today clashes with your zodiac sign. A day to keep big plans light.',
        ));
      }
    }
    if (terms) {
      var i = 0;
      for (final y in [now.year - 1, now.year, now.year + 1]) {
        for (var t = 0; t < 24; t++) {
          final u = eng.solarTermUtc(y, t);
          final local = u.add(const Duration(hours: 8));
          final day = DateTime(local.year, local.month, local.day);
          final when = at(day);
          if (!when.isAfter(now) || day.isAfter(end) || i >= _slots) continue;
          final (zh, pinyin, en) = eng.solarTermNames[t];
          out.add((
            id: _termBase + i++,
            at: when,
            title: 'Solar term: $pinyin $zh',
            body: t.isEven
                ? '$en begins today, and with it a new feng shui month. Open the app for the month ahead.'
                : '$en today: the middle of the feng shui month.',
          ));
        }
      }
    }
    return out;
  }

  static Future<({bool clash, bool terms})> loadPrefs() async => (
    clash: await LocalStore.instance.loadBool(clashKey) ?? false,
    terms: await LocalStore.instance.loadBool(termKey) ?? false,
  );

  static Future<void> set({bool? clash, bool? terms}) async {
    if (clash != null) await LocalStore.instance.saveBool(clashKey, clash);
    if (terms != null) await LocalStore.instance.saveBool(termKey, terms);
    await reschedule();
  }

  /// Cancels and sets again the alerts for the coming [windowDays] days.
  static Future<void> reschedule({DateTime? now}) async {
    try {
      final prefs = await loadPrefs();
      final daily = await DailyNotifications.loadPrefs();
      await DailyNotifications._ensure();
      final p = DailyNotifications._plugin;
      for (var i = 0; i < _slots; i++) {
        await p.cancel(_clashBase + i);
        await p.cancel(_termBase + i);
      }
      if (!prefs.clash && !prefs.terms) return;
      const details = NotificationDetails(
        android: AndroidNotificationDetails(
          'day_alerts',
          'Clash days and solar terms',
          channelDescription: 'Days that clash with your sign, and the 24 solar terms.',
          importance: Importance.defaultImportance,
          priority: Priority.defaultPriority,
        ),
      );
      for (final n in plan(
        clash: prefs.clash,
        terms: prefs.terms,
        now: now ?? DateTime.now(),
        hour: daily.hour,
        minute: daily.minute,
      )) {
        await p.zonedSchedule(
          n.id,
          n.title,
          n.body,
          tz.TZDateTime(tz.local, n.at.year, n.at.month, n.at.day, n.at.hour, n.at.minute),
          details,
          androidScheduleMode: AndroidScheduleMode.inexactAllowWhileIdle,
        );
      }
    } catch (e) {
      debugPrint('AlertNotifications.reschedule: $e');
    }
  }

  static Future<void> cancelAll() => set(clash: false, terms: false);
}
