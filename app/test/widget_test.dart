import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_markdown/flutter_markdown.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:provider/provider.dart';

import 'package:iky_bot/models/chat_message.dart';
import 'package:iky_bot/models/scheduled_task.dart';
import 'package:iky_bot/providers/chat_provider.dart';
import 'package:iky_bot/providers/settings_provider.dart';
import 'package:iky_bot/providers/task_provider.dart';
import 'package:iky_bot/screens/chat_screen.dart';
import 'package:iky_bot/screens/home_screen.dart';
import 'package:iky_bot/screens/onboarding_screen.dart';
import 'package:iky_bot/screens/settings_screen.dart';
import 'package:iky_bot/screens/tasks_screen.dart';
import 'package:iky_bot/services/alarm_audio_service.dart';
import 'package:iky_bot/services/app_updater_service.dart';
import 'package:iky_bot/services/briefing_service.dart';
import 'package:iky_bot/services/calendar_service.dart';
import 'package:iky_bot/services/diagnostic_log_service.dart';
import 'package:iky_bot/services/email_service.dart';
import 'package:iky_bot/services/gemini_agent_service.dart';
import 'package:iky_bot/services/google_auth_service.dart';
import 'package:iky_bot/services/local_db_service.dart';
import 'package:iky_bot/services/local_notification_service.dart';
import 'package:iky_bot/services/safe_logger.dart';
import 'package:iky_bot/services/secret_store_service.dart';
import 'package:iky_bot/services/voice_service.dart';
import 'package:iky_bot/theme/app_theme.dart';
import 'package:iky_bot/utils/time_formatter.dart';
import 'package:iky_bot/widgets/chat_bubble.dart';
import 'package:iky_bot/widgets/pressable.dart';
import 'package:iky_bot/widgets/task_card.dart';
import 'package:iky_bot/widgets/voice_orb_widget.dart';

class _TestHarness {
  late final SecretStoreService secrets;
  late final LocalDbService db;
  late final GoogleAuthService googleAuth;
  late final EmailService email;
  late final CalendarService calendar;
  late final BriefingService briefing;
  late final VoiceService voice;
  late final LocalNotificationService notifications;
  late final GeminiAgentService agent;
  late final AppUpdaterService updater;
  late final SettingsProvider settings;
  late final TaskProvider tasks;
  late final ChatProvider chat;

  _TestHarness({
    http.Client? httpClient,
    Future<bool> Function(Uri uri)? launchUrlOverride,
  }) {
    TimeFormatter.defaultUse24Hour = false;
    secrets = SecretStoreService(skipPlatformInit: true);
    db = LocalDbService(inMemoryOnly: true);
    googleAuth = GoogleAuthService(secrets, skipPlatformInit: true);
    email = EmailService(
      secrets,
      googleAuth: googleAuth,
      httpClient: httpClient,
    );
    calendar = CalendarService(
      secrets,
      httpClient: httpClient,
      skipPlatformInit: true,
    );
    briefing = BriefingService(db, email, calendar);
    voice = VoiceService(
      secrets,
      skipPlatformInit: true,
      httpClient: httpClient,
    );
    notifications = LocalNotificationService(skipPlatformInit: true);
    updater = AppUpdaterService(
      skipPlatformInit: true,
      versionOverride: '2.0.5',
      launchUrlOverride: launchUrlOverride,
    );
    agent = GeminiAgentService(
      secrets: secrets,
      db: db,
      email: email,
      calendar: calendar,
      notifications: notifications,
      voice: voice,
      briefing: briefing,
      httpClient: httpClient,
    );
    settings = SettingsProvider(
      secrets: secrets,
      db: db,
      email: email,
      googleAuth: googleAuth,
      calendar: calendar,
      voice: voice,
      notifications: notifications,
      skipPlatformInit: true,
    );
    agent.getUserName = () => settings.userName;
    agent.getSpokenName = () => settings.spokenName;
    tasks = TaskProvider(
      db: db,
      localNotifications: notifications,
      briefingService: briefing,
      emailService: email,
      voiceService: voice,
      getUserName: () => settings.userName,
      getSpokenName: () => settings.spokenName,
      skipAutoLoad: true,
    );
    chat = ChatProvider(
      db: db,
      agent: agent,
      voiceService: voice,
      taskProvider: tasks,
      getUserName: () => settings.userName,
      skipPlatformInit: true,
    );
    settings.onProfileNameChanged = chat.refreshGreetingIfApplicable;
  }

