import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/foundation.dart' show VoidCallback;
import 'package:http/http.dart' as http;
import '../models/chat_message.dart';
import '../utils/time_formatter.dart';
import 'briefing_service.dart';
import 'calendar_service.dart';
import 'diagnostic_log_service.dart';
import 'email_service.dart';
import 'local_db_service.dart';
import 'local_notification_service.dart';
import 'secret_store_service.dart';
export 'secret_store_service.dart' show ApiKeyVerifyResult;
import 'voice_service.dart';
import 'web_search_service.dart';

class AgentResponse {
  final String reply;
  final List<String> toolCalls;
  final ActionConfirmation? confirmation;
  final bool tasksModified;
  final int? firstTokenMs;
  final String? actionType;
  final String? actionLabel;

  AgentResponse({
    required this.reply,
    this.toolCalls = const [],
    this.confirmation,
    this.tasksModified = false,
    this.firstTokenMs,
    this.actionType,
    this.actionLabel,
  });
}

class AgentStreamEvent {
  final String? tokenDelta;
  final AgentResponse? finalResponse;

  AgentStreamEvent.token(this.tokenDelta) : finalResponse = null;
  AgentStreamEvent.done(this.finalResponse) : tokenDelta = null;
}

class GeminiAgentService {
  static const String androidPackageName = 'com.bhargava.iky';
  static const String releaseCertSha1 =
      '548E395509EC2D1AD68969038AEBE66DF53FFF5D';

  static const List<String> modelPriority = [
    'gemini-3.5-flash-lite',
    'gemini-3.1-flash-lite',
    'gemini-3.8-flash',
    'gemini-3-flash-preview',
    'gemini-2.5-flash-lite',
    'gemini-2.5-flash',
    'gemini-flash-lite-latest',
    'gemini-flash-latest',
  ];

  static String _buildSystemInstruction(String userName) {
    final cleanName = userName.trim();
    final addressLine = cleanName.isNotEmpty
        ? "You are Iky, $cleanName's calm, sharp, subtly witty personal assistant (Friday-style): warm, confident, concise, conversational, zero filler. Address them as $cleanName."
        : "You are Iky, a calm, sharp, subtly witty personal assistant (Friday-style): warm, confident, concise, conversational, zero filler.";
    final settingsTarget = cleanName.isNotEmpty ? cleanName : 'the user';
    return '''
$addressLine
Rules:
1. Never invent tasks, emails, or events, never print placeholders like "[tasks]", and NEVER answer task/reminder questions from old chat messages. Always call list_tasks and list_reminders right now to read live state.
2. Keep replies crisp with clean Markdown (bold/bullets, no heavy tables).
3. Write all times in 12-hour AM/PM format (e.g. 8:30 AM, 7:00 PM) unless 24-hour preference is active.
4. For weekday schedules set schedule_type="cron", cron_expression="M H * * 1-5", day_of_week="mon-fri", time_of_day="HH:MM".
5. If email/calendar isn't linked, tell $settingsTarget briefly to connect it in Settings. Calendar is read-only.
6. send_email, delete_task, delete_reminder return a confirmation card — ask $settingsTarget to tap Confirm.
''';
  }

  final SecretStoreService _secrets;
  final LocalDbService _db;
  final EmailService _email;
  final CalendarService _calendar;
  final LocalNotificationService? _notifications;
  final VoiceService? _voice;
  final BriefingService? _briefing;
  final http.Client? _httpClient;
  String Function()? getUserName;
  String Function()? getSpokenName;

  String _safeUserName() => (getUserName?.call() ?? '').trim();
  String _safeSpokenName() {
    final s = (getSpokenName?.call() ?? '').trim();
    return s.isNotEmpty ? s : _safeUserName();
  }

  static bool _supportsThinkingConfig(String model) {
    final m = model.toLowerCase().trim();
    // Gemini 3.5 Flash/Flash-Lite returns HTTP 400 INVALID_ARGUMENT when thinkingConfig is sent.
    if (m.startsWith('gemini-3.5')) return false;
    return true;
  }

  String? _discoveredModel;
  String? _lastWorkingModel;
  bool _discoveryAttempted = false;
  final Map<String, DateTime> _failedUntil = {};
  int? lastFirstTokenMs;
  String? lastErrorKind;

  String? get discoveredModel => _discoveredModel;

  /// Extracts the fastest supported Flash/Flash-Lite model from a ListModels JSON response.
  static String? selectFastestFlashModel(Map<String, dynamic> decoded) {
    final models = decoded['models'] as List<dynamic>? ?? [];
    final available = <String>{};
    for (final m in models) {
      if (m is! Map) continue;
      final methods =
          (m['supportedGenerationMethods'] as List<dynamic>? ?? [])
              .map((e) => e.toString())
              .toList();
      if (!methods.contains('generateContent')) continue;
      final fullName = (m['name'] ?? '').toString();
      final shortName = fullName.replaceFirst('models/', '').trim();
      if (shortName.isEmpty) continue;
      if (shortName.contains('-tts') || shortName.contains('-image')) continue;
      available.add(shortName);
    }

    for (final preferred in modelPriority) {
      if (available.contains(preferred)) return preferred;
    }
    final lite = available.where((m) => m.contains('flash-lite')).toList();
    if (lite.isNotEmpty) return lite.first;
    final flash = available.where((m) => m.contains('flash')).toList();
    if (flash.isNotEmpty) return flash.first;
    if (available.isNotEmpty) return available.first;
    return null;
  }

  static bool isLikelyGeminiKeyFormat(String rawKey) {
    final k = SecretStoreService.cleanSecretInput(rawKey);
    return k.startsWith('AIza') || k.startsWith('AQ.');
  }

