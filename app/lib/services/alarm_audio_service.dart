import 'dart:convert';
import 'dart:ui';
import 'package:android_alarm_manager_plus/android_alarm_manager_plus.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'local_db_service.dart';
import 'safe_logger.dart';
import 'secret_store_service.dart';
import 'voice_service.dart';

const String ikyAlarmPrefsPrefix = 'iky_alarm_meta_';
const String ikyActiveTaskAlarmIdsKey = 'iky_active_task_alarm_ids';
const String ikySafetyNetRemindersKey = 'iky_safety_net_reminders_v1';

String buildReminderNotificationBody({
  required String taskTitle,
  String? note,
  String? userName,
}) {
  final cleanTitle = taskTitle.trim();
  final cleanNote = (note ?? '').trim();
  final cleanName = (userName ?? '').trim();
  final useNote =
      cleanNote.isNotEmpty && cleanNote.toLowerCase() != cleanTitle.toLowerCase();
  final lead = useNote ? cleanNote : cleanTitle;
  if (cleanName.isNotEmpty) {
    return "$lead — it's time, $cleanName.";
  }
  return "$lead — it's time.";
}

String buildReminderChatLine({
  required String taskTitle,
  String? note,
}) {
  final cleanTitle = taskTitle.trim();
  final cleanNote = (note ?? '').trim();
  if (cleanNote.isNotEmpty && cleanNote.toLowerCase() != cleanTitle.toLowerCase()) {
    return 'Reminder: $cleanTitle - $cleanNote';
  }
  return 'Reminder: $cleanTitle';
}

List<AndroidNotificationAction> reminderNotificationActions() {
  return const [
    AndroidNotificationAction(
      'done',
      'Done',
      showsUserInterface: false,
      cancelNotification: true,
    ),
    AndroidNotificationAction(
      'snooze_10',
      'Snooze 10 min',
      showsUserInterface: false,
      cancelNotification: true,
    ),
  ];
}

@pragma('vm:entry-point')
void ikyBackgroundNotificationActionHandler(NotificationResponse response) {
  ikyHandleNotificationAction(response);
}

@pragma('vm:entry-point')
Future<void> ikyHandleNotificationAction(
  NotificationResponse response, {
  Future<void> Function()? onDoneUiRefresh,
  Future<void> Function()? onOpenChatTap,
}) async {
  try {
    WidgetsFlutterBinding.ensureInitialized();
    DartPluginRegistrant.ensureInitialized();

    final actionId = response.actionId ?? '';
    final rawPayload = response.payload ?? '';
    Map<String, dynamic> data = {};
    if (rawPayload.startsWith('{')) {
      try {
        data = Map<String, dynamic>.from(jsonDecode(rawPayload) as Map);
      } catch (_) {}
    }

    final taskId = (data['task_id'] ?? '').toString();
    final taskTitle = (data['task_title'] ?? 'Reminder').toString();
    final note = (data['note'] ?? '').toString();
    final userName = (data['user_name'] ?? '').toString();
    final audioPath = (data['audio_path'] ?? '').toString();
    final alarmId = (data['alarm_id'] as num?)?.toInt() ?? 95001;
    final notifId = response.id ?? (data['notif_id'] as num?)?.toInt();

    final plugin = FlutterLocalNotificationsPlugin();
    if (notifId != null && (actionId == 'done' || actionId == 'snooze_10')) {
      try {
        await plugin.cancel(notifId);
      } catch (_) {}
    }

    if (actionId == 'done') {
      final db = LocalDbService();
      await db.initialize();
      if (taskId.isNotEmpty) {
        await db.markTaskCompleted(
          taskId,
          caller: 'NotificationAction.Done',
          reason: 'User tapped Done',
        );
        await AlarmAudioService.cancelAlarm(taskId.hashCode.abs() % 50000);
      } else {
        await db.recordTaskAuditEvent(
          taskId: 'quick_$alarmId',
          title: taskTitle,
          action: 'done',
          caller: 'NotificationAction.Done',
          reason: 'User tapped Done on one-shot reminder',
        );
      }
      await AlarmAudioService.removeSafetyNetEntry(taskId.isNotEmpty ? taskId : 'alarm_$alarmId');
      await onDoneUiRefresh?.call();
      return;
    }

    if (actionId == 'snooze_10') {
      final snoozeTime = DateTime.now().add(const Duration(minutes: 10));
      final snoozeAlarmId = 80000 + ((taskId.isNotEmpty ? taskId.hashCode : alarmId).abs() % 9000);
      await AlarmAudioService.initialize();
      await AlarmAudioService.scheduleAlarm(
        alarmId: snoozeAlarmId,
        fireAt: snoozeTime,
        taskTitle: taskTitle,
        note: note,
        userName: userName,
        notifId: 100000 + snoozeAlarmId,
        audioPath: audioPath.isNotEmpty ? audioPath : null,
        mode: 'one_off',
        taskId: taskId,
      );
      final db = LocalDbService();
      await db.initialize();
      await db.recordTaskAuditEvent(
        taskId: taskId.isNotEmpty ? taskId : 'quick_$alarmId',
        title: taskTitle,
        action: 'snooze',
        caller: 'NotificationAction.Snooze10',
        reason: 'Snoozed 10 min from notification',
      );
      return;
    }

    await onOpenChatTap?.call();
  } catch (e) {
    SafeLogger.warn('NotificationAction', 'warning: ${e.runtimeType}');
  }
}

