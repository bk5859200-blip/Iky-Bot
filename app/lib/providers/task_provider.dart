import 'package:flutter/material.dart';
import '../models/scheduled_task.dart';
import '../services/alarm_audio_service.dart';
import '../services/briefing_service.dart';
import '../services/diagnostic_log_service.dart';
import '../services/email_service.dart';
import '../services/local_db_service.dart';
import '../services/local_notification_service.dart';
import '../services/voice_service.dart';

class TaskProvider extends ChangeNotifier {
  final LocalDbService _db;
  final LocalNotificationService? _localNotifications;
  final BriefingService? _briefingService;
  final EmailService? _emailService;
  final VoiceService? _voiceService;
  String Function()? getUserName;
  String Function()? getSpokenName;

  List<ScheduledTask> _tasks = [];
  List<Map<String, dynamic>> _reminders = [];
  bool _isLoading = false;
  String? _errorMessage;
  String _selectedFilter = 'all';

  List<ScheduledTask> get tasks {
    if (_selectedFilter == 'active') {
      return _tasks.where((t) => !t.isCompleted && t.isActive).toList();
    } else if (_selectedFilter == 'paused') {
      return _tasks.where((t) => !t.isCompleted && !t.isActive).toList();
    } else if (_selectedFilter == 'completed') {
      return _tasks.where((t) => t.isCompleted).toList();
    }
    return List.unmodifiable(_tasks);
  }

  List<ScheduledTask> get completedTasks =>
      _tasks.where((t) => t.isCompleted).toList();

  List<ScheduledTask> get todayTasks =>
      _tasks.where((t) => !t.isCompleted && t.isActive).take(5).toList();

  List<Map<String, dynamic>> get reminders => List.unmodifiable(_reminders);
  bool get isLoading => _isLoading;
  String? get errorMessage => _errorMessage;
  String get selectedFilter => _selectedFilter;

  TaskProvider({
    required LocalDbService db,
    LocalNotificationService? localNotifications,
    BriefingService? briefingService,
    EmailService? emailService,
    VoiceService? voiceService,
    this.getUserName,
    this.getSpokenName,
    bool skipAutoLoad = false,
  })  : _db = db,
        _localNotifications = localNotifications,
        _briefingService = briefingService,
        _emailService = emailService,
        _voiceService = voiceService {
    if (!skipAutoLoad) {
      loadTasks();
    }
  }

  String _safeUserName() => (getUserName?.call() ?? '').trim();
  String _safeSpokenName() {
    final s = (getSpokenName?.call() ?? '').trim();
    return s.isNotEmpty ? s : _safeUserName();
  }

  Future<void> _syncNotifications() async {
    await _localNotifications?.syncScheduledTasks(
      _tasks,
      voiceService: _voiceService,
      spokenName: _safeSpokenName(),
      userName: _safeUserName(),
    );
  }

  Future<void> loadTasks() async {
    _isLoading = true;
    _errorMessage = null;
    notifyListeners();

    try {
      final purgedLegacy = _db.consumePendingLegacyAlarmPurge();
      if (purgedLegacy.isNotEmpty && _localNotifications != null) {
        for (final item in purgedLegacy) {
          await _localNotifications!.cancelTaskSchedule(
            item['id'] ?? '',
            taskTitle: item['title'],
            voiceService: _voiceService,
            spokenName: _safeSpokenName(),
          );
        }
      }
      _tasks = List<ScheduledTask>.from(await _db.listTasks());
      _reminders = List<Map<String, dynamic>>.from(await _db.listReminders());
      await _syncNotifications();
    } catch (e) {
      DiagnosticLogService.instance.log('Tasks', 'loadTasks error: $e');
      _errorMessage = 'Could not load tasks right now.';
    } finally {
      _isLoading = false;
      notifyListeners();
    }
  }

  void setFilter(String filter) {
    _selectedFilter = filter;
    notifyListeners();
  }

  Future<void> toggleTaskStatus(String taskId) async {
    final index = _tasks.indexWhere((t) => t.id == taskId);
    if (index == -1) return;

    final next = await _db.toggleTask(taskId, caller: 'TaskProvider.toggleTask');
    if (next != null) {
      _tasks[index] = _tasks[index].copyWith(
        isActive: next,
        isCompleted: next ? false : _tasks[index].isCompleted,
      );
      notifyListeners();
      await _syncNotifications();
    }
  }