  /// Verifies a user-supplied Gemini API key via a minimal ListModels request
  /// (key sent strictly in `x-goog-api-key` header, 10s timeout), caches the
  /// fastest Flash model, and stores the key in encrypted storage on success.
  Future<ApiKeyVerifyResult> verifyAndSaveApiKey(String rawKey) async {
    final cleanKey = SecretStoreService.cleanSecretInput(rawKey);
    if (cleanKey.isEmpty) {
      return const ApiKeyVerifyResult(
        ok: false,
        kind: 'empty',
        message: 'Paste your Google AI key first.',
      );
    }

    final client = _httpClient ?? http.Client();
    try {
      final uri =
          Uri.parse('https://generativelanguage.googleapis.com/v1beta/models');
      final resp = await client
          .get(
            uri,
            headers: {
              'x-goog-api-key': cleanKey,
              'X-Android-Package': androidPackageName,
              'X-Android-Cert': releaseCertSha1,
            },
          )
          .timeout(const Duration(seconds: 10));

      if (resp.statusCode == 200) {
        final decoded = jsonDecode(resp.body) as Map<String, dynamic>;
        final picked =
            selectFastestFlashModel(decoded) ?? SecretStoreService.defaultGeminiModel;
        _discoveredModel = picked;
        _lastWorkingModel = picked;
        _discoveryAttempted = true;
        await _secrets.saveGeminiApiKey(cleanKey);
        await _secrets.saveDiscoveredGeminiModel(picked);
        DiagnosticLogService.instance.log(
          'Chat',
          'Gemini key verified; selected model: $picked',
        );
        return ApiKeyVerifyResult(
          ok: true,
          kind: 'ok',
          message: 'Connected',
          model: picked,
          statusCode: 200,
        );
      }

      final bodyLow = resp.body.toLowerCase();
      DiagnosticLogService.instance.log(
        'Chat',
        'Gemini verify failed with status ${resp.statusCode}',
      );
      if (resp.statusCode == 429) {
        return const ApiKeyVerifyResult(
          ok: false,
          kind: 'quota',
          statusCode: 429,
          message:
              'This key hit a quota or rate limit. Free keys have daily limits and reset automatically — wait a bit or try another key.',
        );
      }
      if (resp.statusCode == 403 ||
          bodyLow.contains('location') ||
          bodyLow.contains('region') ||
          bodyLow.contains('permission_denied')) {
        return ApiKeyVerifyResult(
          ok: false,
          kind: 'permission',
          statusCode: resp.statusCode,
          message:
              'This key does not have permission yet, or Gemini is not supported in your region.',
        );
      }
      if (resp.statusCode == 400 ||
          resp.statusCode == 401 ||
          bodyLow.contains('api_key_invalid') ||
          bodyLow.contains('invalid')) {
        return ApiKeyVerifyResult(
          ok: false,
          kind: 'invalid',
          statusCode: resp.statusCode,
          message:
              'That key did not work. Double-check you copied the whole key from Google AI Studio.',
        );
      }
      return ApiKeyVerifyResult(
        ok: false,
        kind: 'other',
        statusCode: resp.statusCode,
        message: 'Could not verify right now. Please try again in a moment.',
      );
    } on TimeoutException {
      return const ApiKeyVerifyResult(
        ok: false,
        kind: 'timeout',
        message: 'Google took too long to respond. Check your connection and try again.',
      );
    } on SocketException {
      return const ApiKeyVerifyResult(
        ok: false,
        kind: 'offline',
        message: 'You appear to be offline. Connect to the internet and try again.',
      );
    } on http.ClientException {
      return const ApiKeyVerifyResult(
        ok: false,
        kind: 'offline',
        message: 'Could not reach Google. Check your internet connection and try again.',
      );
    } catch (e) {
      DiagnosticLogService.instance.log(
        'Chat',
        'Gemini verify error: ${e.runtimeType}',
      );
      return const ApiKeyVerifyResult(
        ok: false,
        kind: 'other',
        message: 'Could not verify that key right now. Please try again.',
      );
    } finally {
      if (_httpClient == null) client.close();
    }
  }

  /// Calls Gemini ListModels ONCE per session (or on refresh) to pick the fastest
  /// available Flash/Flash-Lite model supported by the user's API key.
  Future<String?> discoverFastestModel({bool forceRefresh = false}) async {
    if (_discoveryAttempted && !forceRefresh && _discoveredModel != null) {
      return _discoveredModel;
    }
    _discoveryAttempted = true;
    final key = await _secrets.readSecret(SecretKeyType.geminiApiKey);
    if (!_secrets.hasProxy && key.isEmpty) return null;

    final client = _httpClient ?? http.Client();
    try {
      final uri = _secrets.hasProxy
          ? Uri.parse('${_secrets.proxyUrl}/gemini/models')
          : Uri.parse('https://generativelanguage.googleapis.com/v1beta/models');
      final headers = _secrets.hasProxy
          ? <String, String>{
              'Authorization': 'Bearer ${_secrets.proxyToken}',
            }
          : <String, String>{
              'x-goog-api-key': key,
              'X-Android-Package': androidPackageName,
              'X-Android-Cert': releaseCertSha1,
            };
      final resp = await client
          .get(uri, headers: headers)
          .timeout(const Duration(seconds: 10));

      if (resp.statusCode != 200) {
        DiagnosticLogService.instance.log(
          'Chat',
          'ListModels HTTP ${resp.statusCode}',
        );
        return null;
      }

      final decoded = jsonDecode(resp.body) as Map<String, dynamic>;
      final picked = selectFastestFlashModel(decoded);
      if (picked != null && picked.isNotEmpty) {
        _discoveredModel = picked;
        _lastWorkingModel = picked;
        await _secrets.saveDiscoveredGeminiModel(picked);
        DiagnosticLogService.instance.log(
          'Chat',
          'Discovered fastest model: $picked',
        );
        return picked;
      }
    } catch (e) {
      DiagnosticLogService.instance.log(
        'Chat',
        'ListModels skipped: ${e.runtimeType}',
      );
    } finally {
      if (_httpClient == null) client.close();
    }
    return null;
  }

  GeminiAgentService({
    required SecretStoreService secrets,
    required LocalDbService db,
    required EmailService email,
    required CalendarService calendar,
    LocalNotificationService? notifications,
    VoiceService? voice,
    BriefingService? briefing,
    http.Client? httpClient,
    this.getUserName,
    this.getSpokenName,
  })  : _secrets = secrets,
        _db = db,
        _email = email,
        _calendar = calendar,
        _notifications = notifications,
        _voice = voice,
        _briefing = briefing,
        _httpClient = httpClient;