@pragma('vm:entry-point')
Future<void> ikySpokenAlarmEntry(int alarmId, Map<String, dynamic> params) async {
  await AlarmAudioService.fireReminderFromParams(
    alarmId,
    params,
    caller: 'ikySpokenAlarmEntry',
  );
}

class AlarmAudioService {
  static bool _initialized = false;

  static Future<void> initialize() async {
    if (_initialized || kIsWeb) return;
    try {
      await AndroidAlarmManager.initialize();
      _initialized = true;
    } catch (e) {
      SafeLogger.warn('AlarmAudio', 'init skipped: ${e.runtimeType}');
    }
  }

  static Future<void> fireReminderFromParams(
    int alarmId,
    Map<String, dynamic> params, {
    String caller = 'ikySpokenAlarmEntry',
  }) async {
    try {
      WidgetsFlutterBinding.ensureInitialized();
      DartPluginRegistrant.ensureInitialized();

      final taskId = (params['task_id'] ?? '').toString();
      final taskTitle = (params['task_title'] ?? params['title'] ?? 'Reminder').toString();
      final note = (params['note'] ?? params['body'] ?? '').toString();
      final userName = (params['user_name'] ?? '').toString();
      final audioPath = params['audio_path']?.toString();
      final mode = (params['mode'] ?? 'one_off').toString();
      final notifId =
          (params['notif_id'] as num?)?.toInt() ?? (100000 + (alarmId.abs() % 89000));

      final bodyText = buildReminderNotificationBody(
        taskTitle: taskTitle,
        note: note,
        userName: userName,
      );
      final payloadJson = jsonEncode({
        'open_chat': true,
        'task_id': taskId,
        'task_title': taskTitle,
        'note': note,
        'user_name': userName,
        'audio_path': audioPath ?? '',
        'alarm_id': alarmId,
        'notif_id': notifId,
      });

      final plugin = FlutterLocalNotificationsPlugin();
      const initSettings = InitializationSettings(
        android: AndroidInitializationSettings('@mipmap/ic_launcher'),
      );
      await plugin.initialize(
        initSettings,
        onDidReceiveBackgroundNotificationResponse:
            ikyBackgroundNotificationActionHandler,
      );
      await plugin.show(
        notifId,
        'Reminder',
        bodyText,
        NotificationDetails(
          android: AndroidNotificationDetails(
            'iky_reminders',
            'Iky Reminders & Briefings',
            channelDescription: 'Scheduled reminders and daily briefings.',
            importance: Importance.max,
            priority: Priority.high,
            ticker: 'Iky reminder',
            actions: reminderNotificationActions(),
          ),
        ),
        payload: payloadJson,
      );

      final db = LocalDbService();
      await db.initialize();
      await db.appendSystemChatMessage(
        text: buildReminderChatLine(taskTitle: taskTitle, note: note),
      );

      if (taskId.isNotEmpty) {
        if (mode == 'one_off') {
          await db.markTaskCompleted(
            taskId,
            caller: caller,
            reason: 'One-time reminder fired',
          );
        } else {
          await db.markTaskRan(taskId, caller: caller);
        }
      } else {
        await db.recordTaskAuditEvent(
          taskId: 'alarm_$alarmId',
          title: taskTitle,
          action: 'fire',
          caller: caller,
          reason: 'Spoken reminder fired',
        );
      }

      final safetyKey = taskId.isNotEmpty ? taskId : 'alarm_$alarmId';
      await markSafetyNetFired(safetyKey);

      final hour = (params['hour'] as num?)?.toInt();
      final minute = (params['minute'] as num?)?.toInt();
      if (hour != null && minute != null && mode != 'one_off') {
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
        await scheduleAlarm(
          alarmId: alarmId,
          fireAt: next,
          taskTitle: taskTitle,
          note: note,
          userName: userName,
          notifId: notifId,
          audioPath: audioPath,
          mode: mode,
          taskId: taskId,
          hour: hour,
          minute: minute,
        );
      }

      final prefs = await SharedPreferences.getInstance();
      final readAloud = prefs.getBool('iky_read_updates_aloud') ?? true;
      if (!readAloud) {
        await db.recordTaskAuditEvent(
          taskId: taskId.isNotEmpty ? taskId : 'alarm_$alarmId',
          title: taskTitle,
          action: 'audio_skip',
          caller: caller,
          reason: 'Spoken updates disabled in Settings',
        );
      } else if (audioPath != null && audioPath.isNotEmpty) {
        await VoiceService.playCachedFileInBackground(audioPath);
      } else {
        await db.recordTaskAuditEvent(
          taskId: taskId.isNotEmpty ? taskId : 'alarm_$alarmId',
          title: taskTitle,
          action: 'audio_skip',
          caller: caller,
          reason: 'No cached audio available offline',
        );
      }
    } catch (e) {
      SafeLogger.warn('AlarmAudio', 'fireReminder warning: ${e.runtimeType}');
    }
  }

