import 'dart:ui';
import 'package:android_alarm_manager_plus/android_alarm_manager_plus.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'local_db_service.dart';
import 'voice_service.dart';

const String ikyAlarmPrefsPrefix = 'iky_alarm_meta_';
const String ikyActiveTaskAlarmIdsKey = 'iky_active_task_alarm_ids';

@pragma('vm:entry-point')
Future<void> ikySpokenAlarmEntry(int alarmId, Map<String, dynamic> params) async {
  try {
    WidgetsFlutterBinding.ensureInitialized();
    DartPluginRegistrant.ensureInitialized();

    final title = (params['title'] ?? 'Iky Reminder').toString();
    final body = (params['body'] ?? '').toString();
    final payload = params['payload']?.toString();
    final audioPath = params['audio_path']?.toString();
    final notifId = (params['notif_id'] as int?) ?? (100000 + (alarmId.abs() % 89000));

    // Post Android notification immediately
    final plugin = FlutterLocalNotificationsPlugin();
    const initSettings = InitializationSettings(
      android: AndroidInitializationSettings('@mipmap/ic_launcher'),
    );
    await plugin.initialize(initSettings);
    await plugin.show(
      notifId,
      title,
      body.isNotEmpty ? body : 'Scheduled reminder',
      const NotificationDetails(
        android: AndroidNotificationDetails(
          'iky_reminders',
          'Iky Reminders & Briefings',
          channelDescription: 'Scheduled reminders and daily briefings.',
          importance: Importance.max,
          priority: Priority.high,
          ticker: 'Iky reminder',
        ),
      ),
      payload: payload,
    );

    // Play cached ElevenLabs audio offline (never blocks or crashes if missing)
    if (audioPath != null && audioPath.isNotEmpty) {
      await VoiceService.playCachedFileInBackground(audioPath);
    }

    // Record run or mark one-off reminder completed (never delete tasks)
    final mode = params['mode']?.toString();
    final taskId = params['task_id']?.toString();
    if (taskId != null && taskId.isNotEmpty) {
      try {
        final db = LocalDbService();
        await db.initialize();
        if (mode == 'one_off') {
          await db.markTaskCompleted(
            taskId,
            caller: 'ikySpokenAlarmEntry.oneOff',
            reason: 'One-time reminder fired',
          );
        } else {
          await db.markTaskRan(
            taskId,
            caller: 'ikySpokenAlarmEntry.recurring',
          );
        }
      } catch (e) {
        debugPrint('ikySpokenAlarmEntry db update warning: ${e.runtimeType}');
      }
    }

    // Reschedule recurring daily / weekday / weekly wake alarm if applicable
    final hour = params['hour'] as int?;
    final minute = params['minute'] as int?;
    if (mode != null && hour != null && minute != null && mode != 'one_off') {
      final now = DateTime.now();
      var next = DateTime(now.year, now.month, now.day, hour, minute)
          .add(const Duration(days: 1));
      if (mode == 'weekdays') {
        while (next.weekday > DateTime.friday) {
          next = next.add(const Duration(days: 1));
        }
      } else if (mode == 'weekly') {
        next = DateTime(now.year, now.month, now.day, hour, minute)
            .add(const Duration(days: 7));
      }
      await AndroidAlarmManager.oneShotAt(
        next,
        alarmId,
        ikySpokenAlarmEntry,
        exact: true,
        wakeup: true,
        rescheduleOnReboot: true,
        params: params,
      );
    }
  } catch (e) {
    debugPrint('ikySpokenAlarmEntry warning: ${e.runtimeType}');
  }
}

class AlarmAudioService {
  static bool _initialized = false;

  static Future<void> initialize() async {
    if (_initialized || kIsWeb) return;
    try {
      await AndroidAlarmManager.initialize();
      _initialized = true;
    } catch (e) {
      debugPrint('AndroidAlarmManager init skipped: ${e.runtimeType}');
    }
  }

  static Future<void> scheduleAlarm({
    required int alarmId,
    required DateTime fireAt,
    required String title,
    required String body,
    required String payload,
    required int notifId,
    String? audioPath,
    String mode = 'one_off',
    String? taskId,
    int? hour,
    int? minute,
  }) async {
    if (kIsWeb) return;
    await initialize();
    if (!_initialized) return;

    final safeAudioPath = audioPath ?? '';
    final params = <String, dynamic>{
      'title': title,
      'body': body,
      'payload': payload,
      'notif_id': notifId,
      'audio_path': safeAudioPath,
      'mode': mode,
      if (taskId != null && taskId.isNotEmpty) 'task_id': taskId,
      if (hour != null) 'hour': hour,
      if (minute != null) 'minute': minute,
    };

    try {
      await AndroidAlarmManager.cancel(alarmId);
      await AndroidAlarmManager.oneShotAt(
        fireAt,
        alarmId,
        ikySpokenAlarmEntry,
        exact: true,
        wakeup: true,
        rescheduleOnReboot: true,
        params: params,
      );
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString('$ikyAlarmPrefsPrefix$alarmId', safeAudioPath);
      if (mode != 'one_off') {
        final existing = prefs.getStringList(ikyActiveTaskAlarmIdsKey) ?? <String>[];
        final keyStr = alarmId.toString();
        if (!existing.contains(keyStr)) {
          await prefs.setStringList(ikyActiveTaskAlarmIdsKey, [...existing, keyStr]);
        }
      }
    } catch (e) {
      debugPrint('scheduleAlarm warning: ${e.runtimeType}');
    }
  }

  static Future<void> cancelAlarm(int alarmId) async {
    if (kIsWeb || !_initialized) return;
    try {
      await AndroidAlarmManager.cancel(alarmId);
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove('$ikyAlarmPrefsPrefix$alarmId');
      final existing = prefs.getStringList(ikyActiveTaskAlarmIdsKey) ?? <String>[];
      final keyStr = alarmId.toString();
      if (existing.contains(keyStr)) {
        await prefs.setStringList(
          ikyActiveTaskAlarmIdsKey,
          existing.where((id) => id != keyStr).toList(),
        );
      }
    } catch (_) {}
  }

  static Future<void> cancelAllTrackedTaskAlarmsExcept(Set<int> keepIds) async {
    if (kIsWeb) return;
    await initialize();
    if (!_initialized) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      final existing = prefs.getStringList(ikyActiveTaskAlarmIdsKey) ?? <String>[];
      final kept = <String>[];
      for (final raw in existing) {
        final id = int.tryParse(raw);
        if (id == null) continue;
        if (keepIds.contains(id)) {
          kept.add(raw);
        } else {
          await AndroidAlarmManager.cancel(id);
          await prefs.remove('$ikyAlarmPrefsPrefix$id');
        }
      }
      await prefs.setStringList(ikyActiveTaskAlarmIdsKey, kept);
    } catch (_) {}
  }
}