  // Prune tool schemas per user intent to slash token count & first-token latency
  static List<Map<String, dynamic>> _toolsForIntent(String raw) {
    final low = raw.toLowerCase();
    final includeTasks = low.contains('task') ||
        low.contains('remind') ||
        low.contains('schedule') ||
        low.contains('alarm') ||
        low.contains('plan') ||
        low.contains('every') ||
        low.contains('daily') ||
        low.contains('weekday') ||
        low.contains('todo') ||
        low.contains('routine') ||
        low.contains('pending') ||
        low.contains('list') ||
        low.contains('what do i') ||
        low.contains('delete') ||
        low.contains('remove') ||
        low.contains('pause');
    final includeEmail = low.contains('email') ||
        low.contains('mail') ||
        low.contains('gmail') ||
        low.contains('inbox') ||
        low.contains('unread') ||
        low.contains('draft') ||
        low.contains('send') ||
        low.contains('reply');
    final includeCal = low.contains('calendar') ||
        low.contains('agenda') ||
        low.contains('meeting') ||
        low.contains('event') ||
        low.contains('plan') ||
        low.contains('schedule') ||
        low.contains('today') ||
        low.contains('tomorrow') ||
        low.contains('week');
    final includeMem = low.contains('remember') ||
        low.contains('prefer') ||
        low.contains('favorite') ||
        low.contains('habit') ||
        low.contains('know about me');
    final includeWeb = low.contains('search') ||
        low.contains('look up') ||
        low.contains('what is') ||
        low.contains('who is') ||
        low.contains('news') ||
        low.contains('weather');

    Map<String, dynamic> schema(Map<String, dynamic> props,
        {List<String>? required}) {
      return {
        'type': 'OBJECT',
        'properties': props,
        if (required != null && required.isNotEmpty) 'required': required,
      };
    }

    final list = <Map<String, dynamic>>[];

    if (includeTasks) {
      list.addAll([
        {
          'name': 'list_tasks',
          'description': 'List scheduled tasks & automations.',
          'parameters': schema({
            'status': {'type': 'STRING'},
          }),
        },
        {
          'name': 'create_task',
          'description': 'Create & schedule a timed or email automation.',
          'parameters': schema({
            'title': {'type': 'STRING'},
            'description': {'type': 'STRING'},
            'trigger_type': {'type': 'STRING'},
            'schedule_type': {'type': 'STRING'},
            'time_of_day': {'type': 'STRING'},
            'day_of_week': {'type': 'STRING'},
            'cron_expression': {'type': 'STRING'},
          }, required: ['title']),
        },
        {
          'name': 'update_task',
          'description': 'Update task active state, title, or time.',
          'parameters': schema({
            'task_id': {'type': 'STRING'},
            'title': {'type': 'STRING'},
            'time_of_day': {'type': 'STRING'},
            'is_active': {'type': 'BOOLEAN'},
          }, required: ['task_id']),
        },
        {
          'name': 'delete_task',
          'description': 'Ask confirmation to delete a task.',
          'parameters': schema({
            'task_id': {'type': 'STRING'},
          }, required: ['task_id']),
        },
        {
          'name': 'list_reminders',
          'description': 'List saved personal reminders.',
          'parameters': schema({'include_completed': {'type': 'BOOLEAN'}}),
        },
        {
          'name': 'create_reminder',
          'description': 'Create a personal reminder.',
          'parameters': schema({
            'title': {'type': 'STRING'},
            'due_date': {'type': 'STRING'},
          }, required: ['title']),
        },
        {
          'name': 'delete_reminder',
          'description': 'Ask confirmation to delete a reminder.',
          'parameters': schema({
            'reminder_id': {'type': 'STRING'},
          }, required: ['reminder_id']),
        },
      ]);
    }

    if (includeMem) {
      list.addAll([
        {
          'name': 'save_user_preference',
          'description': 'Save a persistent user preference or memory.',
          'parameters': schema({
            'key': {'type': 'STRING'},
            'value': {'type': 'STRING'},
          }, required: ['key', 'value']),
        },
        {
          'name': 'get_user_preferences',
          'description': 'Read saved preferences.',
          'parameters': schema({}),
        },
      ]);
    }

    if (includeEmail) {
      list.addAll([
        {
          'name': 'read_unread_emails',
          'description': 'Read unread emails from Gmail.',
          'parameters': schema({'max_results': {'type': 'INTEGER'}}),
        },
        {
          'name': 'search_emails',
          'description': 'Search inbox emails.',
          'parameters': schema({
            'query': {'type': 'STRING'},
            'max_results': {'type': 'INTEGER'},
          }, required: ['query']),
        },
        {
          'name': 'draft_email',
          'description': 'Save an email draft without sending.',
          'parameters': schema({
            'to': {'type': 'STRING'},
            'subject': {'type': 'STRING'},
            'body': {'type': 'STRING'},
          }, required: ['to', 'subject', 'body']),
        },
        {
          'name': 'send_email',
          'description': 'Stage email send with confirmation card.',
          'parameters': schema({
            'to': {'type': 'STRING'},
            'subject': {'type': 'STRING'},
            'body': {'type': 'STRING'},
          }, required: ['to', 'subject', 'body']),
        },
      ]);
    }

    if (includeCal) {
      list.addAll([
        {
          'name': 'get_today_agenda',
          'description': "Get today's calendar events.",
          'parameters': schema({}),
        },
        {
          'name': 'list_upcoming_events',
          'description': 'List upcoming calendar events.',
          'parameters': schema({'days_ahead': {'type': 'INTEGER'}}),
        },
      ]);
    }

    if (includeWeb) {
      list.add({
        'name': 'web_search',
        'description': 'Quick web lookup for factual info.',
        'parameters': schema({'query': {'type': 'STRING'}}, required: ['query']),
      });
    }

    return list;
  }

