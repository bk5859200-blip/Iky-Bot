import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import 'providers/chat_provider.dart';
import 'providers/settings_provider.dart';
import 'providers/task_provider.dart';
import 'screens/main_navigation.dart';
import 'screens/onboarding_screen.dart';
import 'services/alarm_audio_service.dart';
import 'services/app_updater_service.dart';
import 'services/background_worker.dart';
import 'services/briefing_service.dart';
import 'services/calendar_service.dart';
import 'services/diagnostic_log_service.dart';
import 'services/email_service.dart';
import 'services/gemini_agent_service.dart';
import 'services/google_auth_service.dart';
import 'services/local_db_service.dart';
import 'services/local_notification_service.dart';
import 'services/memory_service.dart';
import 'services/secret_store_service.dart';
import 'services/voice_service.dart';
import 'theme/app_colors.dart';
import 'theme/app_theme.dart';
import 'widgets/iky_logo.dart';
import 'widgets/pressable.dart';

final GlobalKey<ScaffoldMessengerState> ikyMessengerKey =
    GlobalKey<ScaffoldMessengerState>();

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await SystemChrome.setPreferredOrientations([DeviceOrientation.portraitUp]);

  await DiagnosticLogService.instance.initialize();

  final secretStore = SecretStoreService();
  await secretStore.initialize();

  final updaterService = AppUpdaterService();
  await updaterService.initialize();

  final dbService = LocalDbService(secrets: secretStore);
  await dbService.initialize();

  final googleAuthService = GoogleAuthService(secretStore);
  final emailService =
      EmailService(secretStore, googleAuth: googleAuthService);
  final calendarService =
      CalendarService(secretStore, googleAuth: googleAuthService);
  final briefingService =
      BriefingService(dbService, emailService, calendarService);
  final voiceService = VoiceService(secretStore);
  final memoryService = MemoryService(db: dbService, secrets: secretStore);

  void showSnackHint(String msg) {
    ikyMessengerKey.currentState?.showSnackBar(
      SnackBar(
        content: Text(msg),
        duration: const Duration(seconds: 2),
        behavior: SnackBarBehavior.floating,
      ),
    );
  }

  voiceService.onVoiceUnavailable = showSnackHint;
  voiceService.onVolumeHint = showSnackHint;

  await AlarmAudioService.initialize();
  final localNotificationService = LocalNotificationService();
  await localNotificationService.initialize(requestPermissions: false);
  await BackgroundWorkerService.initializeAndSchedule();

  final agentService = GeminiAgentService(
    secrets: secretStore,
    db: dbService,
    email: emailService,
    calendar: calendarService,
    notifications: localNotificationService,
    voice: voiceService,
    briefing: briefingService,
  );
  unawaited(agentService.discoverFastestModel());
  unawaited(updaterService.silentAutoCheckOnStartup());
  if (secretStore.hasGoogleAuth) {
    unawaited(googleAuthService.restoreSessionSilently());
  }

  final settingsProvider = SettingsProvider(
    secrets: secretStore,
    db: dbService,
    email: emailService,
    googleAuth: googleAuthService,
    calendar: calendarService,
    voice: voiceService,
    notifications: localNotificationService,
  );

  localNotificationService.onNotificationTap = (payload) {
    if (payload != null &&
        payload.contains('briefing') &&
        voiceService.readUpdatesAloud) {
      briefingService
          .buildTodayBriefing(
            userName: settingsProvider.userName,
            spokenName: settingsProvider.spokenName,
          )
          .then((b) => voiceService.speak(b.speechText));
    }
  };

  agentService.getUserName = () => settingsProvider.userName;
  agentService.getSpokenName = () => settingsProvider.spokenName;
  agentService.getDefaultTodoReminderHhMm =
      () => settingsProvider.defaultTodoReminderHhMm;

  final taskProvider = TaskProvider(
    db: dbService,
    localNotifications: localNotificationService,
    briefingService: briefingService,
    emailService: emailService,
    voiceService: voiceService,
    calendarService: calendarService,
    getUserName: () => settingsProvider.userName,
    getSpokenName: () => settingsProvider.spokenName,
  );
  taskProvider.getDefaultTodoReminderHhMm =
      () => settingsProvider.defaultTodoReminderHhMm;

  localNotificationService.onTaskDoneFromNotification =
      () => unawaited(taskProvider.loadTasks());

  final chatProvider = ChatProvider(
    db: dbService,
    agent: agentService,
    voiceService: voiceService,
    taskProvider: taskProvider,
    memoryService: memoryService,
    getUserName: () => settingsProvider.userName,
  );
  memoryService.isLearnEnabled = () => settingsProvider.learnFromChats;

  settingsProvider.onProfileNameChanged = chatProvider.refreshGreetingIfApplicable;

  runApp(
    MultiProvider(
      providers: [
        ChangeNotifierProvider.value(value: secretStore),
        ChangeNotifierProvider.value(value: updaterService),
        Provider.value(value: agentService),
        Provider.value(value: dbService),
        Provider.value(value: googleAuthService),
        Provider.value(value: emailService),
        Provider.value(value: calendarService),
        Provider.value(value: briefingService),
        Provider.value(value: memoryService),
        ChangeNotifierProvider.value(value: voiceService),
        ChangeNotifierProvider.value(value: localNotificationService),
        ChangeNotifierProvider.value(value: settingsProvider),
        ChangeNotifierProvider.value(value: taskProvider),
        ChangeNotifierProvider.value(value: chatProvider),
      ],
      child: const IkyBotApp(),
    ),
  );
}