  Future<ScheduledTask?> addTask(Map<String, dynamic> taskData) async {
    _isLoading = true;
    notifyListeners();

    try {
      final created = await _db.createTask(
        title: (taskData['title'] ?? 'Reminder').toString(),
        description: (taskData['description'] ?? '').toString(),
        triggerType: (taskData['trigger_type'] ?? 'time').toString(),
        scheduleType: (taskData['schedule_type'] ?? 'daily').toString(),
        timeOfDay: taskData['time_of_day']?.toString(),
        dayOfWeek: taskData['day_of_week']?.toString(),
        cronExpression: taskData['cron_expression']?.toString(),
        eventType: taskData['event_type']?.toString(),
        taskType: (taskData['task_type'] ?? 'automation').toString(),
        isActive: taskData['is_active'] != false,
        caller: 'TaskProvider.addTask',
      );
      _tasks = List<ScheduledTask>.from(_tasks)..insert(0, created);
      await _syncNotifications();
      return created;
    } catch (e) {
      DiagnosticLogService.instance.log('Tasks', 'addTask error: $e');
      return null;
    } finally {
      _isLoading = false;
      notifyListeners();
    }
  }

  Future<bool> scheduleQuickOneMinuteAlert({
    required String title,
    String description = 'One-minute spoken reminder',
    String? userName,
    String? taskId,
  }) async {
    final spoken = _safeSpokenName();
    final display = (userName ?? _safeUserName()).trim();
    final ok = await _localNotifications?.scheduleSpokenOneShot(
      id: DateTime.now().millisecondsSinceEpoch % 8900 + 1000,
      delay: const Duration(minutes: 1),
      title: title,
      body: description,
      payload: 'quick_1m',
      voiceService: _voiceService,
      spokenName: spoken,
      userName: display,
      taskId: taskId,
      spokenText: LocalNotificationService.buildReminderSpeech(
        title: title,
        spokenName: spoken,
      ),
    );
    return ok == true;
  }

  Future<Map<String, dynamic>> runTaskNow(
    ScheduledTask task, {
    String? userName,
  }) async {
    final display = (userName ?? _safeUserName()).trim();
    final spoken = _safeSpokenName();
    String body = task.description.isNotEmpty ? task.description : task.title;

    if (task.taskType == 'briefing' && _briefingService != null) {
      final briefing = await _briefingService!.buildTodayBriefing(
        userName: display,
        spokenName: spoken,
      );
      body = briefing.speechText;
      if (_voiceService != null && _voiceService!.readUpdatesAloud) {
        await _voiceService!.speak(briefing.speechText);
      }
    } else if (task.scheduleType == 'email_arrival' && _emailService != null) {
      if (!_emailService!.isConfigured) {
        body = 'Email is not linked yet — connect it in Settings.';
      } else {
        try {
          final unread = await _emailService!.readUnreadEmails(maxResults: 3);
          body = unread.isEmpty
              ? 'Inbox is clear.'
              : '${unread.length} unread — latest: "${unread.first['subject']}".';
        } catch (_) {
          body = 'Could not check inbox right now.';
        }
      }
    } else if (_voiceService != null && _voiceService!.readUpdatesAloud) {
      await _voiceService!.speak(
        LocalNotificationService.buildReminderSpeech(
          title: task.title,
          spokenName: spoken,
        ),
      );
    }

    await _db.markTaskRan(task.id, caller: 'TaskProvider.runTaskNow');
    await _db.appendSystemChatMessage(
      text: buildReminderChatLine(
        taskTitle: task.title,
        note: task.description,
      ),
    );
    await _localNotifications?.showNow(
      id: task.id.hashCode.abs() % 89000,
      title: task.taskType == 'briefing' ? 'Morning Briefing' : 'Reminder',
      body: buildReminderNotificationBody(
        taskTitle: task.title,
        note: body,
        userName: display,
      ),
      payload: task.taskType == 'briefing' ? 'briefing' : 'task:${task.id}',
    );
    await loadTasks();

    return {'ok': true, 'task_id': task.id, 'result': body};
  }

  Future<ScheduledTask?> addDailyBriefingRoutine({
    TimeOfDay time = const TimeOfDay(hour: 8, minute: 30),
  }) async {
    final hh = time.hour.toString().padLeft(2, '0');
    final mm = time.minute.toString().padLeft(2, '0');
    return addTask({
      'title': 'Daily Morning Briefing',
      'description':
          'Reads your unread emails and today\'s calendar agenda aloud each morning',
      'trigger_type': 'time',
      'schedule_type': 'daily',
      'time_of_day': '$hh:$mm',
      'cron_expression': '${time.minute} ${time.hour} * * *',
      'task_type': 'briefing',
      'is_active': true,
    });
  }

  Future<void> deleteTask(String taskId, {String? userName}) async {
    ScheduledTask? removed;
    for (final t in _tasks) {
      if (t.id == taskId) {
        removed = t;
        break;
      }
    }
    _tasks.removeWhere((t) => t.id == taskId);
    notifyListeners();
    await _db.deleteTask(taskId, caller: 'TaskProvider.deleteTask');
    await _localNotifications?.cancelTaskSchedule(
      taskId,
      taskTitle: removed?.title,
      voiceService: _voiceService,
      spokenName: (userName ?? _safeSpokenName()).trim(),
    );
    await _syncNotifications();
  }

  Future<void> completeReminder(String reminderId) async {
    await _db.deleteReminder(reminderId);
    _reminders = await _db.listReminders();
    notifyListeners();
  }
}