  Future<Map<String, dynamic>> _executeTool(
    String name,
    Map<String, dynamic> args,
    List<ActionConfirmation> pendingConfirmations,
    VoidCallback onTasksModified,
  ) async {
    switch (name) {
      case 'list_tasks':
        final list = await _db.listTasks(status: args['status'] as String?);
        return {
          'count': list.length,
          'tasks': list.map((t) {
            final j = t.toJson();
            if (t.timeOfDay != null && t.timeOfDay!.isNotEmpty) {
              j['display_time'] = TimeFormatter.formatHhMm(t.timeOfDay);
            }
            return j;
          }).toList(),
        };

      case 'create_task':
        final title = (args['title'] as String?) ?? 'New Task';
        final created = await _db.createTask(
          title: title,
          description: (args['description'] as String?) ?? '',
          triggerType: (args['trigger_type'] as String?) ?? 'time',
          scheduleType: (args['schedule_type'] as String?) ?? 'daily',
          timeOfDay: (args['time_of_day'] as String?) ?? '08:30',
          dayOfWeek: args['day_of_week'] as String?,
          cronExpression: args['cron_expression'] as String?,
          caller: 'GeminiAgentService.create_task',
        );
        final all = await _db.listTasks();
        await _notifications?.syncScheduledTasks(
          all,
          voiceService: _voice,
          spokenName: _safeSpokenName(),
        );
        onTasksModified();
        final createdJson = created.toJson();
        if (created.timeOfDay != null) {
          createdJson['display_time'] = TimeFormatter.formatHhMm(created.timeOfDay);
        }
        return {'status': 'created', 'task': createdJson};

      case 'update_task':
        final updated = await _db.updateTask(
          taskId: (args['task_id'] as String?) ?? '',
          title: args['title'] as String?,
          timeOfDay: args['time_of_day'] as String?,
          isActive: args['is_active'] as bool?,
          caller: 'GeminiAgentService.update_task',
        );
        if (updated == null) {
          return {'status': 'not_found', 'task_id': args['task_id']};
        }
        final allAfter = await _db.listTasks();
        await _notifications?.syncScheduledTasks(
          allAfter,
          voiceService: _voice,
          spokenName: _safeSpokenName(),
        );
        onTasksModified();
        final updatedJson = updated.toJson();
        if (updated.timeOfDay != null) {
          updatedJson['display_time'] = TimeFormatter.formatHhMm(updated.timeOfDay);
        }
        return {'status': 'updated', 'task': updatedJson};

      case 'delete_task':
        final tid = (args['task_id'] as String?) ?? '';
        final existing = await _db.getTask(tid);
        final title = existing?.title ?? tid;
        final conf = await _db.createPendingAction(
          actionType: 'delete_task',
          title: "Delete task '$title'?",
          summary: "Permanently removes '$title' and cancels its reminder.",
          payload: {'task_id': tid, 'task_title': title},
        );
        pendingConfirmations.add(conf);
        return {'status': 'confirmation_required', 'action_id': conf.actionId};

      case 'list_reminders':
        final rems = await _db.listReminders(
          includeCompleted: (args['include_completed'] as bool?) ?? false,
        );
        return {'count': rems.length, 'reminders': rems};

      case 'create_reminder':
        final rTitle = (args['title'] as String?) ?? 'Reminder';
        final createdRem = await _db.createReminder(
          title: rTitle,
          dueDate: args['due_date'] as String?,
        );
        if (_voice != null) {
          unawaited(_voice!.precacheAudio(
            LocalNotificationService.buildReminderSpeech(
              title: rTitle,
              spokenName: _safeSpokenName(),
            ),
          ));
        }
        return createdRem;

      case 'delete_reminder':
        final rid = (args['reminder_id'] as String?) ?? '';
        final conf = await _db.createPendingAction(
          actionType: 'delete_reminder',
          title: 'Delete reminder?',
          summary: 'Removes this saved reminder.',
          payload: {'reminder_id': rid},
        );
        pendingConfirmations.add(conf);
        return {'status': 'confirmation_required', 'action_id': conf.actionId};

      case 'save_user_preference':
        return _db.setMemory(
          (args['key'] as String?) ?? 'preference',
          (args['value'] as String?) ?? '',
        );

      case 'get_user_preferences':
        final mems = await _db.getAllMemories();
        return {'count': mems.length, 'memories': mems};

      case 'read_unread_emails':
      case 'summarize_emails':
        if (!_email.isConfigured) {
          return {'status': 'not_configured', 'message': 'Email not linked yet.'};
        }
        try {
          final emails = await _email.readUnreadEmails(
            maxResults: (args['max_results'] as num?)?.toInt() ?? 5,
          );
          return {'status': 'ok', 'count': emails.length, 'emails': emails};
        } catch (e) {
          DiagnosticLogService.instance.log(
            'Email',
            'readUnreadEmails tool error: ${e.runtimeType}',
          );
          return {
            'status': 'error',
            'message': 'Could not reach inbox right now (${e.runtimeType}).',
          };
        }

      case 'search_emails':
        if (!_email.isConfigured) {
          return {'status': 'not_configured', 'message': 'Email not linked yet.'};
        }
        try {
          final emails = await _email.searchEmails(
            (args['query'] as String?) ?? '',
            maxResults: (args['max_results'] as num?)?.toInt() ?? 5,
          );
          return {'status': 'ok', 'count': emails.length, 'emails': emails};
        } catch (e) {
          DiagnosticLogService.instance.log(
            'Email',
            'searchEmails tool error: ${e.runtimeType}',
          );
          return {
            'status': 'error',
            'message': 'Email search failed (${e.runtimeType}).',
          };
        }

      case 'draft_email':
        if (!_email.isConfigured) {
          return {'status': 'not_configured', 'message': 'Email not linked yet.'};
        }
        return _email.draftEmail(
          to: (args['to'] as String?) ?? '',
          subject: (args['subject'] as String?) ?? '(No subject)',
          body: (args['body'] as String?) ?? '',
        );

      case 'send_email':
        final to = (args['to'] as String?) ?? '';
        final subject = (args['subject'] as String?) ?? '';
        final body = (args['body'] as String?) ?? '';
        final conf = await _db.createPendingAction(
          actionType: 'send_email',
          title: 'Send Email to $to',
          summary: 'Subject: "$subject"\n\n$body',
          payload: {'to': to, 'subject': subject, 'body': body},
        );
        pendingConfirmations.add(conf);
        return {'status': 'confirmation_required', 'action_id': conf.actionId};

      case 'get_today_agenda':
        if (!_calendar.isConfigured) {
          return {'status': 'not_configured', 'message': 'Calendar access off.'};
        }
        final evs = await _calendar.getTodayAgenda();
        return {'status': 'ok', 'count': evs.length, 'events': evs};

      case 'list_upcoming_events':
        if (!_calendar.isConfigured) {
          return {'status': 'not_configured', 'message': 'Calendar access off.'};
        }
        final evs = await _calendar.listUpcomingEvents(
          daysAhead: (args['days_ahead'] as num?)?.toInt() ?? 7,
        );
        return {'status': 'ok', 'count': evs.length, 'events': evs};

      case 'web_search':
        return WebSearchService.searchWeb(
          (args['query'] as String?) ?? '',
        );

      default:
        return {'error': 'Unknown tool $name'};
    }
  }