class IkyBotApp extends StatefulWidget {
  const IkyBotApp({super.key});

  @override
  State<IkyBotApp> createState() => _IkyBotAppState();
}

class _IkyBotAppState extends State<IkyBotApp> with WidgetsBindingObserver {
  bool _obscureInBackground = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (!mounted) return;
    final settings = context.read<SettingsProvider>();
    if (state == AppLifecycleState.inactive ||
        state == AppLifecycleState.hidden ||
        state == AppLifecycleState.paused) {
      settings.markAppBackgrounded();
      if (settings.hideRecentsPreview && !_obscureInBackground) {
        setState(() => _obscureInBackground = true);
      }
    } else if (state == AppLifecycleState.resumed) {
      if (_obscureInBackground) {
        setState(() => _obscureInBackground = false);
      }
      settings.onAppResumed();
    }
  }

  @override
  Widget build(BuildContext context) {
    final settings = context.watch<SettingsProvider>();

    return MaterialApp(
      title: 'Iky',
      debugShowCheckedModeBanner: false,
      scaffoldMessengerKey: ikyMessengerKey,
      theme: AppTheme.lightTheme,
      darkTheme: AppTheme.darkTheme,
      themeMode: settings.themeMode,
      themeAnimationDuration: const Duration(milliseconds: 280),
      themeAnimationCurve: Curves.easeInOutCubic,
      builder: (context, child) {
        final content = LayoutBuilder(
          builder: (context, constraints) {
            if (constraints.maxWidth > 460) {
              return Container(
                color: const Color(0xFFEAE5D9),
                alignment: Alignment.center,
                padding: const EdgeInsets.symmetric(vertical: 16),
                child: Container(
                  width: 430,
                  clipBehavior: Clip.antiAlias,
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(32),
                    border: Border.all(
                        color: AppColors.borderLight, width: 1.5),
                    boxShadow: const [
                      BoxShadow(
                        color: Color(0x1A000000),
                        blurRadius: 28,
                        offset: Offset(0, 12),
                      ),
                    ],
                  ),
                  child: child ?? const SizedBox.shrink(),
                ),
              );
            }
            return child ?? const SizedBox.shrink();
          },
        );
        if (_obscureInBackground && settings.hideRecentsPreview) {
          final pal = IkyPalette.of(context);
          return Stack(
            children: [
              content,
              Positioned.fill(
                child: ColoredBox(
                  color: pal.bg,
                  child: const Center(child: IkyLogo(size: 84)),
                ),
              ),
            ],
          );
        }
        return content;
      },
      home: AnimatedSwitcher(
        duration: const Duration(milliseconds: 180),
        layoutBuilder: (currentChild, previousChildren) =>
            currentChild ?? const SizedBox.shrink(),
        child: !settings.prefsLoaded
            ? const _SplashLoader(key: ValueKey('loading'))
            : settings.isAppLocked
                ? const _BiometricLockScreen(key: ValueKey('locked'))
                : settings.onboardingDone
                    ? const MainNavigation(key: ValueKey('main_nav'))
                    : const OnboardingScreen(key: ValueKey('onboarding')),
      ),
    );
  }
}

class _SplashLoader extends StatelessWidget {
  const _SplashLoader({super.key});

  @override
  Widget build(BuildContext context) {
    final pal = IkyPalette.of(context);
    return Scaffold(
      backgroundColor: pal.bg,
      body: const Center(child: IkyLogo(size: 82)),
    );
  }
}

class _BiometricLockScreen extends StatefulWidget {
  const _BiometricLockScreen({super.key});

  @override
  State<_BiometricLockScreen> createState() => _BiometricLockScreenState();
}

class _BiometricLockScreenState extends State<_BiometricLockScreen> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      context.read<SettingsProvider>().unlockApp();
    });
  }

  @override
  Widget build(BuildContext context) {
    final pal = IkyPalette.of(context);
    return Scaffold(
      backgroundColor: pal.bg,
      body: Center(
        child: Padding(
          padding: const EdgeInsets.all(32),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              const IkyLogo(size: 92),
              const SizedBox(height: 24),
              Text(
                'Iky is Locked',
                style: TextStyle(
                  fontSize: 24,
                  fontWeight: FontWeight.w700,
                  color: pal.textPrimary,
                ),
              ),
              const SizedBox(height: 8),
              Text(
                'Use your fingerprint or device PIN to continue.',
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 14, color: pal.textSecondary),
              ),
              const SizedBox(height: 28),
              Pressable(
                onTap: () => context.read<SettingsProvider>().unlockApp(),
                borderRadius: BorderRadius.circular(30),
                child: Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 28, vertical: 14),
                  decoration: BoxDecoration(
                    color: pal.pillBg,
                    borderRadius: BorderRadius.circular(30),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(Icons.fingerprint_rounded, color: pal.pillFg),
                      const SizedBox(width: 8),
                      Text(
                        'Unlock',
                        style: TextStyle(
                          color: pal.pillFg,
                          fontSize: 15,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
