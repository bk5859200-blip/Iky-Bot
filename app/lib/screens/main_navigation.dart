import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import 'package:quick_actions/quick_actions.dart';
import '../providers/chat_provider.dart';
import '../providers/settings_provider.dart';
import '../providers/task_provider.dart';
import '../services/app_updater_service.dart';
import '../services/briefing_service.dart';
import '../services/google_auth_service.dart';
import '../services/local_notification_service.dart';
import '../services/secret_store_service.dart';
import '../services/voice_service.dart';
import '../theme/app_colors.dart';
import '../widgets/pressable.dart';
import 'chat_screen.dart';
import 'home_screen.dart';
import 'settings_screen.dart';
import 'tasks_screen.dart';

class MainNavigation extends StatefulWidget {
  const MainNavigation({super.key});

  @override
  State<MainNavigation> createState() => _MainNavigationState();
}

class _MainNavigationState extends State<MainNavigation>
    with WidgetsBindingObserver {
  int _currentIndex = 0;
  Timer? _briefingCheckTimer;
  String? _spokenDateKey;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _initLauncherShortcuts();
    _briefingCheckTimer = Timer.periodic(
      const Duration(seconds: 45),
      (_) => _checkForegroundBriefing(),
    );
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final notif = context.read<LocalNotificationService?>();
      if (notif != null) {
        if (notif.pendingOpenChat) {
          notif.clearPendingOpenChat();
          _openChatFromNotification();
        }
        notif.onNotificationTap = (payload) {
          if (!mounted) return;
          if (payload != null && payload.contains('briefing')) {
            final voice = context.read<VoiceService>();
            final settings = context.read<SettingsProvider>();
            if (voice.readUpdatesAloud) {
              context
                  .read<BriefingService>()
                  .buildTodayBriefing(
                    userName: settings.userName,
                    spokenName: settings.spokenName,
                  )
                  .then((b) => voice.speak(b.speechText));
            }
          }
          _openChatFromNotification();
        };
        notif.onTaskDoneFromNotification = () {
          if (mounted) {
            context.read<TaskProvider>().loadTasks();
          }
        };
      }
      final voice = context.read<VoiceService>();
      voice.onVolumeHint = (msg) {
        if (!mounted) return;
        ScaffoldMessenger.of(context)
          ..hideCurrentSnackBar()
          ..showSnackBar(
            SnackBar(
              content: Text(msg),
              duration: const Duration(seconds: 4),
            ),
          );
      };
    });
  }

  void _openChatFromNotification() {
    if (!mounted) return;
    context.read<ChatProvider>().reloadActiveConversation();
    context.read<TaskProvider>().loadTasks();
    _onTabSelected(1);
  }

  void _initLauncherShortcuts() {
    if (kIsWeb) return;
    try {
      const quickActions = QuickActions();
      quickActions.initialize((type) {
        if (!mounted) return;
        if (type == 'new_task') {
          _onTabSelected(2, openCreateTask: true);
        } else if (type == 'ask_iky') {
          _onTabSelected(1);
        }
      });
      quickActions.setShortcutItems(const <ShortcutItem>[
        ShortcutItem(
          type: 'new_task',
          localizedTitle: 'New task',
          icon: 'ic_launcher',
        ),
        ShortcutItem(
          type: 'ask_iky',
          localizedTitle: 'Ask Iky',
          icon: 'ic_launcher',
        ),
      ]);
    } catch (_) {}
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _briefingCheckTimer?.cancel();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && mounted) {
      context.read<SettingsProvider>().refreshCalendarAccess();
      context.read<TaskProvider>().loadTasks();
      context.read<ChatProvider>().reloadActiveConversation();
      final secrets = context.read<SecretStoreService?>();
      if (secrets != null && secrets.hasGoogleAuth) {
        unawaited(context.read<GoogleAuthService?>()?.restoreSessionSilently());
      }
      _checkForegroundBriefing();
    }
  }

  Future<void> _checkForegroundBriefing() async {
    if (!mounted) return;
    final voiceService = context.read<VoiceService>();
    if (!voiceService.readUpdatesAloud || voiceService.isSpeaking) return;

    final taskProvider = context.read<TaskProvider>();
    final now = DateTime.now();
    final todayKey = '${now.year}-${now.month}-${now.day}';
    if (_spokenDateKey == todayKey) return;

    final briefingTask = taskProvider.tasks.where(
      (t) => t.isActive && t.taskType == 'briefing' && t.timeOfDay != null,
    );
    for (final t in briefingTask) {
      final parts = t.timeOfDay!.split(':');
      final hh = int.tryParse(parts[0]);
      final mm = parts.length > 1 ? int.tryParse(parts[1]) : 0;
      if (hh == now.hour && mm == now.minute) {
        _spokenDateKey = todayKey;
        final settings = context.read<SettingsProvider>();
        final briefing = await context
            .read<BriefingService>()
            .buildTodayBriefing(
              userName: settings.userName,
              spokenName: settings.spokenName,
            );
        await voiceService.speak(briefing.speechText);
        break;
      }
    }
  }

  void _onTabSelected(int index, {bool openCreateTask = false}) {
    if (_currentIndex != index) {
      HapticFeedback.selectionClick();
      setState(() => _currentIndex = index);
    }
    if (openCreateTask && index == 2) {
      context.read<TaskProvider>().setSegment('todo');
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) {
          TasksScreen.showCreateSheet(context, todoMode: true);
        }
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final pal = IkyPalette.of(context);
    final updater = context.watch<AppUpdaterService?>();
    final List<Widget> screens = [
      HomeScreen(onNavigateTab: _onTabSelected),
      ChatScreen(onNavigateTab: _onTabSelected),
      const TasksScreen(),
      const SettingsScreen(),
    ];

    final navItems = [
      (icon: Icons.home_rounded, label: 'Home'),
      (icon: Icons.chat_bubble_rounded, label: 'Chat'),
      (icon: Icons.check_circle_rounded, label: 'Tasks'),
      (icon: Icons.settings_rounded, label: 'Settings'),
    ];

    return PopScope(
      canPop: _currentIndex == 0,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && _currentIndex != 0) {
          _onTabSelected(0);
        }
      },
      child: Scaffold(
        backgroundColor: pal.bg,
      body: AnimatedSwitcher(
        duration: const Duration(milliseconds: 220),
        switchInCurve: Curves.linear,
        switchOutCurve: Curves.linear,
        transitionBuilder: (child, anim) {
          final isIncoming = child.key == ValueKey<int>(_currentIndex);
          final fade = isIncoming
              ? anim.drive(
                  CurveTween(
                    curve: const Interval(0.45, 1.0, curve: Curves.easeOutCubic),
                  ),
                )
              : anim.drive(
                  CurveTween(
                    curve: const Interval(0.60, 1.0, curve: Curves.easeInCubic),
                  ),
                );
          return FadeTransition(
            opacity: fade,
            child: child,
          );
        },
        child: KeyedSubtree(
          key: ValueKey<int>(_currentIndex),
          child: screens[_currentIndex],
        ),
      ),
      bottomNavigationBar: SafeArea(
        child: Container(
          margin: const EdgeInsets.fromLTRB(16, 4, 16, 10),
          padding: const EdgeInsets.all(6),
          height: 64,
          decoration: BoxDecoration(
            color: pal.card,
            borderRadius: BorderRadius.circular(32),
            border: Border.all(color: pal.border),
            boxShadow: const [
              BoxShadow(
                color: Color(0x14000000),
                blurRadius: 18,
                offset: Offset(0, 6),
              ),
            ],
          ),
          child: LayoutBuilder(
            builder: (context, constraints) {
              final tabWidth = constraints.maxWidth / navItems.length;
              return Stack(
                children: [
                  AnimatedPositioned(
                    duration: const Duration(milliseconds: 260),
                    curve: Curves.easeOutBack,
                    left: _currentIndex * tabWidth,
                    top: 0,
                    bottom: 0,
                    width: tabWidth,
                    child: Container(
                      decoration: BoxDecoration(
                        color: pal.pillBg,
                        borderRadius: BorderRadius.circular(26),
                      ),
                    ),
                  ),
                  Row(
                    children: List.generate(navItems.length, (index) {
                      final active = _currentIndex == index;
                      final item = navItems[index];
                      return Expanded(
                        child: Pressable(
                          enableHaptic: false,
                          onTap: () => _onTabSelected(index),
                          borderRadius: BorderRadius.circular(26),
                          child: SizedBox(
                            height: double.infinity,
                            child: Padding(
                              padding: const EdgeInsets.symmetric(horizontal: 3),
                              child: Row(
                                mainAxisAlignment: MainAxisAlignment.center,
                                children: [
                                  AnimatedScale(
                                    scale: active ? 1.06 : 0.96,
                                    duration: const Duration(milliseconds: 220),
                                    curve: Curves.easeOutBack,
                                    child: Stack(
                                      clipBehavior: Clip.none,
                                      children: [
                                        Icon(
                                          item.icon,
                                          size: 18,
                                          color: active
                                              ? pal.pillFg
                                              : pal.textSecondary,
                                        ),
                                        if (index == 3 &&
                                            (updater?.hasAvailableUpdate ??
                                                false))
                                          Positioned(
                                            right: -3,
                                            top: -2,
                                            child: Container(
                                              width: 8,
                                              height: 8,
                                              decoration: const BoxDecoration(
                                                color: AppColors.danger,
                                                shape: BoxShape.circle,
                                              ),
                                            ),
                                          ),
                                      ],
                                    ),
                                  ),
                                  if (active) ...[
                                    const SizedBox(width: 4),
                                    Flexible(
                                      child: FittedBox(
                                        fit: BoxFit.scaleDown,
                                        child: Text(
                                          item.label,
                                          maxLines: 1,
                                          softWrap: false,
                                          style: TextStyle(
                                            color: pal.pillFg,
                                            fontSize: 11.5,
                                            fontWeight: FontWeight.w600,
                                          ),
                                        ),
                                      ),
                                    ),
                                  ],
                                ],
                              ),
                            ),
                          ),
                        ),
                      );
                    }),
                  ),
                ],
              );
            },
          ),
        ),
      ),
      ),
    );
  }
}