  Future<Map<String, dynamic>> resolveConfirmation({
    required String actionId,
    required bool confirm,
  }) async {
    final action = await _db.getPendingAction(actionId);
    if (action == null) {
      return {'ok': false, 'message': 'Request expired.'};
    }

    await _db.markPendingActionResolved(actionId, confirm);
    if (!confirm) {
      return {'ok': true, 'message': 'Cancelled, boss.', 'tasks_modified': false};
    }

    switch (action.actionType) {
      case 'send_email':
        if (!_email.isConfigured) {
          return {'ok': false, 'message': 'Email is not linked.'};
        }
        try {
          final res = await _email.sendEmailDirect(
            to: (action.payload['to'] ?? '').toString(),
            subject: (action.payload['subject'] ?? '').toString(),
            body: (action.payload['body'] ?? '').toString(),
          );
          return {'ok': true, 'message': res['message'], 'tasks_modified': false};
        } catch (_) {
          return {'ok': false, 'message': 'Could not send right now.'};
        }

      case 'delete_task':
        final tid = (action.payload['task_id'] ?? '').toString();
        final title = (action.payload['task_title'] ?? '').toString();
        final ok = await _db.deleteTask(
          tid,
          caller: 'GeminiAgentService.confirmDelete',
        );
        await _notifications?.cancelTaskSchedule(
          tid,
          taskTitle: title.isNotEmpty ? title : null,
          voiceService: _voice,
          spokenName: _safeSpokenName(),
        );
        final all = await _db.listTasks();
        await _notifications?.syncScheduledTasks(
          all,
          voiceService: _voice,
          spokenName: _safeSpokenName(),
        );
        return {
          'ok': ok,
          'message': ok ? 'Task deleted.' : 'Task already removed.',
          'tasks_modified': true,
        };

      case 'delete_reminder':
        final rid = (action.payload['reminder_id'] ?? '').toString();
        final ok = await _db.deleteReminder(rid);
        return {
          'ok': ok,
          'message': ok ? 'Reminder removed.' : 'Reminder already removed.',
          'tasks_modified': true,
        };

      default:
        return {'ok': true, 'message': 'Done.'};
    }
  }

