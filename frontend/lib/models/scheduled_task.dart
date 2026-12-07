class ScheduledTask {
  final String id;
  final String title;
  final String description;
  final String triggerType; // "time" or "event"
  final String scheduleType; // "cron", "daily", "weekly", "one_off", "email_arrival"
  final String? cronExpression;
  final String? timeOfDay; // e.g. "08:30"
  final String? dayOfWeek; // e.g. "mon", "fri"
  final String? eventType; // e.g. "new_email"
  final bool isActive;
  final bool isCompleted;
  final DateTime? completedAt;
  final bool notifyTelegram;
  final DateTime? lastRun;
  final DateTime? nextRun;
  final String taskType; // "summary", "reminder", "automation", "briefing"
  final Map<String, dynamic>? metadata;

  ScheduledTask({
    required this.id,
    required this.title,
    required this.description,
    required this.triggerType,
    required this.scheduleType,
    this.cronExpression,
    this.timeOfDay,
    this.dayOfWeek,
    this.eventType,
    this.isActive = true,
    this.isCompleted = false,
    this.completedAt,
    this.notifyTelegram = false,
    this.lastRun,
    this.nextRun,
    this.taskType = "automation",
    this.metadata,
  });

  factory ScheduledTask.fromJson(Map<String, dynamic> json) {
    return ScheduledTask(
      id: json['id'] ?? '',
      title: json['title'] ?? '',
      description: json['description'] ?? '',
      triggerType: json['trigger_type'] ?? 'time',
      scheduleType: json['schedule_type'] ?? 'daily',
      cronExpression: json['cron_expression'],
      timeOfDay: json['time_of_day'],
      dayOfWeek: json['day_of_week'],
      eventType: json['event_type'],
      isActive: json['is_active'] ?? true,
      isCompleted: json['is_completed'] ?? false,
      completedAt: json['completed_at'] != null
          ? DateTime.tryParse(json['completed_at'])
          : null,
      notifyTelegram: json['notify_telegram'] ?? false,
      lastRun: json['last_run'] != null ? DateTime.tryParse(json['last_run']) : null,
      nextRun: json['next_run'] != null ? DateTime.tryParse(json['next_run']) : null,
      taskType: json['task_type'] ?? 'automation',
      metadata: json['metadata'] != null ? Map<String, dynamic>.from(json['metadata']) : null,
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'id': id,
      'title': title,
      'description': description,
      'trigger_type': triggerType,
      'schedule_type': scheduleType,
      'cron_expression': cronExpression,
      'time_of_day': timeOfDay,
      'day_of_week': dayOfWeek,
      'event_type': eventType,
      'is_active': isActive,
      'is_completed': isCompleted,
      'completed_at': completedAt?.toIso8601String(),
      'notify_telegram': notifyTelegram,
      'last_run': lastRun?.toIso8601String(),
      'next_run': nextRun?.toIso8601String(),
      'task_type': taskType,
      'metadata': metadata,
    };
  }

  ScheduledTask copyWith({
    String? id,
    String? title,
    String? description,
    String? triggerType,
    String? scheduleType,
    String? cronExpression,
    String? timeOfDay,
    String? dayOfWeek,
    String? eventType,
    bool? isActive,
    bool? isCompleted,
    DateTime? completedAt,
    bool? notifyTelegram,
    DateTime? lastRun,
    DateTime? nextRun,
    String? taskType,
    Map<String, dynamic>? metadata,
  }) {
    return ScheduledTask(
      id: id ?? this.id,
      title: title ?? this.title,
      description: description ?? this.description,
      triggerType: triggerType ?? this.triggerType,
      scheduleType: scheduleType ?? this.scheduleType,
      cronExpression: cronExpression ?? this.cronExpression,
      timeOfDay: timeOfDay ?? this.timeOfDay,
      dayOfWeek: dayOfWeek ?? this.dayOfWeek,
      eventType: eventType ?? this.eventType,
      isActive: isActive ?? this.isActive,
      isCompleted: isCompleted ?? this.isCompleted,
      completedAt: completedAt ?? this.completedAt,
      notifyTelegram: notifyTelegram ?? this.notifyTelegram,
      lastRun: lastRun ?? this.lastRun,
      nextRun: nextRun ?? this.nextRun,
      taskType: taskType ?? this.taskType,
      metadata: metadata ?? this.metadata,
    );
  }
}