  static Future<void> scheduleAlarm({
    required int alarmId,
    required DateTime fireAt,
    required String taskTitle,
    String note = '',
    String userName = '',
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
      'task_title': taskTitle,
      'note': note,
      'user_name': userName,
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

      // Register WorkManager safety-net backup record
      await _upsertSafetyNetEntry(
        key: (taskId != null && taskId.isNotEmpty) ? taskId : 'alarm_$alarmId',
        alarmId: alarmId,
        fireAtMs: fireAt.millisecondsSinceEpoch,
        params: params,
      );
    } catch (e) {
      SafeLogger.warn('AlarmAudio', 'scheduleAlarm warning: ${e.runtimeType}');
    }
  }

  static Future<void> _upsertSafetyNetEntry({
    required String key,
    required int alarmId,
    required int fireAtMs,
    required Map<String, dynamic> params,
  }) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(ikySafetyNetRemindersKey);
      final map = raw != null && raw.isNotEmpty
          ? Map<String, dynamic>.from(jsonDecode(raw) as Map)
          : <String, dynamic>{};
      map[key] = {
        'alarm_id': alarmId,
        'fire_at_ms': fireAtMs,
        'fired': false,
        'params': params,
      };
      await prefs.setString(ikySafetyNetRemindersKey, jsonEncode(map));
    } catch (_) {}
  }

  static Future<void> markSafetyNetFired(String key) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(ikySafetyNetRemindersKey);
      if (raw == null || raw.isEmpty) return;
      final map = Map<String, dynamic>.from(jsonDecode(raw) as Map);
      if (map[key] is Map) {
        final ent = Map<String, dynamic>.from(map[key] as Map);
        ent['fired'] = true;
        map[key] = ent;
        await prefs.setString(ikySafetyNetRemindersKey, jsonEncode(map));
      }
    } catch (_) {}
  }

  static Future<void> removeSafetyNetEntry(String key) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(ikySafetyNetRemindersKey);
      if (raw == null || raw.isEmpty) return;
      final map = Map<String, dynamic>.from(jsonDecode(raw) as Map);
      if (map.remove(key) != null) {
        await prefs.setString(ikySafetyNetRemindersKey, jsonEncode(map));
      }
    } catch (_) {}
  }

  /// Safety net called periodically by WorkManager to catch any reminder missed by OS doze.
  static Future<void> checkDueSafetyNet() async {
    if (kIsWeb) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(ikySafetyNetRemindersKey);
      if (raw == null || raw.isEmpty) return;
      final map = Map<String, dynamic>.from(jsonDecode(raw) as Map);
      final nowMs = DateTime.now().millisecondsSinceEpoch;
      const graceWindowMs = 30 * 60 * 1000;

      for (final entry in map.entries.toList()) {
        if (entry.value is! Map) continue;
        final item = Map<String, dynamic>.from(entry.value as Map);
        final fired = item['fired'] == true;
        final fireAtMs = (item['fire_at_ms'] as num?)?.toInt() ?? 0;
        if (!fired && fireAtMs > 0 && fireAtMs <= nowMs && (nowMs - fireAtMs) <= graceWindowMs) {
          final alarmId = (item['alarm_id'] as num?)?.toInt() ?? 95001;
          final params = Map<String, dynamic>.from(item['params'] as Map? ?? {});
          await fireReminderFromParams(
            alarmId,
            params,
            caller: 'WorkManagerSafetyNet',
          );
        }
      }
    } catch (e) {
      SafeLogger.warn('AlarmAudio', 'checkDueSafetyNet warning: ${e.runtimeType}');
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
      await removeSafetyNetEntry('alarm_$alarmId');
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

  static Future<void> cancelAllScheduledAlarms() async {
    if (kIsWeb) return;
    await initialize();
    if (!_initialized) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      final existing = prefs.getStringList(ikyActiveTaskAlarmIdsKey) ?? <String>[];
      for (final raw in existing) {
        final id = int.tryParse(raw);
        if (id != null) {
          await AndroidAlarmManager.cancel(id);
          await prefs.remove('$ikyAlarmPrefsPrefix$id');
        }
      }
      await AndroidAlarmManager.cancel(95001);
      await prefs.remove('${ikyAlarmPrefsPrefix}95001');
      await prefs.remove(ikyActiveTaskAlarmIdsKey);
      await prefs.remove(ikySafetyNetRemindersKey);
    } catch (_) {}
  }

  /// Reads an encrypted key via the shared async secure-storage accessor,
  /// ensuring alarm/background isolates never rely on compile-time defines.
  static Future<String> readKeyInAlarmIsolate(
    SecretKeyType type, {
    SecretStoreService? secrets,
  }) async {
    final store = secrets ?? SecretStoreService();
    return store.readSecret(type);
  }
}