  /// Streams real SSE response tokens as they arrive from Gemini, running tools in parallel.
  Stream<AgentStreamEvent> streamMessage({
    required String userMessage,
    List<ChatMessage> history = const [],
  }) async* {
    final totalSw = Stopwatch()..start();

    // 1. Instant local intents (zero LLM call, <15ms!)
    final instant = await _tryInstantLocalIntent(userMessage);
    if (instant != null) {
      lastFirstTokenMs = totalSw.elapsedMilliseconds;
      yield AgentStreamEvent.done(AgentResponse(
        reply: instant.reply,
        toolCalls: instant.toolCalls,
        confirmation: instant.confirmation,
        tasksModified: instant.tasksModified,
        firstTokenMs: lastFirstTokenMs,
        actionType: instant.actionType,
        actionLabel: instant.actionLabel,
      ));
      return;
    }

    final key = await _secrets.readSecret(SecretKeyType.geminiApiKey);
    if (!_secrets.hasProxy && key.isEmpty) {
      final offlineTask = await _tryOfflineTaskParse(userMessage);
      if (offlineTask != null) {
        yield AgentStreamEvent.done(offlineTask);
        return;
      }
      final name = _safeUserName();
      final who = name.isNotEmpty ? ', $name' : '';
      yield AgentStreamEvent.done(AgentResponse(
        reply:
            "Your AI key isn't connected right now$who. Add your Google Gemini key to keep chatting — your local tasks and reminders still work anytime.",
        actionType: 'open_ai_setup',
        actionLabel: 'Fix AI Key',
      ));
      return;
    }

    final timeModeNote = TimeFormatter.defaultUse24Hour
        ? 'Time preference: 24-hour format (e.g. 08:30, 14:00).'
        : 'Time preference: 12-hour AM/PM format (e.g. 8:30 AM, 2:00 PM).';
    final memBlock = await _db.formatMemoriesForPrompt();
    final sysText = [
      _buildSystemInstruction(_safeUserName()).trim(),
      timeModeNote,
      if (memBlock.isNotEmpty) memBlock,
    ].join('\n\n');

    final baseContents = <Map<String, dynamic>>[];
    final trimmed =
        history.length > 10 ? history.sublist(history.length - 10) : history;
    for (final m in trimmed) {
      if (m.text.trim().isEmpty) continue;
      // Do NOT feed stale task/reminder lists from earlier chat turns into Gemini
      final safeHistoryText = (!m.isUser &&
              (m.text.contains('**Scheduled**') ||
                  m.text.contains('**Reminders**') ||
                  m.text.contains("what you have lined up") ||
                  m.text.contains('Daily Morning Briefing') ||
                  m.text.contains('Drink Water & Desk Stretch')))
          ? '[Previous task snapshot omitted — always call list_tasks and list_reminders for live state.]'
          : m.text;
      baseContents.add({
        'role': m.isUser ? 'user' : 'model',
        'parts': [
          {'text': safeHistoryText}
        ],
      });
    }
    baseContents.add({
      'role': 'user',
      'parts': [
        {'text': userMessage}
      ],
    });

    if (!_discoveryAttempted) {
      await discoverFastestModel();
    }

    final now = DateTime.now();
    final orderedModels = <String>[
      if (_discoveredModel != null) _discoveredModel!,
      if (_lastWorkingModel != null) _lastWorkingModel!,
      _secrets.geminiModel,
      ...modelPriority,
    ];
    final candidates = <String>[];
    for (final m in orderedModels) {
      final clean = m.trim();
      if (clean.isEmpty || candidates.contains(clean)) continue;
      final blockedUntil = _failedUntil[clean];
      if (blockedUntil != null && blockedUntil.isAfter(now)) continue;
      candidates.add(clean);
    }
    if (candidates.isEmpty) {
      candidates.addAll([_secrets.geminiModel, ...modelPriority]);
    }
    // Keep fast: try cached/discovered model + at most 1 fallback (no long dead-model walking)
    final activeCandidates = candidates.take(2).toList();

    final tools = _toolsForIntent(userMessage);
    bool tasksModified = false;
    lastErrorKind = null;
    ({String kind, int? code, String? detail})? finalError;

    for (final model in activeCandidates) {
      final contents = List<Map<String, dynamic>>.from(baseContents);
      final executedTools = <String>[];
      final pendingConfirmations = <ActionConfirmation>[];
      final replyBuffer = StringBuffer();
      int? ttftMs;
      bool modelFailed = false;
      bool emailSetupNeeded = false;

      for (int step = 0; step < 4; step++) {
        bool allowThinkingCfg = _supportsThinkingConfig(model);
        bool retryWithoutThinking = false;
        final fnCalls = <Map<String, dynamic>>[];
        final modelParts = <Map<String, dynamic>>[];
        bool hadHttpError = false;

        do {
          retryWithoutThinking = false;
          hadHttpError = false;
          fnCalls.clear();
          modelParts.clear();

          final payload = <String, dynamic>{
            'systemInstruction': {
              'parts': [
                {'text': sysText}
              ],
            },
            'contents': contents,
            if (tools.isNotEmpty)
              'tools': [
                {'functionDeclarations': tools}
              ],
            'generationConfig': {
              'temperature': 0.35,
              if (allowThinkingCfg) 'thinkingConfig': {'thinkingBudget': 0},
            },
          };

          await for (final ev in _streamGeminiSse(
            apiKey: key,
            model: model,
            payload: payload,
          )) {
            if (ev.error != null) {
              if (ev.error!.code == 400 && allowThinkingCfg) {
                allowThinkingCfg = false;
                retryWithoutThinking = true;
                DiagnosticLogService.instance.log(
                  'Chat',
                  'Retrying $model step $step without thinkingConfig after HTTP 400',
                );
                break;
              }
              hadHttpError = true;
              finalError = ev.error;
              lastErrorKind = ev.error!.kind;
              break;
            }
            if (ev.rawPart != null) {
              // Preserve verbatim Gemini part (including thoughtSignature & functionCall.id)
              modelParts.add(ev.rawPart!);
              final fc = ev.rawPart!['functionCall'];
              if (fc is Map) {
                fnCalls.add(Map<String, dynamic>.from(fc));
              }
            }
            if (ev.textDelta != null && ev.textDelta!.isNotEmpty) {
              if (ttftMs == null) {
                ttftMs = totalSw.elapsedMilliseconds;
                lastFirstTokenMs = ttftMs;
              }
              replyBuffer.write(ev.textDelta);
              if (ev.rawPart == null) {
                modelParts.add({'text': ev.textDelta});
              }
              yield AgentStreamEvent.token(ev.textDelta);
            }
          }
        } while (retryWithoutThinking);

        if (hadHttpError) {
          if (finalError?.kind == 'no_internet') {
            modelFailed = true;
            break;
          }
          _failedUntil[model] = DateTime.now().add(const Duration(minutes: 5));
          modelFailed = true;
          break;
        }

        if (fnCalls.isEmpty) {
          final finalReply = replyBuffer.toString().trim();
          if (finalReply.isNotEmpty) {
            _lastWorkingModel = model;
            _failedUntil.remove(model);
            yield AgentStreamEvent.done(AgentResponse(
              reply: finalReply,
              toolCalls: executedTools,
              confirmation: pendingConfirmations.isNotEmpty
                  ? pendingConfirmations.first
                  : null,
              tasksModified: tasksModified,
              firstTokenMs: ttftMs ?? totalSw.elapsedMilliseconds,
              actionType: emailSetupNeeded ? 'open_email_setup' : null,
              actionLabel: emailSetupNeeded ? 'Connect Email' : null,
            ));
            return;
          }
          break;
        }

        contents.add({'role': 'model', 'parts': modelParts});

        // Run all requested tool calls concurrently!
        final toolResults = await Future.wait(fnCalls.map((fc) async {
          final fnName = (fc['name'] ?? '').toString();
          final fnArgs = fc['args'] is Map
              ? Map<String, dynamic>.from(fc['args'] as Map)
              : <String, dynamic>{};
          executedTools.add(fnName);
          final result = await _executeTool(
            fnName,
            fnArgs,
            pendingConfirmations,
            () => tasksModified = true,
          );
          if (result['status'] == 'not_configured' &&
              (fnName.contains('email') || fnName == 'draft_email')) {
            emailSetupNeeded = true;
          }
          final respPart = <String, dynamic>{
            'name': fnName,
            'response': {'result': result},
          };
          if (fc['id'] != null) {
            respPart['id'] = fc['id'];
          }
          return {'functionResponse': respPart};
        }));

        if (pendingConfirmations.isNotEmpty) {
          _lastWorkingModel = model;
          final name = _safeUserName();
          final msg = name.isNotEmpty
              ? "All set, $name — tap Confirm below when you'd like me to proceed."
              : "All set — tap Confirm below when you'd like me to proceed.";
          yield AgentStreamEvent.done(AgentResponse(
            reply: msg,
            toolCalls: executedTools,
            confirmation: pendingConfirmations.first,
            tasksModified: tasksModified,
            firstTokenMs: totalSw.elapsedMilliseconds,
          ));
          return;
        }

        contents.add({'role': 'user', 'parts': toolResults});
      }

      if (!modelFailed && replyBuffer.isNotEmpty) {
        _lastWorkingModel = model;
        lastErrorKind = null;
        yield AgentStreamEvent.done(AgentResponse(
          reply: replyBuffer.toString().trim(),
          toolCalls: executedTools,
          tasksModified: tasksModified,
          firstTokenMs: ttftMs ?? totalSw.elapsedMilliseconds,
        ));
        return;
      }
      if (finalError?.kind == 'no_internet') break;
    }

    // Fallback offline plain-language parser for tasks if network was slow/down
    final offlineTask = await _tryOfflineTaskParse(userMessage);
    if (offlineTask != null) {
      yield AgentStreamEvent.done(offlineTask);
      return;
    }

    if (finalError?.kind == 'http_401' || finalError?.kind == 'http_403') {
      final name = _safeUserName();
      final who = name.isNotEmpty ? ', $name' : '';
      yield AgentStreamEvent.done(AgentResponse(
        reply:
            "Your Google Gemini key is invalid or doesn't have permission right now$who. Update it to keep chatting.",
        actionType: 'open_ai_setup',
        actionLabel: 'Fix AI Key',
      ));
      return;
    }

    yield AgentStreamEvent.done(AgentResponse(
      reply: _friendlyErrorMessage(finalError, userName: _safeUserName()),
    ));
  }

  static String _friendlyErrorMessage(
    ({String kind, int? code, String? detail})? err, {
    String userName = '',
  }) {
    final who = userName.trim().isNotEmpty ? ', ${userName.trim()}' : '';
    if (err == null) {
      return "I couldn't reach the assistant right now$who. Your saved tasks and offline reminders still work normally.";
    }
    switch (err.kind) {
      case 'no_internet':
        return "You're offline right now$who — check Wi-Fi or mobile data. Your saved tasks and alarms still run locally.";
      case 'timeout':
        return "That took too long to come through. Give it another try in a moment.";
      case 'http_400':
        return "I couldn't handle that phrasing right now. Try asking a slightly different way.";
      case 'http_401':
      case 'http_403':
        return "Assistant access isn't authorized right now. Try again in a moment.";
      case 'http_404':
        return "Assistant service is refreshing. Restart Iky or try again shortly.";
      case 'http_429':
        return "Too many requests right now. Wait a few seconds and try again.";
      case 'http_500':
      case 'http_502':
      case 'http_503':
      case 'http_504':
        return "The assistant service is temporarily busy. Try again shortly.";
      default:
        return "Connection hit a snag right now. Try again in a moment.";
    }
  }