  Widget wrap(Widget child,
      {ThemeMode themeMode = ThemeMode.light, double textScale = 1.0}) {
    return MultiProvider(
      providers: [
        ChangeNotifierProvider.value(value: secrets),
        ChangeNotifierProvider.value(value: updater),
        Provider.value(value: db),
        Provider.value(value: email),
        Provider.value(value: calendar),
        Provider.value(value: briefing),
        ChangeNotifierProvider.value(value: voice),
        ChangeNotifierProvider.value(value: notifications),
        ChangeNotifierProvider.value(value: settings),
        ChangeNotifierProvider.value(value: tasks),
        ChangeNotifierProvider.value(value: chat),
      ],
      child: MaterialApp(
        theme: AppTheme.lightTheme,
        darkTheme: AppTheme.darkTheme,
        themeMode: themeMode,
        builder: (context, inner) => MediaQuery(
          data: MediaQuery.of(context).copyWith(
            textScaler: TextScaler.linear(textScale),
          ),
          child: inner ?? const SizedBox.shrink(),
        ),
        home: child,
      ),
    );
  }
}

void main() {
  group('v2.0.4 Core Services & Bugfixes', () {
    test('SecretStoreService defaults to Alice & strips pasted App Password spaces', () async {
      final store = SecretStoreService(skipPlatformInit: true);
      expect(store.geminiModel, 'gemini-3.1-flash-lite');
      expect(store.defaultVoiceId, SecretStoreService.aliceElevenLabsVoiceId);

      await store.saveLinkedAccounts(
        gmailAddress: 'alex@example.com',
        gmailAppPassword: 'abcd efgh ijkl mnop',
      );
      expect(store.hasGmail, isTrue);
      expect(store.gmailAppPassword, 'abcdefghijklmnop');
      await store.clearGmail();
      expect(store.hasGmail, isFalse);
    });

    test('VoiceService keeps only Alice, Lily, Sarah and defaults to Alice', () async {
      expect(
        VoiceService.curatedVoices.map((v) => v.name).toList(),
        ['Alice', 'Lily', 'Sarah'],
      );

      final cleaned = VoiceService.prepareForSpeech(
        '### Good morning!\n• Revise **DBMS** at 07:00 and meet at 14:30 😊 https://example.com',
      );
      expect(cleaned, isNot(contains('###')));
      expect(cleaned, isNot(contains('**')));
      expect(cleaned, isNot(contains('https://')));
      expect(cleaned, contains('seven a.m.'));
      expect(cleaned, contains('two thirty p.m.'));

      final calledVoices = <String>[];
      final client = MockClient((req) async {
        final segs = req.url.pathSegments;
        calledVoices.add(segs.isNotEmpty ? segs.last : '');
        return http.Response.bytes(List<int>.filled(256, 1), 200);
      });

      final h = _TestHarness(httpClient: client);
      h.secrets.setTestOverrides(elevenLabsKey: 'sk_test');

      expect(h.voice.selectedVoiceId, SecretStoreService.aliceElevenLabsVoiceId);
      await h.voice.speak('Hello Alex. Ready now.', isPreview: true);
      await Future.delayed(const Duration(milliseconds: 80));

      expect(calledVoices.first, SecretStoreService.aliceElevenLabsVoiceId);
    });

    test('Tasks start empty, never re-seed on delete+restart, and purge legacy defaults cleanly', () async {
      final h = _TestHarness();
      await h.db.initialize();
      await h.tasks.loadTasks();

      // Fresh install has ZERO seeded tasks or reminders
      expect(h.tasks.tasks, isEmpty);
      expect(h.tasks.reminders, isEmpty);

      final emptyChat =
          await h.agent.processMessage(userMessage: 'what are my tasks?');
      expect(emptyChat.reply, contains('completely clear'));

      // Add one user task -> shows ONLY it with AM/PM formatting
      final created = await h.tasks.addTask({
        'title': 'Revise DBMS',
        'schedule_type': 'daily',
        'time_of_day': '07:00',
      });
      expect(created, isNotNull);
      expect(h.tasks.tasks.length, 1);
      expect(h.tasks.tasks.first.title, 'Revise DBMS');

      final oneTaskChat =
          await h.agent.processMessage(userMessage: 'what are my tasks?');
      expect(oneTaskChat.reply, contains('Revise DBMS'));
      expect(oneTaskChat.reply, contains('7:00 AM'));
      expect(oneTaskChat.reply, isNot(contains('Drink Water')));

      // Delete all -> simulate restart (initialize twice + reload) -> STAYS empty
      await h.tasks.deleteTask(created!.id);
      await h.db.initialize();
      await h.db.initialize();
      await h.tasks.loadTasks();
      expect(h.tasks.tasks, isEmpty);

      final afterDeleteChat =
          await h.agent.processMessage(userMessage: 'what are my tasks?');
      expect(afterDeleteChat.reply, contains('completely clear'));
      expect(afterDeleteChat.reply, isNot(contains('Revise DBMS')));

      // Verify legacy defaults purge removes old seeded rows without touching user tasks
      final hUpgrade = _TestHarness();
      await hUpgrade.db.createTask(
        title: 'Daily Morning Briefing',
        timeOfDay: '08:30',
      );
      await hUpgrade.db.createTask(
        title: 'User Custom Task',
        timeOfDay: '19:30',
      );
      hUpgrade.db.runLegacyPurgeInMemoryForTest(force: true);
      final remaining = await hUpgrade.db.listTasks();
      expect(remaining.length, 1);
      expect(remaining.first.title, 'User Custom Task');
    });

    test('TimeFormatter formats 12h AM/PM by default and supports 24h toggle', () {
      TimeFormatter.defaultUse24Hour = false;
      expect(TimeFormatter.formatHhMm('08:30'), '8:30 AM');
      expect(TimeFormatter.formatHhMm('14:05'), '2:05 PM');
      expect(TimeFormatter.formatHhMm('00:00'), '12:00 AM');
      expect(TimeFormatter.formatHhMm('14:05', use24Hour: true), '14:05');
    });

    test('GeminiAgentService uses ListModels, separates errors cleanly, and streams SSE', () async {
      await DiagnosticLogService.instance.clear();

      // 1. Offline socket exception produces honest offline message + log
      final offlineClient = MockClient(
        (_) async => throw const SocketException('No route to host'),
      );
      final hOffline = _TestHarness(httpClient: offlineClient);
      hOffline.secrets.setTestOverrides(geminiKey: 'AIzaTestKey');
      final offRes = await hOffline.agent.processMessage(
        userMessage: 'Tell me a quick productivity quote',
      );
      expect(hOffline.agent.lastErrorKind, 'no_internet');
      expect(offRes.reply.toLowerCase(), contains('offline'));
      expect(DiagnosticLogService.instance.entries, isNotEmpty);

      // 2. HTTP 429 error produces rate-limit message (NOT "offline or timed out")
      final rateLimitClient = MockClient((req) async {
        if (req.url.path.endsWith('/models')) {
          return http.Response(
            jsonEncode({
              'models': [
                {
                  'name': 'models/gemini-3.5-flash-lite',
                  'supportedGenerationMethods': ['generateContent'],
                }
              ]
            }),
            200,
          );
        }
        return http.Response('{"error":{"message":"quota"}}', 429);
      });
      final hRate = _TestHarness(httpClient: rateLimitClient);
      hRate.secrets.setTestOverrides(geminiKey: 'AIzaTestKey');
      final rateRes = await hRate.agent.processMessage(
        userMessage: 'Explain indexing briefly',
      );
      expect(hRate.agent.discoveredModel, 'gemini-3.5-flash-lite');
      expect(hRate.agent.lastErrorKind, 'http_429');
      expect(rateRes.reply, contains('Too many requests'));
      expect(rateRes.reply.toLowerCase(), isNot(contains('timed out')));

      // 3. Streaming SSE preserves thoughtSignature & auto-omits thinkingConfig on gemini-3.5
      String? capturedBody;
      final sseClient = MockClient.streaming((req, bodyStream) async {
        if (req.url.path.endsWith('/models')) {
          final bytes = utf8.encode(jsonEncode({
            'models': [
              {
                'name': 'models/gemini-3.5-flash-lite',
                'supportedGenerationMethods': ['generateContent'],
              }
            ]
          }));
          return http.StreamedResponse(Stream.value(bytes), 200);
        }
        capturedBody = await bodyStream.bytesToString();
        final sse = 'data: ${jsonEncode({
              'candidates': [
                {
                  'content': {
                    'parts': [
                      {'text': 'All good, '}
                    ]
                  }
                }
              ]
            })}\n\n'
            'data: ${jsonEncode({
              'candidates': [
                {
                  'content': {
                    'parts': [
                      {'text': 'ready.'}
                    ]
                  }
                }
              ]
            })}\n\n';
        return http.StreamedResponse(Stream.value(utf8.encode(sse)), 200);
      });

      final hStream = _TestHarness(httpClient: sseClient);
      hStream.secrets.setTestOverrides(geminiKey: 'AIzaMockKey');
      final tokens = <String>[];
      await for (final ev in hStream.agent.streamMessage(
        userMessage: 'Say hello to Alex',
        history: [
          ChatMessage(
            id: 'old1',
            text: '**Scheduled**\n- **Drink Water & Desk Stretch**',
            isUser: false,
            timestamp: DateTime.now(),
          ),
        ],
      )) {
        if (ev.tokenDelta != null) tokens.add(ev.tokenDelta!);
      }
      expect(tokens.join(), 'All good, ready.');
      expect(capturedBody, isNotNull);
      expect(capturedBody!, isNot(contains('Drink Water & Desk Stretch')));
      final decoded = jsonDecode(capturedBody!) as Map<String, dynamic>;
      expect(decoded['generationConfig']?['thinkingConfig'], isNull);
    });
  });

  group('v2.0.2 UI, AM/PM, Google Sign-In & Hidden Log', () {
    testWidgets('HomeScreen shows single clean Quick Actions block and optional briefing prompt',
        (tester) async {
      final h = _TestHarness();
      await tester.pumpWidget(h.wrap(const HomeScreen(), themeMode: ThemeMode.dark));
      await tester.pump(const Duration(milliseconds: 450));

      expect(find.text('Quick Actions'), findsOneWidget);
      expect(find.text('Check emails'), findsOneWidget);
      expect(find.text("Today's plan"), findsOneWidget);
      expect(find.text('New task'), findsOneWidget);
      expect(find.text('My routines'), findsOneWidget);
      expect(find.text('Add a daily briefing'), findsOneWidget);
      expect(find.textContaining('SQLite'), findsNothing);
    });

    testWidgets('TasksScreen empty state offers Add a daily briefing and TaskCard displays AM/PM',
        (tester) async {
      final h = _TestHarness();
      await tester.pumpWidget(h.wrap(const TasksScreen()));
      await tester.pump(const Duration(milliseconds: 450));

      expect(find.text('Nothing queued here'), findsOneWidget);
      expect(find.text('Add a daily briefing'), findsOneWidget);

      await tester.pumpWidget(h.wrap(
        Scaffold(
          body: TaskCard(
            task: ScheduledTask(
              id: 't1',
              title: 'Evening Gym',
              description: 'Leg day',
              triggerType: 'time',
              scheduleType: 'daily',
              timeOfDay: '19:30',
              isActive: true,
            ),
          ),
        ),
      ));
      await tester.pump();
      expect(find.text('Daily • 7:30 PM'), findsOneWidget);
    });

    testWidgets('Onboarding name guard & Google Sign-In flow & Settings 7-tap hidden diagnostic log',
        (tester) async {
      final h = _TestHarness();
      await tester.pumpWidget(h.wrap(const OnboardingScreen()));
      await tester.pump(const Duration(milliseconds: 450));
      expect(find.text('Meet Iky'), findsOneWidget);

      // Step 2: Name starts EMPTY, Skip hidden, Continue disabled until valid name entered
      await tester.tap(find.text('Continue'));
      await tester.pumpAndSettle();
      expect(find.text('What should I call you?'), findsOneWidget);
      expect(find.text('Skip'), findsNothing);
      await tester.tap(find.text('Continue'));
      await tester.pumpAndSettle();
      expect(find.text('What should I call you?'), findsOneWidget);

      await tester.enterText(find.byType(TextField).first, 'Alex');
      await tester.pumpAndSettle();
      await tester.tap(find.text('Continue'));
      await tester.pumpAndSettle();
      expect(find.text('Continue with Google'), findsOneWidget);
      expect(find.text('Use an app password instead'), findsOneWidget);

      // Open Settings and verify only Alice/Lily/Sarah, 24h toggle, neutral Updater & 7-tap hidden log
      DiagnosticLogService.instance.log('Chat', 'Sample hidden diagnostic');
      await tester.pumpWidget(h.wrap(const SettingsScreen()));
      await tester.pump(const Duration(milliseconds: 200));
      expect(find.text('Alice'), findsOneWidget);
      expect(find.text('Lily'), findsOneWidget);
      expect(find.text('Sarah'), findsOneWidget);

      await tester.drag(find.byType(ListView), const Offset(0, -600));
      await tester.pumpAndSettle();
      expect(find.text('24-hour time'), findsOneWidget);

      await tester.drag(find.byType(ListView), const Offset(0, -1400));
      await tester.pumpAndSettle();
      expect(find.text('Version 2.0.5'), findsOneWidget);
      expect(
        find.text(
          'Download the newest IkyBot APK there, then tap it to install.',
        ),
        findsOneWidget,
      );
      expect(find.text('Check for updates'), findsOneWidget);
      expect(find.text('Diagnostic & Task Audit'), findsNothing);

      for (int i = 0; i < 7; i++) {
        await tester.tap(find.text('Version 2.0.5'));
      }
      await tester.pumpAndSettle();
      expect(find.text('Diagnostic & Task Audit'), findsOneWidget);
      expect(find.text('Clear log'), findsOneWidget);
      expect(find.text('Task History'), findsOneWidget);
    });

    testWidgets('ChatScreen, ChatBubble, Pressable & VoiceOrbWidget render cleanly',
        (tester) async {
      final h = _TestHarness();
      await tester.pumpWidget(h.wrap(
        Scaffold(
          body: ChatBubble(
            message: ChatMessage(
              id: 'm1',
              text: '### Today\n- **Focus** block',
              isUser: false,
              timestamp: DateTime(2026, 12, 6, 14, 15),
              toolCalls: const ['list_tasks'],
            ),
          ),
        ),
      ));
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.byType(MarkdownBody), findsOneWidget);
      expect(find.text('2:15 PM'), findsOneWidget);
      expect(find.text('list_tasks'), findsNothing);

      await tester.pumpWidget(h.wrap(const ChatScreen()));
      await tester.pump(const Duration(milliseconds: 250));
      expect(find.text('Iky'), findsOneWidget);
      expect(find.text('Online'), findsOneWidget);

      bool tapped = false;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Column(
              children: [
                Pressable(
                  onTap: () => tapped = true,
                  child: const Padding(
                    padding: EdgeInsets.all(14),
                    child: Text('Tap Target'),
                  ),
                ),
                const VoiceOrbWidget(isListening: false, isSpeaking: true),
              ],
            ),
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 200));
      await tester.tap(find.text('Tap Target'));
      await tester.pump(const Duration(milliseconds: 250));
      expect(tapped, isTrue);
      expect(find.text('Iky is speaking...'), findsOneWidget);
    });
  });

  group('v2.0.3 Name Editor, Email HTTP 400 Fix, Audit & Updater', () {
    test('Name validation enforces 1..24 Unicode letters/spaces/hyphens/apostrophes', () {
      expect(SettingsProvider.validateName(''), isNotNull);
      expect(SettingsProvider.validateName('   '), isNotNull);
      expect(SettingsProvider.validateName('Sakuta12'), isNotNull);
      expect(SettingsProvider.validateName('Alex!'), isNotNull);
      expect(SettingsProvider.validateName('A' * 25), isNotNull);

      expect(SettingsProvider.validateName('Sakuta'), isNull);
      expect(SettingsProvider.validateName('Jean-Luc'), isNull);
      expect(SettingsProvider.validateName("O'Connor"), isNull);
      expect(SettingsProvider.validateName('さくら'), isNull);
    });

    test('Profile rename & pronunciation invalidates TTS cache and updates speech/chat live', () async {
      final spokenTexts = <String>[];
      final ttsClient = MockClient((req) async {
        if (req.url.path.contains('/text-to-speech/')) {
          final body = jsonDecode(req.body) as Map<String, dynamic>;
          spokenTexts.add((body['text'] ?? '').toString());
          return http.Response.bytes(List<int>.filled(128, 2), 200);
        }
        return http.Response('{}', 200);
      });

      final h = _TestHarness(httpClient: ttsClient);
      h.secrets.setTestOverrides(elevenLabsKey: 'sk_test');
      await h.settings.setProfileName(name: 'OldName');
      expect(h.settings.userName, 'OldName');

      await h.settings.setProfileName(
        name: 'Sakuta',
        pronunciation: 'Sah-koo-tah',
      );
      expect(h.settings.userName, 'Sakuta');
      expect(h.settings.spokenName, 'Sah-koo-tah');
      expect(h.chat.messages.first.text, contains('Sakuta'));
      expect(h.chat.messages.first.text, isNot(contains('OldName')));

      final b = await h.briefing.buildTodayBriefing(
        userName: h.settings.userName,
        spokenName: h.settings.spokenName,
      );
      expect(b.speechText, contains('Sah-koo-tah'));
      expect(b.speechText, isNot(contains('OldName')));

      await h.voice.speak(
        "Hello ${h.settings.spokenName}, I'm Iky.",
        isPreview: true,
      );
      await Future.delayed(const Duration(milliseconds: 80));
      expect(spokenTexts, isNotEmpty);
      expect(spokenTexts.last, contains('Sah-koo-tah'));
      expect(h.voice.lastSynthesizedText, contains('Sah-koo-tah'));
    });

    test('GeminiAgentService preserves thoughtSignature & functionCall.id on email tool calls (HTTP 400 fix)', () async {
      int stepCall = 0;
      Map<String, dynamic>? secondStepPayload;
      final client = MockClient.streaming((req, bodyStream) async {
        if (req.url.path.endsWith('/models')) {
          return http.StreamedResponse(
            Stream.value(utf8.encode(jsonEncode({
              'models': [
                {
                  'name': 'models/gemini-2.5-flash',
                  'supportedGenerationMethods': ['generateContent'],
                }
              ]
            }))),
            200,
          );
        }
        stepCall++;
        final bodyStr = await bodyStream.bytesToString();
        if (stepCall == 1) {
          final sse = 'data: ${jsonEncode({
                'candidates': [
                  {
                    'content': {
                      'parts': [
                        {
                          'functionCall': {
                            'id': 'call_email_1',
                            'name': 'read_unread_emails',
                            'args': {'max_results': 5}
                          },
                          'thoughtSignature': 'sig_abc_123'
                        }
                      ]
                    }
                  }
                ]
              })}\n\n';
          return http.StreamedResponse(Stream.value(utf8.encode(sse)), 200);
        }
        secondStepPayload = jsonDecode(bodyStr) as Map<String, dynamic>;
        // Simulate real Gemini rejecting if thoughtSignature was stripped
        final contents = secondStepPayload!['contents'] as List;
        final modelTurn = contents[contents.length - 2] as Map<String, dynamic>;
        final modelPart = (modelTurn['parts'] as List).first as Map<String, dynamic>;
        if (modelPart['thoughtSignature'] != 'sig_abc_123') {
          return http.StreamedResponse(
            Stream.value(utf8.encode('{"error":"missing thought_signature"}')),
            400,
          );
        }
        final sse = 'data: ${jsonEncode({
              'candidates': [
                {
                  'content': {
                    'parts': [
                      {'text': 'Your inbox is clear.'}
                    ]
                  }
                }
              ]
            })}\n\n';
        return http.StreamedResponse(Stream.value(utf8.encode(sse)), 200);
      });

      final h = _TestHarness(httpClient: client);
      h.secrets.setTestOverrides(geminiKey: 'AIzaTestKey');
      final res = await h.agent.processMessage(
        userMessage: 'Summarize my unread emails',
      );
      expect(res.reply, contains('inbox is clear'));
      expect(secondStepPayload, isNotNull);
    });

    test('One-time tasks move to Completed instead of disappearing & task audit logs every mutation', () async {
      final h = _TestHarness();
      await h.db.initialize();
      final t = await h.db.createTask(
        title: 'Call dentist',
        scheduleType: 'one_off',
        timeOfDay: '15:00',
        caller: 'test.create',
      );
      await h.db.markTaskCompleted(
        t.id,
        caller: 'test.fire',
        reason: 'One-time reminder fired',
      );

      await h.tasks.loadTasks();
      expect(h.tasks.tasks.where((x) => x.id == t.id).length, 1);
      expect(h.tasks.tasks.first.isCompleted, isTrue);

      h.tasks.setFilter('completed');
      expect(h.tasks.tasks.map((x) => x.title), contains('Call dentist'));

      h.tasks.setFilter('active');
      expect(h.tasks.tasks, isEmpty);

      final logs = await h.db.listTaskAuditLogs();
      expect(logs.any((l) => l['action'] == 'create' && l['caller'] == 'test.create'), isTrue);
      expect(logs.any((l) => l['action'] == 'complete' && l['caller'] == 'test.fire'), isTrue);
    });

    test('AppUpdaterService opens GitHub releases page cleanly', () async {
      expect(AppUpdaterService.normalizeVersion('v2.0.4+204'), '2.0.4');
      expect(
        AppUpdaterService.releasesPageUrl,
        'https://github.com/bk5859200-blip/Iky-Bot/releases/latest',
      );

      Uri? launched;
      final h = _TestHarness(
        launchUrlOverride: (uri) async {
          launched = uri;
          return true;
        },
      );
      final ok = await h.updater.openReleasesPage();
      expect(ok, isTrue);
      expect(
        launched.toString(),
        'https://github.com/bk5859200-blip/Iky-Bot/releases/latest',
      );
    });

    testWidgets('Settings Profile Edit sheet validates 1..24 chars & saves name with confirmation',
        (tester) async {
      final h = _TestHarness();
      await tester.pumpWidget(h.wrap(const SettingsScreen()));
      await tester.pumpAndSettle();

      await tester.tap(find.text('Edit'));
      await tester.pumpAndSettle();
      expect(find.text('Edit Profile'), findsOneWidget);

      await tester.enterText(find.byType(TextField).first, 'Sakuta12');
      await tester.pumpAndSettle();
      expect(find.textContaining('letters, spaces'), findsOneWidget);

      await tester.enterText(find.byType(TextField).first, 'Sakuta');
      await tester.enterText(find.byType(TextField).last, 'Sah-koo-tah');
      await tester.pumpAndSettle();
      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();

      expect(h.settings.userName, 'Sakuta');
      expect(h.settings.userPronunciation, 'Sah-koo-tah');
      expect(find.text("Done - I'll call you Sakuta"), findsOneWidget);
    });

    testWidgets('Reminder message format, chat line, actions, and About releases button', (tester) async {
      expect(
        buildReminderNotificationBody(
          taskTitle: 'Math',
          note: 'WORK DONE ??',
          userName: 'Sakuta',
        ),
        "WORK DONE ?? — it's time, Sakuta.",
      );
      expect(
        buildReminderChatLine(taskTitle: 'Math', note: 'WORK DONE ??'),
        'Reminder: Math - WORK DONE ??',
      );
      expect(
        reminderNotificationActions().map((a) => a.title).toList(),
        ['Done', 'Snooze 10 min'],
      );

      Uri? openedUri;
      final h = _TestHarness(
        launchUrlOverride: (uri) async {
          openedUri = uri;
          return true;
        },
      );
      await tester.pumpWidget(h.wrap(const SettingsScreen()));
      await tester.pumpAndSettle();

      await tester.scrollUntilVisible(
        find.text('Check for updates'),
        300,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();
      expect(
        find.text('Download the newest IkyBot APK there, then tap it to install.'),
        findsOneWidget,
      );
      await tester.tap(find.text('Check for updates'));
      await tester.pumpAndSettle();
      expect(
        openedUri.toString(),
        'https://github.com/bk5859200-blip/Iky-Bot/releases/latest',
      );

      final convId = await h.db.appendSystemChatMessage(
        text: 'Reminder: Math - WORK DONE ??',
      );
      final msgs = await h.db.getConversationMessages(convId);
      expect(msgs.any((m) => m.text == 'Reminder: Math - WORK DONE ??'), isTrue);
    });

    testWidgets('Screens render cleanly without overflow at 1.35x accessibility text scale',
        (tester) async {
      final h = _TestHarness();
      await tester.pumpWidget(h.wrap(const HomeScreen(), textScale: 1.35));
      await tester.pump(const Duration(milliseconds: 450));
      expect(find.text('Quick Actions'), findsOneWidget);

      await tester.pumpWidget(h.wrap(const TasksScreen(), textScale: 1.35));
      await tester.pump(const Duration(milliseconds: 450));
      expect(find.text('Tasks & Routines'), findsOneWidget);

      await tester.pumpWidget(h.wrap(const SettingsScreen(), textScale: 1.35));
      await tester.pump(const Duration(milliseconds: 450));
      expect(find.text('Settings'), findsOneWidget);
    });
  });

  group('v2.0.5 Security Hardening', () {
    test('SafeLogger redacts API keys, tokens, passwords, and emails cleanly', () {
      const fakeGemini = 'AIzaSyFakeTest' '1234567890GhIjKlMnOpQrStUv';
      const fakeEleven = 'sk_1234567890abcdef' '1234567890abcdef';
      const sample =
          'key=$fakeGemini '
          'tts=$fakeEleven '
          'auth=Bearer ya29.testtokenvalue1234 '
          'mail=user.test@gmail.com password=supersecret';
      final redacted = SafeLogger.redact(sample);
      expect(redacted.contains('AIza'), isFalse);
      expect(redacted.contains('sk_1234'), isFalse);
      expect(redacted.contains('ya29.'), isFalse);
      expect(redacted.contains('user.test@gmail.com'), isFalse);
      expect(redacted.contains('supersecret'), isFalse);
      expect(redacted, contains('[REDACTED_KEY]'));
      expect(redacted, contains('[REDACTED_TOKEN]'));
      expect(redacted, contains('[REDACTED_EMAIL]'));
    });

    test('App Lock locks only after 30s in background and Delete all my data resets state',
        () async {
      final h = _TestHarness();
      await h.settings.completeOnboarding(name: 'Sakuta');
      await h.settings.toggleAppLock(true);
      expect(h.settings.hideRecentsPreview, isTrue);

      final t0 = DateTime(2026, 12, 8, 12, 0, 0);
      h.settings.markAppBackgrounded(nowOverride: t0);
      h.settings.onAppResumed(nowOverride: t0.add(const Duration(seconds: 15)));
      expect(h.settings.isAppLocked, isFalse);

      h.settings.markAppBackgrounded(nowOverride: t0);
      h.settings.onAppResumed(nowOverride: t0.add(const Duration(seconds: 31)));
      expect(h.settings.isAppLocked, isTrue);

      await h.db.createTask(
        title: 'Water plants',
        description: 'Daily',
        triggerType: 'time',
        scheduleType: 'daily',
      );
      await h.db.markEmailProcessed('msg_1', sender: 'a@b.com', subject: 'Hi');
      expect(await h.db.isEmailProcessed('msg_1'), isTrue);

      await h.settings.deleteAllUserData(onAfterReset: h.chat.resetAfterDataWipe);
      expect(h.settings.onboardingDone, isFalse);
      expect(h.settings.userName, isEmpty);
      expect(h.settings.appLockEnabled, isFalse);
      expect(h.settings.hideRecentsPreview, isFalse);
      expect(await h.db.listTasks(), isEmpty);
      expect(await h.db.isEmailProcessed('msg_1'), isFalse);
    });

    testWidgets('Settings Privacy shows Hide Recents, What Iky shares, and Delete all my data',
        (tester) async {
      final h = _TestHarness();
      await tester.pumpWidget(h.wrap(const SettingsScreen()));
      await tester.pumpAndSettle();

      await tester.scrollUntilVisible(
        find.text('Delete all my data'),
        300,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();

      expect(find.text('Hide content in recent apps'), findsOneWidget);
      expect(find.text('What Iky shares'), findsOneWidget);
      expect(find.text('Delete all my data'), findsOneWidget);

      await tester.ensureVisible(find.text('What Iky shares'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('What Iky shares'));
      await tester.pumpAndSettle();
      expect(
        find.text(
          'Message text goes to Google Gemini for answers and assistant actions.',
        ),
        findsOneWidget,
      );
      expect(
        find.text(
          'Nothing else leaves the phone — no analytics, no tracking, and no ads.',
        ),
        findsOneWidget,
      );
    });

    test('Direct mode sends X-Android-Package & X-Android-Cert headers on Gemini calls',
        () async {
      final seenHeaders = <Map<String, String>>[];
      final client = MockClient((req) async {
        seenHeaders.add(Map<String, String>.from(req.headers));
        if (req.url.path.endsWith('/models')) {
          return http.Response(
            jsonEncode({
              'models': [
                {
                  'name': 'models/gemini-3.1-flash-lite',
                  'supportedGenerationMethods': ['generateContent'],
                }
              ],
            }),
            200,
          );
        }
        return http.Response(
          'data: ${jsonEncode({
            'candidates': [
              {
                'content': {
                  'parts': [
                    {'text': 'Direct OK'}
                  ]
                }
              }
            ]
          })}\n\ndata: [DONE]\n',
          200,
          headers: {'content-type': 'text/event-stream'},
        );
      });

      final h = _TestHarness(httpClient: client);
      h.secrets.setTestOverrides(geminiKey: 'TEST_GEMINI_DIRECT');
      final res = await h.agent.processMessage(userMessage: 'Hello');
      expect(res.reply, 'Direct OK');
      expect(seenHeaders.length, greaterThanOrEqualTo(2));
      for (final hdr in seenHeaders) {
        expect(hdr['x-goog-api-key'], 'TEST_GEMINI_DIRECT');
        expect(hdr['X-Android-Package'], 'com.bhargava.iky');
        expect(
          hdr['X-Android-Cert'],
          '548E395509EC2D1AD68969038AEBE66DF53FFF5D',
        );
      }
    });

    test('Proxy mode calls PROXY_URL with Bearer token and requires no vendor keys',
        () async {
      final seenRequests = <http.BaseRequest>[];
      final client = MockClient((req) async {
        seenRequests.add(req);
        if (req.url.path == '/gemini/models') {
          expect(req.headers['Authorization'], 'Bearer test-proxy-tok');
          expect(req.headers.containsKey('x-goog-api-key'), isFalse);
          return http.Response(
            jsonEncode({
              'models': [
                {
                  'name': 'models/gemini-3.1-flash-lite',
                  'supportedGenerationMethods': ['generateContent'],
                }
              ],
            }),
            200,
          );
        }
        if (req.url.path == '/gemini') {
          expect(req.headers['Authorization'], 'Bearer test-proxy-tok');
          expect(req.headers.containsKey('x-goog-api-key'), isFalse);
          return http.Response(
            'data: ${jsonEncode({
              'candidates': [
                {
                  'content': {
                    'parts': [
                      {'text': 'Proxy stream OK'}
                    ]
                  }
                }
              ]
            })}\n\ndata: [DONE]\n',
            200,
            headers: {'content-type': 'text/event-stream'},
          );
        }
        if (req.url.path == '/tts') {
          expect(req.headers['Authorization'], 'Bearer test-proxy-tok');
          expect(req.headers.containsKey('xi-api-key'), isFalse);
          return http.Response.bytes(List<int>.filled(256, 7), 200);
        }
        return http.Response('not found', 404);
      });

      final h = _TestHarness(httpClient: client);
      h.secrets.setTestOverrides(
        geminiKey: '',
        elevenLabsKey: '',
        proxyUrl: 'https://iky-proxy.example.workers.dev',
        proxyToken: 'test-proxy-tok',
      );
      expect(h.secrets.hasProxy, isTrue);
      expect(h.secrets.hasGemini, isTrue);
      expect(h.secrets.hasElevenLabs, isTrue);

      final chatRes = await h.agent.processMessage(userMessage: 'Hi');
      expect(chatRes.reply, 'Proxy stream OK');

      await h.voice.precacheAudio('Hello there');
      expect(h.voice.lastHttpStatus, 200);
      expect(
        seenRequests.map((r) => r.url.toString()),
        containsAll([
          'https://iky-proxy.example.workers.dev/gemini/models',
          'https://iky-proxy.example.workers.dev/gemini',
          'https://iky-proxy.example.workers.dev/tts',
        ]),
      );
    });
  });
}
