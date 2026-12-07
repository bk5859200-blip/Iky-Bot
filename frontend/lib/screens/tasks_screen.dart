import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_animate/flutter_animate.dart';
import 'package:provider/provider.dart';
import '../models/scheduled_task.dart';
import '../providers/settings_provider.dart';
import '../providers/task_provider.dart';
import '../services/local_notification_service.dart';
import '../theme/app_colors.dart';
import '../utils/time_formatter.dart';
import '../widgets/celebration_burst.dart';
import '../widgets/pressable.dart';
import '../widgets/skeleton_card.dart';
import '../widgets/task_card.dart';

class TasksScreen extends StatefulWidget {
  const TasksScreen({super.key});

  static void showCreateSheet(BuildContext context) {
    const _TasksSheetHelper().show(context);
  }

  @override
  State<TasksScreen> createState() => _TasksScreenState();
}

class _TasksScreenState extends State<TasksScreen> {
  String? _celebrationText;

  void _showCelebration(String text) {
    HapticFeedback.mediumImpact();
    setState(() => _celebrationText = text);
    Future.delayed(const Duration(seconds: 3), () {
      if (mounted && _celebrationText == text) {
        setState(() => _celebrationText = null);
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final pal = IkyPalette.of(context);
    final taskProvider = context.watch<TaskProvider>();
    final localNotif = context.watch<LocalNotificationService?>();
    final settings = context.watch<SettingsProvider>();
    final tasks = taskProvider.tasks;

    return Scaffold(
      backgroundColor: pal.bg,
      appBar: AppBar(
        title: Text(
          'Tasks & Routines',
          style: TextStyle(
            fontSize: 24,
            fontWeight: FontWeight.w700,
            color: pal.textPrimary,
            letterSpacing: -0.4,
          ),
        ),
        actions: [
          IconButton(
            tooltip: 'Schedule 1-min spoken reminder',
            icon: Icon(Icons.timer_outlined, color: pal.textPrimary),
            onPressed: () async {
              final ok = await taskProvider.scheduleQuickOneMinuteAlert(
                title: 'Quick Reminder',
                description: 'Scheduled 1-minute spoken reminder',
                userName: settings.userName,
              );
              if (ok && context.mounted) {
                _showCelebration('Spoken reminder set for 1 minute from now!');
              }
            },
          ),
          Padding(
            padding: const EdgeInsets.only(right: 12),
            child: Pressable(
              onTap: () => const _TasksSheetHelper().show(
                context,
                onCreated: (title) => _showCelebration('Added "$title"!'),
              ),
              borderRadius: BorderRadius.circular(24),
              child: Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 16, vertical: 9),
                decoration: BoxDecoration(
                  color: pal.pillBg,
                  borderRadius: BorderRadius.circular(24),
                ),
                child: Row(
                  children: [
                    Icon(Icons.add_rounded, size: 18, color: pal.pillFg),
                    const SizedBox(width: 4),
                    Text(
                      'New',
                      style: TextStyle(
                        color: pal.pillFg,
                        fontWeight: FontWeight.w600,
                        fontSize: 13.5,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
      body: Column(
        children: [
          if (_celebrationText != null)
            CelebrationOverlay(message: _celebrationText!),

          Padding(
            padding: const EdgeInsets.fromLTRB(20, 8, 20, 10),
            child: Row(
              children: [
                Expanded(
                  child: SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: Row(
                      children: [
                        _filterChip(pal, taskProvider, 'all', 'All'),
                        const SizedBox(width: 8),
                        _filterChip(pal, taskProvider, 'active', 'Active'),
                        const SizedBox(width: 8),
                        _filterChip(pal, taskProvider, 'paused', 'Paused'),
                        const SizedBox(width: 8),
                        _filterChip(pal, taskProvider, 'completed', 'Completed'),
                      ],
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                if (localNotif != null)
                  Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                    decoration: BoxDecoration(
                      color: pal.card,
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(color: pal.border),
                    ),
                    child: Row(
                      children: [
                        const Icon(Icons.notifications_active_outlined,
                            size: 14, color: AppColors.statusActive),
                        const SizedBox(width: 4),
                        TweenAnimationBuilder<int>(
                          tween: IntTween(
                              begin: 0, end: localNotif.scheduledCount),
                          duration: const Duration(milliseconds: 350),
                          builder: (_, val, __) => Text(
                            '$val active',
                            style: TextStyle(
                              fontSize: 11.5,
                              fontWeight: FontWeight.w600,
                              color: pal.textSecondary,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
              ],
            ),
          ),

          Expanded(
            child: taskProvider.isLoading && tasks.isEmpty
                ? ListView(
                    padding: const EdgeInsets.symmetric(
                        horizontal: 20, vertical: 8),
                    children: const [
                      SkeletonCard(height: 132),
                      SizedBox(height: 14),
                      SkeletonCard(height: 132),
                    ],
                  )
                : RefreshIndicator(
                    onRefresh: taskProvider.loadTasks,
                    child: tasks.isEmpty
                        ? ListView(
                            padding: const EdgeInsets.all(28),
                            children: [
                              const SizedBox(height: 40),
                              Container(
                                padding: const EdgeInsets.all(24),
                                decoration: BoxDecoration(
                                  color: pal.card,
                                  borderRadius: BorderRadius.circular(24),
                                  border: Border.all(color: pal.border),
                                ),
                                child: Column(
                                  children: [
                                    Icon(Icons.alarm_add_rounded,
                                            size: 42, color: pal.textSecondary)
                                        .animate(onPlay: (c) => c.repeat(reverse: true))
                                        .scale(
                                          begin: const Offset(0.95, 0.95),
                                          end: const Offset(1.05, 1.05),
                                          duration: 1400.ms,
                                        ),
                                    const SizedBox(height: 12),
                                    Text(
                                      'Nothing queued here',
                                      style: TextStyle(
                                        fontSize: 17,
                                        fontWeight: FontWeight.w600,
                                        color: pal.textPrimary,
                                      ),
                                    ),
                                    const SizedBox(height: 6),
                                    Text(
                                      'Tap + New or ask Iky in Chat to set up a daily, weekday, or one-time spoken reminder.',
                                      textAlign: TextAlign.center,
                                      style: TextStyle(
                                        fontSize: 13.5,
                                        color: pal.textSecondary,
                                      ),
                                    ),
                                    const SizedBox(height: 16),
                                    Wrap(
                                      spacing: 10,
                                      runSpacing: 10,
                                      alignment: WrapAlignment.center,
                                      children: [
                                        ElevatedButton.icon(
                                          onPressed: () =>
                                              const _TasksSheetHelper().show(
                                            context,
                                            onCreated: (title) =>
                                                _showCelebration('Added "$title"!'),
                                          ),
                                          icon: const Icon(Icons.add_rounded, size: 18),
                                          label: const Text('Create Routine'),
                                        ),
                                        OutlinedButton.icon(
                                          onPressed: () async {
                                            final added = await taskProvider
                                                .addDailyBriefingRoutine(
                                              time: settings.briefingTime,
                                            );
                                            if (added != null && context.mounted) {
                                              _showCelebration(
                                                  'Added daily briefing!');
                                            }
                                          },
                                          icon: const Icon(
                                              Icons.wb_sunny_outlined,
                                              size: 18),
                                          label: const Text(
                                              'Add a daily briefing'),
                                        ),
                                      ],
                                    ),
                                  ],
                                ),
                              ),
                            ],
                          )
                        : ListView.builder(
                            padding: const EdgeInsets.fromLTRB(20, 6, 20, 24),
                            itemCount: tasks.length,
                            itemBuilder: (context, index) {
                              final ScheduledTask task = tasks[index];
                              return Dismissible(
                                key: ValueKey(task.id),
                                direction: DismissDirection.endToStart,
                                background: Container(
                                  margin: const EdgeInsets.only(bottom: 14),
                                  padding: const EdgeInsets.only(right: 24),
                                  alignment: Alignment.centerRight,
                                  decoration: BoxDecoration(
                                    color: AppColors.danger,
                                    borderRadius: BorderRadius.circular(22),
                                  ),
                                  child: const Icon(
                                    Icons.delete_outline_rounded,
                                    color: Colors.white,
                                    size: 26,
                                  ),
                                ),
                                onDismissed: (_) {
                                  HapticFeedback.mediumImpact();
                                  taskProvider.deleteTask(
                                    task.id,
                                    userName: settings.userName,
                                  );
                                  ScaffoldMessenger.of(context).showSnackBar(
                                    SnackBar(
                                      content: Text('Removed "${task.title}"'),
                                      duration: const Duration(seconds: 2),
                                    ),
                                  );
                                },
                                child: TaskCard(
                                  task: task,
                                  onToggle: () {
                                    HapticFeedback.selectionClick();
                                    taskProvider.toggleTaskStatus(task.id);
                                  },
                                  onDelete: () => taskProvider.deleteTask(
                                    task.id,
                                    userName: settings.userName,
                                  ),
                                  onRunNow: task.isCompleted
                                      ? null
                                      : () async {
                                          final res = await taskProvider.runTaskNow(
                                            task,
                                            userName: settings.userName,
                                          );
                                          if (context.mounted) {
                                            _showCelebration(
                                              'Done: "${task.title}" (${res['result']})',
                                            );
                                          }
                                        },
                                ),
                              );
                            },
                          ),
                  ),
          ),
        ],
      ),
    );
  }

  Widget _filterChip(
    IkyPalette pal,
    TaskProvider provider,
    String id,
    String label,
  ) {
    final active = provider.selectedFilter == id;
    return Pressable(
      onTap: () => provider.setFilter(id),
      borderRadius: BorderRadius.circular(20),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 180),
        padding: const EdgeInsets.symmetric(horizontal: 15, vertical: 8),
        decoration: BoxDecoration(
          color: active ? pal.pillBg : pal.card,
          borderRadius: BorderRadius.circular(20),
          border: Border.all(
            color: active ? pal.pillBg : pal.border,
          ),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 13,
            fontWeight: FontWeight.w600,
            color: active ? pal.pillFg : pal.textSecondary,
          ),
        ),
      ),
    );
  }
}

class _TasksSheetHelper {
  const _TasksSheetHelper();

  static const List<Map<String, String>> _weekDays = [
    {'id': 'mon', 'label': 'Mon'},
    {'id': 'tue', 'label': 'Tue'},
    {'id': 'wed', 'label': 'Wed'},
    {'id': 'thu', 'label': 'Thu'},
    {'id': 'fri', 'label': 'Fri'},
    {'id': 'sat', 'label': 'Sat'},
    {'id': 'sun', 'label': 'Sun'},
  ];

  void show(
    BuildContext context, {
    void Function(String title)? onCreated,
  }) {
    final pal = IkyPalette.of(context);
    final titleCtrl = TextEditingController();
    final descCtrl = TextEditingController();

    String triggerType = 'time';
    String scheduleType = 'daily';
    String timeOfDay = '08:30';
    String dayOfWeek = 'mon';
    String? validationError;

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: pal.bg,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
      ),
      builder: (ctx) {
        return StatefulBuilder(
          builder: (context, setModalState) {
            final bottomInset = MediaQuery.of(context).viewInsets.bottom;
            return Padding(
              padding: EdgeInsets.only(bottom: bottomInset),
              child: ConstrainedBox(
                constraints: BoxConstraints(
                  maxHeight: MediaQuery.of(context).size.height * 0.85,
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Padding(
                      padding: const EdgeInsets.fromLTRB(22, 14, 14, 8),
                      child: Column(
                        children: [
                          Container(
                            width: 40,
                            height: 4,
                            decoration: BoxDecoration(
                              color: pal.border,
                              borderRadius: BorderRadius.circular(4),
                            ),
                          ),
                          const SizedBox(height: 10),
                          Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              Text(
                                'New Routine',
                                style: TextStyle(
                                  fontSize: 22,
                                  fontWeight: FontWeight.w700,
                                  color: pal.textPrimary,
                                ),
                              ),
                              IconButton(
                                icon: const Icon(Icons.close_rounded),
                                onPressed: () => Navigator.pop(ctx),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                    Divider(height: 1, color: pal.border),
                    Flexible(
                      child: SingleChildScrollView(
                        padding: const EdgeInsets.fromLTRB(22, 18, 22, 18),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            TextField(
                              controller: titleCtrl,
                              decoration: const InputDecoration(
                                labelText: 'Title',
                                hintText: 'e.g. Revise DBMS every weekday',
                              ),
                            ),
                            const SizedBox(height: 12),
                            TextField(
                              controller: descCtrl,
                              decoration: const InputDecoration(
                                labelText: 'Note (optional)',
                                hintText: 'Shown in reminder alert',
                              ),
                            ),
                            const SizedBox(height: 18),
                            Text(
                              'Trigger',
                              style: TextStyle(
                                fontSize: 14,
                                fontWeight: FontWeight.w600,
                                color: pal.textPrimary,
                              ),
                            ),
                            const SizedBox(height: 8),
                            Row(
                              children: [
                                Expanded(
                                  child: ChoiceChip(
                                    showCheckmark: false,
                                    label: const SizedBox(
                                      width: double.infinity,
                                      child: FittedBox(
                                        fit: BoxFit.scaleDown,
                                        child: Text('Scheduled Time'),
                                      ),
                                    ),
                                    selected: triggerType == 'time',
                                    onSelected: (_) => setModalState(() {
                                      triggerType = 'time';
                                    }),
                                  ),
                                ),
                                const SizedBox(width: 10),
                                Expanded(
                                  child: ChoiceChip(
                                    showCheckmark: false,
                                    label: const SizedBox(
                                      width: double.infinity,
                                      child: FittedBox(
                                        fit: BoxFit.scaleDown,
                                        child: Text('New Email'),
                                      ),
                                    ),
                                    selected: triggerType == 'event',
                                    onSelected: (_) => setModalState(() {
                                      triggerType = 'event';
                                    }),
                                  ),
                                ),
                              ],
                            ),
                            if (triggerType == 'time') ...[
                              const SizedBox(height: 16),
                              Text(
                                'Repeat',
                                style: TextStyle(
                                  fontSize: 14,
                                  fontWeight: FontWeight.w600,
                                  color: pal.textPrimary,
                                ),
                              ),
                              const SizedBox(height: 8),
                              Wrap(
                                spacing: 8,
                                runSpacing: 8,
                                children: [
                                  _freqChip('daily', 'Daily', scheduleType,
                                      (v) => setModalState(() => scheduleType = v)),
                                  _freqChip('weekdays', 'Weekdays', scheduleType,
                                      (v) => setModalState(() => scheduleType = v)),
                                  _freqChip('weekly', 'Weekly', scheduleType,
                                      (v) => setModalState(() => scheduleType = v)),
                                  _freqChip('one_off', 'Once', scheduleType,
                                      (v) => setModalState(() => scheduleType = v)),
                                ],
                              ),
                              if (scheduleType == 'weekly') ...[
                                const SizedBox(height: 12),
                                Wrap(
                                  spacing: 6,
                                  children: _weekDays.map((d) {
                                    return ChoiceChip(
                                      label: Text(d['label']!),
                                      selected: dayOfWeek == d['id'],
                                      onSelected: (_) => setModalState(() {
                                        dayOfWeek = d['id']!;
                                      }),
                                    );
                                  }).toList(),
                                ),
                              ],
                              const SizedBox(height: 14),
                              Material(
                                color: pal.card,
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(16),
                                  side: BorderSide(color: pal.border),
                                ),
                                child: ListTile(
                                  leading:
                                      const Icon(Icons.access_time_rounded),
                                  title: const Text('Time'),
                                  trailing: Text(
                                    TimeFormatter.formatHhMm(
                                      timeOfDay,
                                      use24Hour: context
                                          .read<SettingsProvider?>()
                                          ?.use24HourFormat,
                                    ),
                                    style: const TextStyle(
                                      fontSize: 16,
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                  onTap: () async {
                                    final parts = timeOfDay.split(':');
                                    final use24 = context
                                            .read<SettingsProvider?>()
                                            ?.use24HourFormat ??
                                        TimeFormatter.defaultUse24Hour;
                                    final picked = await showTimePicker(
                                      context: context,
                                      initialTime: TimeOfDay(
                                        hour: int.tryParse(parts[0]) ?? 8,
                                        minute: int.tryParse(parts[1]) ?? 30,
                                      ),
                                      builder: (pCtx, child) => MediaQuery(
                                        data: MediaQuery.of(pCtx).copyWith(
                                          alwaysUse24HourFormat: use24,
                                        ),
                                        child: child ?? const SizedBox.shrink(),
                                      ),
                                    );
                                    if (picked != null) {
                                      setModalState(() {
                                        timeOfDay =
                                            '${picked.hour.toString().padLeft(2, '0')}:${picked.minute.toString().padLeft(2, '0')}';
                                      });
                                    }
                                  },
                                ),
                              ),
                            ],
                            if (validationError != null) ...[
                              const SizedBox(height: 12),
                              Text(
                                validationError!,
                                style: const TextStyle(
                                  color: AppColors.danger,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ],
                            const SizedBox(height: 20),
                            SizedBox(
                              width: double.infinity,
                              child: ElevatedButton(
                                onPressed: () async {
                                  final title = titleCtrl.text.trim();
                                  if (title.isEmpty) {
                                    setModalState(() => validationError =
                                        'Please enter a title.');
                                    return;
                                  }

                                  final timeParts = timeOfDay.split(':');
                                  final hh = int.tryParse(timeParts[0]) ?? 8;
                                  final mm = int.tryParse(timeParts[1]) ?? 30;

                                  String finalScheduleType = scheduleType;
                                  String? cronExpr;
                                  String? dow;
                                  if (scheduleType == 'weekdays') {
                                    finalScheduleType = 'cron';
                                    cronExpr = '$mm $hh * * 1-5';
                                    dow = 'mon-fri';
                                  } else if (scheduleType == 'weekly') {
                                    dow = dayOfWeek;
                                  }

                                  final taskProvider =
                                      context.read<TaskProvider>();
                                  await taskProvider.addTask({
                                    'title': title,
                                    'description': descCtrl.text.trim(),
                                    'trigger_type': triggerType,
                                    'schedule_type': triggerType == 'event'
                                        ? 'email_arrival'
                                        : finalScheduleType,
                                    'time_of_day':
                                        triggerType == 'time' ? timeOfDay : null,
                                    'day_of_week': dow,
                                    'cron_expression': cronExpr,
                                    'event_type': triggerType == 'event'
                                        ? 'new_email'
                                        : null,
                                  });

                                  if (ctx.mounted) Navigator.pop(ctx);
                                  onCreated?.call(title);
                                },
                                child: const Text('Save Reminder'),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            );
          },
        );
      },
    );
  }

  Widget _freqChip(
    String id,
    String label,
    String current,
    ValueChanged<String> onSelect,
  ) {
    return ChoiceChip(
      label: Text(label),
      selected: current == id,
      onSelected: (_) => onSelect(id),
    );
  }
}