  /// Convenience Future wrapper for unit tests & non-streaming callers.
  Future<AgentResponse> processMessage({
    required String userMessage,
    List<ChatMessage> history = const [],
  }) async {
    AgentResponse? finalRes;
    final tokens = StringBuffer();
    await for (final ev in streamMessage(
      userMessage: userMessage,
      history: history,
    )) {
      if (ev.tokenDelta != null) tokens.write(ev.tokenDelta);
      if (ev.finalResponse != null) finalRes = ev.finalResponse;
    }
    return finalRes ?? AgentResponse(reply: tokens.toString().trim());
  }

  Stream<
      ({
        String? textDelta,
        Map<String, dynamic>? rawPart,
        ({String kind, int? code, String? detail})? error,
      })>
      _streamGeminiSse({
    required String apiKey,
    required String model,
    required Map<String, dynamic> payload,
  }) async* {
    final useProxy = _secrets.hasProxy;
    final uri = useProxy
        ? Uri.parse('${_secrets.proxyUrl}/gemini')
        : Uri.parse(
            'https://generativelanguage.googleapis.com/v1beta/models/$model:streamGenerateContent?alt=sse',
          );
    final reqHeaders = useProxy
        ? <String, String>{
            'Authorization': 'Bearer ${_secrets.proxyToken}',
            'Content-Type': 'application/json',
          }
        : <String, String>{
            'x-goog-api-key': apiKey,
            'X-Android-Package': androidPackageName,
            'X-Android-Cert': releaseCertSha1,
            'Content-Type': 'application/json',
          };
    final reqBody = useProxy
        ? jsonEncode({'model': model, 'stream': true, 'payload': payload})
        : jsonEncode(payload);
    final client = _httpClient ?? http.Client();
    try {
      for (int attempt = 0; attempt < 2; attempt++) {
        try {
          final req = http.Request('POST', uri)
            ..headers.addAll(reqHeaders)
            ..body = reqBody;

          final streamed = await client.send(req).timeout(const Duration(seconds: 15));
          if (streamed.statusCode == 200) {
            final lineStream = streamed.stream
                .transform(utf8.decoder)
                .transform(const LineSplitter());
            await for (final line in lineStream.timeout(const Duration(seconds: 20))) {
              if (!line.startsWith('data:')) continue;
              final rawJson = line.substring(5).trim();
              if (rawJson.isEmpty || rawJson == '[DONE]') continue;
              try {
                final chunk = jsonDecode(rawJson) as Map<String, dynamic>;
                final cands = chunk['candidates'] as List<dynamic>? ?? [];
                if (cands.isEmpty) continue;
                final content = cands.first['content'] as Map<String, dynamic>?;
                final parts = content?['parts'] as List<dynamic>? ?? [];
                for (final part in parts) {
                  if (part is! Map) continue;
                  final partMap = Map<String, dynamic>.from(part);
                  if (partMap['text'] != null) {
                    yield (
                      textDelta: partMap['text'].toString(),
                      rawPart: partMap,
                      error: null
                    );
                  } else if (partMap['functionCall'] is Map) {
                    yield (
                      textDelta: null,
                      rawPart: partMap,
                      error: null
                    );
                  } else if (partMap.isNotEmpty) {
                    yield (
                      textDelta: null,
                      rawPart: partMap,
                      error: null
                    );
                  }
                }
              } catch (_) {}
            }
            return;
          }

          final code = streamed.statusCode;
          String errSnippet = '';
          try {
            final errBody = await streamed.stream.bytesToString().timeout(const Duration(seconds: 3));
            errSnippet = errBody.replaceAll(RegExp(r'\s+'), ' ').trim();
            if (errSnippet.length > 160) errSnippet = errSnippet.substring(0, 160);
          } catch (_) {}

          DiagnosticLogService.instance.log(
            'Chat',
            'Gemini $model HTTP $code${errSnippet.isNotEmpty ? ': $errSnippet' : ''}',
          );

          if ((code == 429 || code == 503) && attempt == 0) {
            await Future.delayed(const Duration(milliseconds: 450));
            continue;
          }
          yield (
            textDelta: null,
            rawPart: null,
            error: (kind: 'http_$code', code: code, detail: 'HTTP $code'),
          );
          return;
        } on TimeoutException {
          DiagnosticLogService.instance.log(
            'Chat',
            'Gemini $model timed out (attempt ${attempt + 1})',
          );
          if (attempt == 0) {
            await Future.delayed(const Duration(milliseconds: 350));
            continue;
          }
          yield (
            textDelta: null,
            rawPart: null,
            error: (kind: 'timeout', code: null, detail: 'Timed out'),
          );
          return;
        } on SocketException catch (e) {
          DiagnosticLogService.instance.log(
            'Chat',
            'No internet / socket error: ${e.message}',
          );
          yield (
            textDelta: null,
            rawPart: null,
            error: (kind: 'no_internet', code: null, detail: 'No internet'),
          );
          return;
        } on HandshakeException catch (e) {
          DiagnosticLogService.instance.log(
            'Chat',
            'TLS handshake error: ${e.message}',
          );
          yield (
            textDelta: null,
            rawPart: null,
            error: (kind: 'no_internet', code: null, detail: 'Network/TLS issue'),
          );
          return;
        } catch (e) {
          DiagnosticLogService.instance.log(
            'Chat',
            'Unexpected stream error on $model: ${e.runtimeType}',
          );
          yield (
            textDelta: null,
            rawPart: null,
            error: (kind: 'network', code: null, detail: '${e.runtimeType}'),
          );
          return;
        }
      }
    } finally {
      if (_httpClient == null) client.close();
    }
  }

