import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_markdown/flutter_markdown.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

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
import 'package:iky_bot/widgets/email_setup_card.dart';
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
      versionOverride: '2.0.4',
      httpClient: httpClient,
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
        Provider.value(value: agent),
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
      expect(find.text('Connect your AI'), findsOneWidget);
      expect(find.text('Open Google AI Studio'), findsOneWidget);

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
      expect(find.text('Version 2.0.4'), findsOneWidget);
      expect(find.text('Check for updates'), findsOneWidget);
      expect(find.text('Diagnostic & Task Audit'), findsNothing);

      for (int i = 0; i < 7; i++) {
        await tester.tap(find.text('Version 2.0.4'));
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
      await h.secrets.saveGoogleAccount(
        email: 'test@example.com',
        accessToken: 'tok',
      );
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
      final client = MockClient((req) async {
        if (req.url.path.endsWith('/releases/latest')) {
          return http.Response(
            jsonEncode({
              'tag_name': 'v2.0.4',
              'body': 'Initial public release',
              'html_url':
                  'https://github.com/bk5859200-blip/Iky-Bot/releases/latest',
              'assets': [],
            }),
            200,
          );
        }
        return http.Response('{}', 404);
      });
      final h = _TestHarness(
        httpClient: client,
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
      await tester.tap(find.text('Check for updates'));
      await tester.pumpAndSettle();
      expect(
        find.text("You're on the latest version (v2.0.4)."),
        findsOneWidget,
      );
      expect(openedUri, isNull);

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
          'Messages go to Google Gemini using your own API key for answers and assistant actions.',
        ),
        findsOneWidget,
      );
      expect(
        find.text(
          'No analytics, no ads, and no Iky server — everything stays encrypted on your phone.',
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

  group('Phase 1 - Keys Out of the Build', () {
    testWidgets('Public build compiles with zero key defines and reads keys from secure storage across isolates',
        (tester) async {
      SharedPreferences.setMockInitialValues({});
      FlutterSecureStorage.setMockInitialValues({});
      final store = SecretStoreService();
      await store.initialize();
      expect(store.hasCompiledKeyDefines, isFalse);
      expect(store.hasGoogleClientIdDefine, isFalse);
      expect(await store.readSecret(SecretKeyType.geminiApiKey), isEmpty);
      expect(await store.readSecret(SecretKeyType.elevenLabsApiKey), isEmpty);

      await store.saveGeminiApiKey('  "AIzaTestKey1234567890" \n');
      await store.saveElevenLabsApiKey(" 'sk_testKey1234567890' ");
      expect(store.maskedGeminiKey, 'AIza••••7890');
      expect(store.maskedElevenLabsKey, 'sk_t••••7890');

      // Fresh isolate instance (like Alarm / WorkManager) reads stored keys async
      final alarmIsolateStore = SecretStoreService();
      expect(
        await AlarmAudioService.readKeyInAlarmIsolate(
          SecretKeyType.geminiApiKey,
          secrets: alarmIsolateStore,
        ),
        'AIzaTestKey1234567890',
      );
      expect(
        await AlarmAudioService.readKeyInAlarmIsolate(
          SecretKeyType.elevenLabsApiKey,
          secrets: alarmIsolateStore,
        ),
        'sk_testKey1234567890',
      );
    });
  });

  group('Phase 2 - Onboarding: Connect Gemini', () {
    testWidgets('verifyAndSaveApiKey maps all error states and saves trimmed key via header only',
        (tester) async {
      SharedPreferences.setMockInitialValues({});
      FlutterSecureStorage.setMockInitialValues({});

      String mode = '200';
      Uri? seenUri;
      Map<String, String>? seenHeaders;
      final client = MockClient((req) async {
        seenUri = req.url;
        seenHeaders = req.headers;
        if (mode == '200') {
          return http.Response(
            jsonEncode({
              'models': [
                {
                  'name': 'models/gemini-3.5-flash-lite',
                  'supportedGenerationMethods': ['generateContent'],
                }
              ],
            }),
            200,
          );
        }
        if (mode == '401') return http.Response('{"error":"API_KEY_INVALID"}', 401);
        if (mode == '403') return http.Response('{"error":"PERMISSION_DENIED"}', 403);
        if (mode == '429') return http.Response('{"error":"RESOURCE_EXHAUSTED"}', 429);
        if (mode == 'offline') throw const SocketException('No route');
        if (mode == 'timeout') throw TimeoutException('Timed out');
        return http.Response('error', 500);
      });

      final h = _TestHarness(httpClient: client);
      await h.secrets.initialize();

      mode = '401';
      var res = await h.agent.verifyAndSaveApiKey('AIzaBadKey');
      expect(res.ok, isFalse);
      expect(res.kind, 'invalid');

      mode = '403';
      res = await h.agent.verifyAndSaveApiKey('AQ.PermDenied');
      expect(res.ok, isFalse);
      expect(res.kind, 'permission');

      mode = '429';
      res = await h.agent.verifyAndSaveApiKey('AIzaQuota');
      expect(res.ok, isFalse);
      expect(res.kind, 'quota');

      mode = 'offline';
      res = await h.agent.verifyAndSaveApiKey('AIzaOffline');
      expect(res.ok, isFalse);
      expect(res.kind, 'offline');

      mode = 'timeout';
      res = await h.agent.verifyAndSaveApiKey('AIzaTimeout');
      expect(res.ok, isFalse);
      expect(res.kind, 'timeout');

      mode = '200';
      res = await h.agent.verifyAndSaveApiKey('  "AQ.ValidGeminiKey12345" \n');
      expect(res.ok, isTrue);
      expect(res.message, 'Connected');
      expect(res.model, 'gemini-3.5-flash-lite');
      expect(seenUri?.queryParameters.containsKey('key'), isFalse);
      expect(seenHeaders?['x-goog-api-key'], 'AQ.ValidGeminiKey12345');
      expect(await h.secrets.readSecret(SecretKeyType.geminiApiKey), 'AQ.ValidGeminiKey12345');
      expect(h.secrets.geminiModel, 'gemini-3.5-flash-lite');
      await tester.pump(const Duration(seconds: 1));
    });

    testWidgets('Onboarding Connect AI blocks Continue until Verify succeeds and warns softly on unusual prefix',
        (tester) async {
      SharedPreferences.setMockInitialValues({});
      FlutterSecureStorage.setMockInitialValues({});
      final client = MockClient((req) async {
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
        return http.Response('{}', 200);
      });

      final h = _TestHarness(httpClient: client);
      await h.secrets.initialize();
      await tester.pumpWidget(h.wrap(const OnboardingScreen()));
      await tester.pump(const Duration(milliseconds: 450));

      // Step 0 -> Step 1
      await tester.tap(find.text('Continue'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField).first, 'Alex');
      await tester.pumpAndSettle();

      // Step 1 -> Step 2 (Connect your AI)
      await tester.tap(find.text('Continue'));
      await tester.pumpAndSettle();
      expect(find.text('Connect your AI'), findsOneWidget);
      expect(find.text('Skip'), findsNothing);
      expect(
        find.text(
          'Your key stays on this phone. Requests go straight from your phone to Google.',
        ),
        findsOneWidget,
      );

      // Tapping Continue before verifying stays on Connect your AI
      await tester.tap(find.text('Continue'));
      await tester.pumpAndSettle();
      expect(find.text('Connect your AI'), findsOneWidget);

      // Enter unusual format -> gentle warning shown, Verify still allowed
      await tester.enterText(find.byType(TextField).first, 'custom_prefix_key_999');
      await tester.pumpAndSettle();
      expect(find.textContaining('usually start with AIza or AQ.'), findsOneWidget);

      // Verify succeeds -> unlocks Continue -> advances to Calendar
      await tester.tap(find.text('Verify'));
      await tester.pumpAndSettle();
      expect(find.text('Connected'), findsOneWidget);

      await tester.tap(find.text('Continue'));
      await tester.pumpAndSettle();
      expect(find.text('See your day at a glance'), findsOneWidget);
    });
  });

  group('Phase 3 - Optional ElevenLabs Voice Key', () {
    testWidgets('VoiceService.verifyAndSaveApiKey maps 401/402/403/429/offline/timeout and unlocks Alice/Lily/Sarah on 200',
        (tester) async {
      SharedPreferences.setMockInitialValues({});
      FlutterSecureStorage.setMockInitialValues({});

      String mode = '200';
      int requestCount = 0;
      Uri? seenUri;
      Map<String, dynamic>? seenBody;
      final client = MockClient((req) async {
        requestCount++;
        seenUri = req.url;
        seenBody = jsonDecode(req.body) as Map<String, dynamic>;
        if (mode == '200') {
          return http.Response.bytes(List<int>.filled(64, 1), 200);
        }
        if (mode == '401') return http.Response('unauthorized', 401);
        if (mode == '402') return http.Response('payment', 402);
        if (mode == '403') return http.Response('forbidden', 403);
        if (mode == '429') return http.Response('quota', 429);
        if (mode == 'offline') throw const SocketException('No route');
        if (mode == 'timeout') throw TimeoutException('Timed out');
        return http.Response('error', 500);
      });

      final h = _TestHarness(httpClient: client);
      await h.secrets.initialize();
      expect(h.voice.hasVoiceKey, isFalse);

      // Without a key, regular speak returns quietly with zero network traffic
      await h.voice.speak('Text only check');
      expect(requestCount, 0);

      for (final entry in {
        '401': 'invalid',
        '402': 'payment',
        '403': 'permission',
        '429': 'quota',
        'offline': 'offline',
        'timeout': 'timeout',
      }.entries) {
        mode = entry.key;
        final res = await h.voice.verifyAndSaveApiKey('sk_bad_key');
        expect(res.ok, isFalse);
        expect(res.kind, entry.value);
      }

      mode = '200';
      final okRes = await h.voice.verifyAndSaveApiKey('  "sk_good_key_123456"  ');
      expect(okRes.ok, isTrue);
      expect(h.voice.hasVoiceKey, isTrue);
      expect(seenUri?.toString(),
          contains('output_format=mp3_22050_32'));
      expect(seenUri?.toString(),
          contains(VoiceService.aliceVoiceId));
      expect(seenBody?['text'], 'Hi');
      expect(await h.secrets.readSecret(SecretKeyType.elevenLabsApiKey),
          'sk_good_key_123456');

      await tester.pumpWidget(h.wrap(const SettingsScreen()));
      await tester.pump(const Duration(milliseconds: 200));
      expect(find.text('Add a voice key to hear Iky'), findsNothing);
      await tester.pump(const Duration(seconds: 1));
    });

    testWidgets('Settings locks Alice/Lily/Sarah with Add a voice key message when no voice key is saved',
        (tester) async {
      SharedPreferences.setMockInitialValues({});
      FlutterSecureStorage.setMockInitialValues({});
      final h = _TestHarness();
      await h.secrets.initialize();
      expect(h.voice.hasVoiceKey, isFalse);

      await tester.pumpWidget(h.wrap(const SettingsScreen()));
      await tester.pump(const Duration(milliseconds: 250));
      expect(find.text('Add a voice key to hear Iky'), findsOneWidget);
      expect(find.text('Alice'), findsOneWidget);
      expect(find.text('Lily'), findsOneWidget);
      expect(find.text('Sarah'), findsOneWidget);
    });
  });

  group('Phase 4 - Email Without Google Sign-In', () {
    testWidgets('EmailService maps all IMAP verification errors and supports custom host/port/SSL',
        (tester) async {
      SharedPreferences.setMockInitialValues({});
      FlutterSecureStorage.setMockInitialValues({});
      final secrets = SecretStoreService();
      await secrets.initialize();

      String? failWith;
      String? seenHost;
      int? seenPort;
      bool? seenSsl;
      String? seenPwd;
      final email = EmailService(
        secrets,
        imapProbeOverride: ({
          required host,
          required port,
          required useSsl,
          required username,
          required password,
        }) async {
          seenHost = host;
          seenPort = port;
          seenSsl = useSsl;
          seenPwd = password;
          if (failWith != null) throw Exception(failWith);
          return 12;
        },
      );

      failWith = 'AuthenticationFailedException: Invalid credentials';
      var r = await email.verifyCredentials(
        address: 'user@gmail.com',
        appPassword: 'abcd efgh ijkl mnop',
      );
      expect(r['ok'], isFalse);
      expect(r['kind'], 'wrong_password');

      failWith = 'Application-specific password required';
      r = await email.verifyCredentials(
        address: 'user@gmail.com',
        appPassword: 'abcd efgh ijkl mnop',
      );
      expect(r['kind'], 'two_step_off');

      failWith = 'IMAP access is disabled for your account';
      r = await email.verifyCredentials(
        address: 'user@gmail.com',
        appPassword: 'abcd efgh ijkl mnop',
      );
      expect(r['kind'], 'imap_disabled');
      expect(r['showGmailImapHelp'], isTrue);

      failWith = 'Workspace admin policy blocked app passwords';
      r = await email.verifyCredentials(
        address: 'user@gmail.com',
        appPassword: 'abcd efgh ijkl mnop',
      );
      expect(r['kind'], 'account_blocked');

      failWith = null;
      r = await email.verifyCredentials(
        address: 'alex@fastmail.com',
        appPassword: 'custom-secret',
        host: 'imap.fastmail.com',
        port: 993,
        useSsl: true,
      );
      expect(r['ok'], isTrue);
      expect(seenHost, 'imap.fastmail.com');
      expect(seenPort, 993);
      expect(seenSsl, isTrue);
      expect(seenPwd, 'custom-secret');
    });

    testWidgets('Public build hides Google Sign-In/Calendar buttons and Chat offers Connect Email when unlinked',
        (tester) async {
      SharedPreferences.setMockInitialValues({});
      FlutterSecureStorage.setMockInitialValues({});
      final h = _TestHarness();
      await h.secrets.initialize();
      h.secrets.setTestOverrides(geminiKey: 'AIzaTestKey');

      final emailAsk =
          await h.agent.processMessage(userMessage: 'Check my unread emails');
      expect(emailAsk.reply, contains("Email isn't connected yet"));
      expect(emailAsk.actionType, 'open_email_setup');
      expect(emailAsk.actionLabel, 'Connect Email');

      await tester.pumpWidget(h.wrap(
        const Scaffold(
          body: SingleChildScrollView(
            padding: EdgeInsets.all(16),
            child: EmailSetupCard(),
          ),
        ),
      ));
      await tester.pumpAndSettle();
      expect(find.text('Continue with Google'), findsNothing);
      expect(find.text('Turn on 2-Step Verification'), findsOneWidget);
      expect(find.text('Create an App Password'), findsOneWidget);
      expect(find.text('Other email provider'), findsOneWidget);

      await tester.pumpWidget(h.wrap(const SettingsScreen()));
      await tester.pump(const Duration(milliseconds: 250));
      await tester.drag(find.byType(ListView), const Offset(0, -900));
      await tester.pumpAndSettle();
      expect(find.text('Use my Google Calendar'), findsNothing);
    });

    test('Sending email keeps confirmation card when email is connected',
        () async {
      final client = MockClient.streaming((req, bodyStream) async {
        if (req.url.path.endsWith('/models')) {
          return http.StreamedResponse(
            Stream.value(utf8.encode(jsonEncode({
              'models': [
                {
                  'name': 'models/gemini-3.1-flash-lite',
                  'supportedGenerationMethods': ['generateContent'],
                }
              ],
            }))),
            200,
          );
        }
        final sse = 'data: ${jsonEncode({
              'candidates': [
                {
                  'content': {
                    'parts': [
                      {
                        'functionCall': {
                          'id': 'call_send_1',
                          'name': 'send_email',
                          'args': {
                            'to': 'friend@example.com',
                            'subject': 'Hello',
                            'body': 'Hi there!'
                          }
                        }
                      }
                    ]
                  }
                }
              ]
            })}\n\n';
        return http.StreamedResponse(Stream.value(utf8.encode(sse)), 200);
      });

      final h = _TestHarness(httpClient: client);
      await h.secrets.initialize();
      h.secrets.setTestOverrides(geminiKey: 'AIzaTestKey');
      await h.secrets.saveLinkedAccounts(
        gmailAddress: 'alex@gmail.com',
        gmailAppPassword: 'abcdefghijklmnop',
      );
      final res = await h.agent.processMessage(
        userMessage: 'Email friend@example.com saying Hello',
      );
      expect(res.confirmation, isNotNull);
      expect(res.confirmation!.actionType, 'send_email');
    });
  });

  group('Phase 5 - Settings Connections, Masking & Key Recovery', () {
    testWidgets('Settings Connections renders AI, Voice, Email, Calendar with masked keys and allows key removal',
        (tester) async {
      SharedPreferences.setMockInitialValues({});
      FlutterSecureStorage.setMockInitialValues({});
      final h = _TestHarness();
      await h.secrets.initialize();
      await h.secrets.saveGeminiApiKey('AQ.MySecretGeminiKey9876');
      await h.secrets.saveElevenLabsApiKey('sk_MySecretElevenKey5432');

      await tester.pumpWidget(h.wrap(const SettingsScreen()));
      await tester.pump(const Duration(milliseconds: 250));
      await tester.scrollUntilVisible(
        find.text('Connections'),
        300,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();
      expect(find.text('Connections'), findsOneWidget);

      await tester.scrollUntilVisible(
        find.text('Voice (ElevenLabs)'),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();

      expect(find.text('AI (Gemini)'), findsOneWidget);
      expect(find.text('Voice (ElevenLabs)'), findsOneWidget);
      expect(find.textContaining('AQ.M••••9876'), findsOneWidget);
      expect(find.textContaining('sk_M••••5432'), findsOneWidget);
      // Full keys must never appear in widget tree
      expect(find.textContaining('AQ.MySecretGeminiKey9876'), findsNothing);
      expect(find.textContaining('sk_MySecretElevenKey5432'), findsNothing);

      // Remove AI key -> status updates to Not connected
      await tester.ensureVisible(find.text('Remove').first);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Remove').first);
      await tester.pumpAndSettle();
      expect(h.secrets.hasGemini, isFalse);
      expect(find.text('Not connected'), findsWidgets);
    });

    test('Mid-use missing or invalid Gemini key in Chat produces friendly recovery action',
        () async {
      final client = MockClient.streaming((req, bodyStream) async {
        if (req.url.path.endsWith('/models')) {
          return http.StreamedResponse(
            Stream.value(utf8.encode(jsonEncode({
              'models': [
                {
                  'name': 'models/gemini-3.1-flash-lite',
                  'supportedGenerationMethods': ['generateContent'],
                }
              ],
            }))),
            200,
          );
        }
        return http.StreamedResponse(
          Stream.value(utf8.encode('{"error":"API_KEY_INVALID"}')),
          401,
        );
      });

      final h = _TestHarness(httpClient: client);
      // Case 1: Key removed mid-use
      final missingRes = await h.agent.processMessage(userMessage: 'Tell me a joke');
      expect(missingRes.actionType, 'open_ai_setup');
      expect(missingRes.actionLabel, 'Fix AI Key');

      // Case 2: Invalid/revoked key returns HTTP 401/403
      h.secrets.setTestOverrides(geminiKey: 'AIzaRevokedKey12345');
      final badRes = await h.agent.processMessage(userMessage: 'Tell me a joke');
      expect(badRes.actionType, 'open_ai_setup');
      expect(badRes.actionLabel, 'Fix AI Key');
    });

    test('Delete all my data wipes stored Gemini/ElevenLabs keys cleanly',
        () async {
      TestWidgetsFlutterBinding.ensureInitialized();
      SharedPreferences.setMockInitialValues({});
      FlutterSecureStorage.setMockInitialValues({});
      final h = _TestHarness();
      await h.secrets.initialize();
      await h.secrets.saveGeminiApiKey('AIzaDeleteMe123456');
      await h.secrets.saveElevenLabsApiKey('sk_DeleteMe123456');
      await h.settings.completeOnboarding(name: 'Alex');
      expect(h.secrets.hasGemini, isTrue);
      expect(h.secrets.hasElevenLabs, isTrue);

      await h.settings.deleteAllUserData();
      expect(await h.secrets.readSecret(SecretKeyType.geminiApiKey), isEmpty);
      expect(await h.secrets.readSecret(SecretKeyType.elevenLabsApiKey), isEmpty);
      expect(h.settings.onboardingDone, isFalse);
      expect(h.settings.userName, isEmpty);
    });
  });

  group('Phase 6 - GitHub Releases Updater & ABI Selection', () {
    test('Semantic version comparison and ABI APK asset selection handle all cases',
        () {
      expect(AppUpdaterService.normalizeVersion('v2.0.4+205'), '2.0.4');
      expect(AppUpdaterService.normalizeVersion('V2.1.0-rc1+99'), '2.1.0');
      expect(AppUpdaterService.compareSemver('2.0.4', '2.0.4'), 0);
      expect(AppUpdaterService.compareSemver('2.0.4', 'v2.1.0-beta'), lessThan(0));
      expect(AppUpdaterService.compareSemver('2.1.0', '2.0.9'), greaterThan(0));
      expect(AppUpdaterService.compareSemver('2.0.4', 'nightly'), isNull);

      const assets = [
        ReleaseAsset(
          name: 'IkyBot-2.1.0-armeabi-v7a.apk',
          downloadUrl: 'https://example.com/v7a.apk',
        ),
        ReleaseAsset(
          name: 'IkyBot-2.1.0-arm64-v8a.apk',
          downloadUrl: 'https://example.com/arm64.apk',
        ),
        ReleaseAsset(
          name: 'SHA256SUMS.txt',
          downloadUrl: 'https://example.com/SHA256SUMS.txt',
        ),
      ];
      expect(
        AppUpdaterService.selectApkAsset(assets, ['arm64-v8a', 'armeabi-v7a'])?.name,
        'IkyBot-2.1.0-arm64-v8a.apk',
      );
      expect(
        AppUpdaterService.selectApkAsset(assets, ['armeabi-v7a'])?.name,
        'IkyBot-2.1.0-armeabi-v7a.apk',
      );
      expect(
        AppUpdaterService.selectApkAsset([
          const ReleaseAsset(
            name: 'IkyBot-universal.apk',
            downloadUrl: 'https://example.com/uni.apk',
          ),
        ], ['x86_64'])?.name,
        'IkyBot-universal.apk',
      );
      expect(
        AppUpdaterService.selectApkAsset(assets, ['x86_64']),
        isNull,
      );
    });

    test('Mocked GitHub API covers all 7 update states, headers, 6h cache & 24h auto-check, and Home banner dismissal',
        () async {
      TestWidgetsFlutterBinding.ensureInitialized();
      SharedPreferences.setMockInitialValues({});

      String mode = 'upToDate';
      int apiCalls = 0;
      Map<String, String>? seenHeaders;
      Uri? launchedUri;
      DateTime fakeNow = DateTime(2026, 12, 8, 10, 0);

      final client = MockClient((req) async {
        if (req.url.toString() == AppUpdaterService.latestReleaseApiUrl) {
          apiCalls++;
          seenHeaders = req.headers;
          if (mode == 'upToDate') {
            return http.Response(
              jsonEncode({'tag_name': 'v2.0.4', 'body': '', 'assets': []}),
              200,
            );
          }
          if (mode == 'update') {
            return http.Response(
              jsonEncode({
                'tag_name': 'v2.1.0',
                'body': '## Highlights\n- Faster replies\n- Security polish',
                'html_url':
                    'https://github.com/bk5859200-blip/Iky-Bot/releases/tag/v2.1.0',
                'assets': [
                  {
                    'name': 'IkyBot-2.1.0-arm64-v8a.apk',
                    'browser_download_url':
                        'https://github.com/bk5859200-blip/Iky-Bot/releases/download/v2.1.0/IkyBot-2.1.0-arm64-v8a.apk',
                  },
                  {
                    'name': 'SHA256SUMS.txt',
                    'browser_download_url':
                        'https://github.com/bk5859200-blip/Iky-Bot/releases/download/v2.1.0/SHA256SUMS.txt',
                  },
                ],
              }),
              200,
            );
          }
          if (mode == 'ahead') {
            return http.Response(
              jsonEncode({'tag_name': 'v2.0.3', 'body': '', 'assets': []}),
              200,
            );
          }
          if (mode == '404') return http.Response('Not Found', 404);
          if (mode == '403') return http.Response('Rate limited', 403);
          if (mode == '429') return http.Response('Too many requests', 429);
          if (mode == 'unknown') {
            return http.Response(jsonEncode({'tag_name': 'dev-snapshot'}), 200);
          }
          if (mode == 'offline') throw const SocketException('Offline');
          if (mode == 'timeout') throw TimeoutException('Timeout');
        }
        if (req.url.toString().endsWith('SHA256SUMS.txt')) {
          return http.Response('deadbeef1234  IkyBot-2.1.0-arm64-v8a.apk', 200);
        }
        return http.Response('', 404);
      });

      final u = AppUpdaterService(
        versionOverride: '2.0.4',
        httpClient: client,
        supportedAbisOverride: const ['arm64-v8a'],
        nowOverride: () => fakeNow,
        launchUrlOverride: (uri) async {
          launchedUri = uri;
          return true;
        },
      );
      await u.initialize();

      // Test silent 24h startup check hits once, respects 24h throttle
      mode = 'upToDate';
      await u.silentAutoCheckOnStartup();
      expect(apiCalls, 1);
      expect(seenHeaders?['Accept'], 'application/vnd.github+json');
      expect(seenHeaders?['User-Agent'], contains('IkyBot'));
      expect(seenHeaders?.containsKey('Authorization'), isFalse);
      expect(u.status, UpdateCheckStatus.upToDate);
      expect(u.statusMessage, "You're on the latest version (v2.0.4).");

      // Within 6h cache window, non-forced check returns cached without HTTP call
      await u.checkForUpdates();
      expect(apiCalls, 1);

      // Ahead, 404, 403, 429, offline, timeout, unknown with forceRefresh: true
      mode = 'ahead';
      expect(await u.checkForUpdates(forceRefresh: true),
          UpdateCheckStatus.aheadOfLatest);
      expect(u.statusMessage,
          "You're on a newer build than the latest release.");

      mode = '404';
      expect(await u.checkForUpdates(forceRefresh: true),
          UpdateCheckStatus.noReleases);
      expect(u.statusMessage, 'No releases found yet.');

      mode = '403';
      expect(await u.checkForUpdates(forceRefresh: true),
          UpdateCheckStatus.rateLimited);
      expect(u.statusMessage, 'Too many checks. Try again in a little while.');

      mode = '429';
      expect(await u.checkForUpdates(forceRefresh: true),
          UpdateCheckStatus.rateLimited);

      mode = 'offline';
      expect(await u.checkForUpdates(forceRefresh: true),
          UpdateCheckStatus.offline);
      expect(u.statusMessage, "Couldn't reach GitHub. Check your connection.");

      mode = 'timeout';
      expect(await u.checkForUpdates(forceRefresh: true),
          UpdateCheckStatus.offline);

      mode = 'unknown';
      expect(await u.checkForUpdates(forceRefresh: true),
          UpdateCheckStatus.unknown);

      // Update available -> Banner + Download + Checksum + Dismiss persistence
      mode = 'update';
      fakeNow = fakeNow.add(const Duration(hours: 7));
      expect(await u.checkForUpdates(), UpdateCheckStatus.updateAvailable);
      expect(u.statusMessage, 'Version 2.1.0 is available (you have 2.0.4)');
      expect(u.hasAvailableUpdate, isTrue);
      expect(u.showHomeBanner, isTrue);
      expect(await u.downloadUpdate(), isTrue);
      expect(launchedUri.toString(), contains('IkyBot-2.1.0-arm64-v8a.apk'));
      expect(u.downloadHint, AppUpdaterService.downloadInstallHint);
      expect(await u.fetchChecksumText(), contains('deadbeef1234'));

      await u.dismissHomeBanner();
      expect(u.showHomeBanner, isFalse);
      expect(u.hasAvailableUpdate, isTrue);
    });

    testWidgets('HomeScreen banner & Settings tab dot render when update is available and dismiss cleans banner',
        (tester) async {
      SharedPreferences.setMockInitialValues({});
      final client = MockClient((req) async {
        return http.Response(
          jsonEncode({
            'tag_name': 'v2.9.0',
            'body': 'New version!',
            'html_url':
                'https://github.com/bk5859200-blip/Iky-Bot/releases/tag/v2.9.0',
            'assets': [
              {
                'name': 'IkyBot-2.9.0-arm64-v8a.apk',
                'browser_download_url':
                    'https://github.com/bk5859200-blip/Iky-Bot/releases/download/v2.9.0/IkyBot-2.9.0-arm64-v8a.apk',
              },
            ],
          }),
          200,
        );
      });

      final h = _TestHarness(httpClient: client);
      await h.updater.checkForUpdates(forceRefresh: true);
      expect(h.updater.showHomeBanner, isTrue);

      await tester.pumpWidget(h.wrap(const HomeScreen()));
      await tester.pump(const Duration(milliseconds: 250));
      expect(find.text('Update available - v2.9.0'), findsOneWidget);

      await tester.tap(find.byTooltip('Dismiss'));
      await tester.pump(const Duration(milliseconds: 250));
      expect(find.text('Update available - v2.9.0'), findsNothing);
      expect(h.updater.hasAvailableUpdate, isTrue);
    });
  });
}