  /// Handles deterministic everyday requests in <15ms with zero network round-trip.
  Future<AgentResponse?> _tryInstantLocalIntent(String raw) async {
    final low = raw.toLowerCase().trim();

    if (low == 'run briefing' ||
        low == 'morning briefing' ||
        low == 'play briefing' ||
        low == 'daily briefing') {
      if (_briefing != null) {
        final b = await _briefing!.buildTodayBriefing(
          userName: _safeUserName(),
          spokenName: _safeSpokenName(),
        );
        return AgentResponse(reply: b.speechText);
      }
    }

    if (!_email.isConfigured &&
        RegExp(
          r'\b(email|emails|inbox|unread|gmail|mail)\b',
          caseSensitive: false,
        ).hasMatch(low)) {
      return AgentResponse(
        reply:
            "Email isn't connected yet. Connect it anytime to summarize unread mail, search your inbox, or draft and send replies.",
        actionType: 'open_email_setup',
        actionLabel: 'Connect Email',
      );
    }

    if (RegExp(
      r'^(?:list(?: my)? tasks|what are my tasks|what are my tasks or plans(?: today)?|my tasks|show(?: my)? tasks|my routines|what reminders do i have)\??$',
      caseSensitive: false,
    ).hasMatch(low)) {
      final tasks = (await _db.listTasks())
          .where((t) => !t.isCompleted)
          .toList();
      final rems = await _db.listReminders();
      final name = _safeUserName();
      final who = name.isNotEmpty ? ', $name' : '';
      final lines = <String>[
        if (tasks.isEmpty && rems.isEmpty)
          "You're completely clear right now$who — no tasks or reminders queued."
        else ...[
          "Here's what you have lined up$who:",
          '',
          if (tasks.isNotEmpty) ...[
            '**Scheduled**',
            ...tasks.map((t) {
              final state = t.isActive ? '' : ' _(Paused)_';
              final formatted = t.timeOfDay != null
                  ? TimeFormatter.formatHhMm(t.timeOfDay)
                  : (t.scheduleType == 'email_arrival' ? 'On new email' : 'Active');
              return '- **${t.title}** — $formatted$state';
            }),
          ],
          if (rems.isNotEmpty) ...[
            '',
            '**Reminders**',
            ...rems.map((r) =>
                "- ${r['title']} (${TimeFormatter.formatEmbeddedTimes((r['due_date'] ?? 'Today').toString())})"),
          ],
        ],
      ];
      return AgentResponse(reply: lines.join('\n'), toolCalls: ['list_tasks']);
    }

    if (!_email.isConfigured &&
        RegExp(
          r'\b(email|emails|inbox|unread|gmail|mail)\b',
          caseSensitive: false,
        ).hasMatch(low)) {
      return AgentResponse(
        reply:
            "Email isn't connected yet. Connect it anytime to summarize unread mail, search your inbox, or draft and send replies.",
        actionType: 'open_email_setup',
        actionLabel: 'Connect Email',
      );
    }

    if (RegExp(
      r"^(?:today'?s schedule|today'?s plan|what'?s on my calendar(?: today)?|my agenda(?: today)?)\??$",
      caseSensitive: false,
    ).hasMatch(low)) {
      final events = _calendar.isConfigured
          ? await _calendar.getTodayAgenda()
          : <Map<String, dynamic>>[];
      final tasks = (await _db.listTasks(status: 'active'))
          .where((t) => t.triggerType == 'time')
          .toList();

      final name = _safeUserName();
      final lines = <String>[
        name.isNotEmpty ? "Here's today's plan, $name:" : "Here's today's plan:",
      ];
      if (!_calendar.isConfigured) {
        lines.add('\n_Calendar access is off — turn it on in Settings anytime._');
      } else if (events.isEmpty) {
        lines.add('\n**Calendar**: Nothing scheduled today.');
      } else {
        lines.add('\n**Calendar**');
        for (final e in events) {
          final st = TimeFormatter.formatEmbeddedTimes((e['start_time'] ?? '').toString());
          lines.add("- **${e['title']}** ($st)");
        }
      }
      if (tasks.isNotEmpty) {
        lines.add('\n**Reminders & Routines**');
        for (final t in tasks) {
          final formatted = TimeFormatter.formatHhMm(t.timeOfDay ?? '08:30');
          lines.add('- **${t.title}** at $formatted');
        }
      }
      return AgentResponse(reply: lines.join('\n'), toolCalls: ['get_today_agenda']);
    }

    return null;
  }

  Future<AgentResponse?> _tryOfflineTaskParse(String raw) async {
    final low = raw.toLowerCase().trim();
    final hasTaskCue = low.contains('remind me') ||
        low.contains('every weekday') ||
        low.contains('every day') ||
        low.contains('create task');
    if (!hasTaskCue || (!low.contains(' to ') && !low.contains(' at '))) {
      return null;
    }

    int hour = 8;
    int minute = 30;
    final tMatch = RegExp(r'\bat\s+(\d{1,2})(?::(\d{2}))?\s*(am|pm)?\b')
        .firstMatch(low);
    if (tMatch != null) {
      hour = int.parse(tMatch.group(1)!);
      minute = int.tryParse(tMatch.group(2) ?? '0') ?? 0;
      final ampm = tMatch.group(3);
      if (ampm == 'pm' && hour < 12) hour += 12;
      if (ampm == 'am' && hour == 12) hour = 0;
    }
    final hh = hour.toString().padLeft(2, '0');
    final mm = minute.toString().padLeft(2, '0');
    final timeStr = '$hh:$mm';
    final isWeekdays = low.contains('weekday');
    final toMatch =
        RegExp(r'\bto\s+(.+)$', caseSensitive: false).firstMatch(raw.trim());
    var action = toMatch != null ? toMatch.group(1)!.trim() : raw.trim();
    action = action.replaceAll(RegExp(r'\.+$'), '');
    final title = action.isNotEmpty
        ? action[0].toUpperCase() +
            (action.length > 1
                ? action.substring(1, action.length.clamp(0, 60))
                : '')
        : 'Reminder';

    final created = await _db.createTask(
      title: title,
      description: raw.trim(),
      triggerType: 'time',
      scheduleType: isWeekdays ? 'cron' : 'daily',
      timeOfDay: timeStr,
      dayOfWeek: isWeekdays ? 'mon-fri' : null,
      cronExpression: isWeekdays ? '$minute $hour * * 1-5' : '$minute $hour * * *',
      caller: 'GeminiAgentService.offlineParse',
    );
    final all = await _db.listTasks();
    await _notifications?.syncScheduledTasks(
      all,
      voiceService: _voice,
      spokenName: _safeSpokenName(),
    );
    final freq = isWeekdays ? 'every weekday' : 'daily';
    final displayTime = TimeFormatter.formatHhMm(timeStr);
    return AgentResponse(
      reply:
          "Sorted. I've scheduled **${created.title}** $freq at **$displayTime**.",
      toolCalls: ['create_task'],
      tasksModified: true,
    );
  }
}
