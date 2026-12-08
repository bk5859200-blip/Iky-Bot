import 'dart:convert';
import 'dart:io';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_sqlcipher/sqflite.dart';
import 'package:uuid/uuid.dart';
import '../models/chat_message.dart';
import '../models/conversation_summary.dart';
import '../models/scheduled_task.dart';

import 'diagnostic_log_service.dart';
import 'secret_store_service.dart';

class LocalDbService {
  static const String _legacyDbName = 'iky_bot_standalone.db';
  static const String _dbName = 'iky_bot_encrypted.db';
  static const int _dbVersion = 4;
  static const String _flagLegacyPurged = 'legacy_defaults_purged_v2';

  static const List<String> legacyDefaultTaskIds = [
    'task_briefing_daily',
    'task_vip_email',
    'task_hydration',
  ];
  static const List<String> legacyDefaultTaskTitles = [
    'Daily Morning Briefing',
    'VIP Email Monitor',
    'Drink Water & Desk Stretch',
  ];
  static const List<String> legacyDefaultReminderIds = [
    'rem_default_1',
    'rem_default_2',
  ];
  static const List<String> legacyDefaultReminderTitles = [
    'Submit weekly engineering progress update',
    'Review upcoming calendar deadlines',
  ];

  final bool inMemoryOnly;
  final SecretStoreService? _secrets;
  final _uuid = const Uuid();
  Database? _db;

  // In-memory store fallback used for unit/widget tests without platform sqflite
  final List<ScheduledTask> _memTasks = [];
  final List<Map<String, dynamic>> _memReminders = [];
  final List<Map<String, dynamic>> _memConversations = [];
  final List<Map<String, dynamic>> _memMessages = [];
  final Map<String, Map<String, dynamic>> _memMemories = {};
  final Set<String> _memProcessedEmails = {};
  final Map<String, ActionConfirmation> _memPendingActions = {};
  final List<Map<String, dynamic>> _memAuditLogs = [];
  bool _memLegacyPurged = false;
  final List<Map<String, String>> _pendingLegacyAlarmPurge = [];

  LocalDbService({this.inMemoryOnly = false, SecretStoreService? secrets})
      : _secrets = secrets;

  /// Returns and clears any legacy seeded task `{id, title}` removed by the v2
  /// migration so alarms, notifications, and cached voice files can be cleaned up.
  List<Map<String, String>> consumePendingLegacyAlarmPurge() {
    if (_pendingLegacyAlarmPurge.isEmpty) return const [];
    final copy = List<Map<String, String>>.from(_pendingLegacyAlarmPurge);
    _pendingLegacyAlarmPurge.clear();
    return copy;
  }

  Future<String> _resolveDbKey() async {
    final store = _secrets ?? SecretStoreService();
    return store.getOrCreateDatabaseKey();
  }

  Future<Database> _database() async {
    if (_db != null) return _db!;
    final dbDir = await getDatabasesPath();
    final dbPath = p.join(dbDir, _dbName);
    final legacyPath = p.join(dbDir, _legacyDbName);
    final encryptedExisted = await File(dbPath).exists();
    final legacyExists = await File(legacyPath).exists();
    final dbKey = await _resolveDbKey();

    _db = await openDatabase(
      dbPath,
      password: dbKey,
      version: _dbVersion,
      onConfigure: (db) async {
        // Use WAL mode + busy timeout so concurrent reads from background alarm
        // isolates and main isolate never corrupt or lock out saved tasks.
        try {
          await db.rawQuery('PRAGMA journal_mode=WAL;');
          await db.rawQuery('PRAGMA busy_timeout=5000;');
        } catch (_) {}
      },
      onCreate: (db, version) async {
        await db.execute('''
          CREATE TABLE tasks (
            id TEXT PRIMARY KEY,
            title TEXT NOT NULL,
            description TEXT NOT NULL,
            trigger_type TEXT NOT NULL,
            schedule_type TEXT NOT NULL,
            cron_expression TEXT,
            time_of_day TEXT,
            day_of_week TEXT,
            event_type TEXT,
            is_active INTEGER NOT NULL DEFAULT 1,
            is_completed INTEGER NOT NULL DEFAULT 0,
            completed_at TEXT,
            task_type TEXT NOT NULL DEFAULT 'automation',
            last_run TEXT,
            next_run TEXT,
            created_at TEXT NOT NULL
          )
        ''');

        await db.execute('''
          CREATE TABLE task_audit_log (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            task_id TEXT NOT NULL,
            title TEXT,
            action TEXT NOT NULL,
            caller TEXT NOT NULL,
            reason TEXT,
            timestamp TEXT NOT NULL
          )
        ''');

        await db.execute('''
          CREATE TABLE reminders (
            id TEXT PRIMARY KEY,
            title TEXT NOT NULL,
            due_date TEXT,
            is_completed INTEGER NOT NULL DEFAULT 0,
            created_at TEXT NOT NULL
          )
        ''');

        await db.execute('''
          CREATE TABLE conversations (
            id TEXT PRIMARY KEY,
            title TEXT NOT NULL,
            last_message TEXT,
            message_count INTEGER NOT NULL DEFAULT 0,
            created_at TEXT NOT NULL,
            updated_at TEXT NOT NULL
          )
        ''');

        await db.execute('''
          CREATE TABLE messages (
            id TEXT PRIMARY KEY,
            conversation_id TEXT NOT NULL,
            is_user INTEGER NOT NULL,
            content TEXT NOT NULL,
            tool_calls_json TEXT,
            confirmation_json TEXT,
            is_voice INTEGER NOT NULL DEFAULT 0,
            timestamp TEXT NOT NULL
          )
        ''');

        await db.execute('''
          CREATE INDEX idx_messages_conv ON messages (conversation_id, timestamp)
        ''');

        await db.execute('''
          CREATE TABLE memories (
            key TEXT PRIMARY KEY,
            value TEXT NOT NULL,
            category TEXT NOT NULL DEFAULT 'preference',
            updated_at TEXT NOT NULL
          )
        ''');

        await db.execute('''
          CREATE TABLE processed_emails (
            message_id TEXT PRIMARY KEY,
            processed_at TEXT NOT NULL
          )
        ''');

        await db.execute('''
          CREATE TABLE pending_actions (
            action_id TEXT PRIMARY KEY,
            action_type TEXT NOT NULL,
            title TEXT NOT NULL,
            summary TEXT NOT NULL,
            payload_json TEXT NOT NULL,
            is_confirmed INTEGER NOT NULL DEFAULT 0,
            is_cancelled INTEGER NOT NULL DEFAULT 0,
            created_at TEXT NOT NULL
          )
        ''');

        await db.execute('''
          CREATE TABLE meta_flags (
            key TEXT PRIMARY KEY,
            value TEXT NOT NULL
          )
        ''');
        // Fresh v2 installs have zero defaults and are already marked clean.
        await db.insert('meta_flags', {
          'key': _flagLegacyPurged,
          'value': '1',
        });
      },
      onUpgrade: (db, oldVersion, newVersion) async {
        if (oldVersion < 2) {
          await _runLegacyCleanupMigration(db);
        }
        if (oldVersion < 3) {
          await _runV3TaskAuditMigration(db);
        }
        if (oldVersion < 4) {
          await _runV4EmailPrivacyMigration(db);
        }
      },
      onOpen: (db) async {
        // Safety guard: ensure legacy defaults from v1 are cleaned once if missed,
        // and v3/v4 schema is always present without losing tasks.
        await _runLegacyCleanupMigration(db);
        await _runV3TaskAuditMigration(db);
        await _runV4EmailPrivacyMigration(db);
      },
    );

    if (!encryptedExisted && legacyExists) {
      await _migrateUnencryptedLegacyDb(_db!, legacyPath);
    }

    return _db!;
  }

  Future<void> _migrateUnencryptedLegacyDb(Database targetDb, String legacyPath) async {
    Database? legacyDb;
    try {
      legacyDb = await openDatabase(legacyPath, readOnly: true);
      const copyTables = [
        'tasks',
        'task_audit_log',
        'reminders',
        'conversations',
        'messages',
        'memories',
        'pending_actions',
        'meta_flags',
      ];
      for (final tbl in copyTables) {
        try {
          final rows = await legacyDb.query(tbl);
          for (final r in rows) {
            await targetDb.insert(
              tbl,
              r,
              conflictAlgorithm: ConflictAlgorithm.ignore,
            );
          }
        } catch (_) {}
      }
      try {
        final emailRows = await legacyDb.query(
          'processed_emails',
          columns: ['message_id', 'processed_at'],
        );
        for (final r in emailRows) {
          await targetDb.insert(
            'processed_emails',
            r,
            conflictAlgorithm: ConflictAlgorithm.ignore,
          );
        }
      } catch (_) {}
    } catch (_) {
    } finally {
      try {
        await legacyDb?.close();
      } catch (_) {}
      try {
        await deleteDatabase(legacyPath);
      } catch (_) {}
    }
  }

  Future<void> _runV4EmailPrivacyMigration(Database db) async {
    try {
      final cols = await db.rawQuery('PRAGMA table_info(processed_emails)');
      final names = cols.map((c) => (c['name'] ?? '').toString()).toSet();
      if (names.contains('sender') || names.contains('subject')) {
        await db.execute('''
          CREATE TABLE IF NOT EXISTS processed_emails_min (
            message_id TEXT PRIMARY KEY,
            processed_at TEXT NOT NULL
          )
        ''');
        await db.execute('''
          INSERT OR IGNORE INTO processed_emails_min (message_id, processed_at)
          SELECT message_id, processed_at FROM processed_emails
        ''');
        await db.execute('DROP TABLE processed_emails');
        await db.execute('ALTER TABLE processed_emails_min RENAME TO processed_emails');
      }
    } catch (_) {}
  }

  Future<void> wipeAllData() async {
    _memTasks.clear();
    _memReminders.clear();
    _memConversations.clear();
    _memMessages.clear();
    _memMemories.clear();
    _memProcessedEmails.clear();
    _memPendingActions.clear();
    _memAuditLogs.clear();
    _pendingLegacyAlarmPurge.clear();
    _memLegacyPurged = true;

    if (inMemoryOnly) return;
    try {
      await _db?.close();
    } catch (_) {}
    _db = null;
    try {
      final dbDir = await getDatabasesPath();
      for (final name in [_dbName, _legacyDbName]) {
        final full = p.join(dbDir, name);
        await deleteDatabase(full);
        for (final suffix in ['-wal', '-shm']) {
          final f = File('$full$suffix');
          if (await f.exists()) {
            await f.delete();
          }
        }
      }
    } catch (_) {}
  }

  Future<void> _runV3TaskAuditMigration(Database db) async {
    final cols = await db.rawQuery('PRAGMA table_info(tasks)');
    final names = cols.map((c) => (c['name'] ?? '').toString()).toSet();
    if (!names.contains('is_completed')) {
      await db.execute(
        'ALTER TABLE tasks ADD COLUMN is_completed INTEGER NOT NULL DEFAULT 0',
      );
    }
    if (!names.contains('completed_at')) {
      await db.execute('ALTER TABLE tasks ADD COLUMN completed_at TEXT');
    }
    await db.execute('''
      CREATE TABLE IF NOT EXISTS task_audit_log (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        task_id TEXT NOT NULL,
        title TEXT,
        action TEXT NOT NULL,
        caller TEXT NOT NULL,
        reason TEXT,
        timestamp TEXT NOT NULL
      )
    ''');
  }

  /// One-time migration from v1 -> v2: removes ONLY old auto-seeded sample rows
  /// flagged by ID/exact legacy title, and records them for alarm/audio cancellation.
  Future<void> _runLegacyCleanupMigration(Database db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS meta_flags (
        key TEXT PRIMARY KEY,
        value TEXT NOT NULL
      )
    ''');
    final flagRows = await db.query(
      'meta_flags',
      where: 'key = ?',
      whereArgs: [_flagLegacyPurged],
      limit: 1,
    );
    if (flagRows.isNotEmpty && flagRows.first['value'] == '1') {
      return;
    }

    final idPlaceholders = List.filled(legacyDefaultTaskIds.length, '?').join(',');
    final titlePlaceholders = List.filled(legacyDefaultTaskTitles.length, '?').join(',');
    final matchingTasks = await db.query(
      'tasks',
      columns: ['id', 'title'],
      where: 'id IN ($idPlaceholders) OR title IN ($titlePlaceholders)',
      whereArgs: [...legacyDefaultTaskIds, ...legacyDefaultTaskTitles],
    );
    for (final r in matchingTasks) {
      _pendingLegacyAlarmPurge.add({
        'id': (r['id'] ?? '').toString(),
        'title': (r['title'] ?? '').toString(),
      });
    }

    await db.delete(
      'tasks',
      where: 'id IN ($idPlaceholders) OR title IN ($titlePlaceholders)',
      whereArgs: [...legacyDefaultTaskIds, ...legacyDefaultTaskTitles],
    );

    final remIdPlaceholders =
        List.filled(legacyDefaultReminderIds.length, '?').join(',');
    final remTitlePlaceholders =
        List.filled(legacyDefaultReminderTitles.length, '?').join(',');
    await db.delete(
      'reminders',
      where: 'id IN ($remIdPlaceholders) OR title IN ($remTitlePlaceholders)',
      whereArgs: [...legacyDefaultReminderIds, ...legacyDefaultReminderTitles],
    );

    await db.insert(
      'meta_flags',
      {'key': _flagLegacyPurged, 'value': '1'},
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  /// Test helper: removes legacy default rows from memory when simulating a v1 -> v2 upgrade
  /// while preserving user-created tasks.
  void runLegacyPurgeInMemoryForTest({bool force = false}) {
    if (!inMemoryOnly || (_memLegacyPurged && !force)) return;
    _memTasks.removeWhere((t) {
      final isLegacy = legacyDefaultTaskIds.contains(t.id) ||
          legacyDefaultTaskTitles.contains(t.title);
      if (isLegacy) {
        _pendingLegacyAlarmPurge.add({'id': t.id, 'title': t.title});
      }
      return isLegacy;
    });
    _memReminders.removeWhere((r) {
      final id = (r['id'] ?? '').toString();
      final title = (r['title'] ?? '').toString();
      return legacyDefaultReminderIds.contains(id) ||
          legacyDefaultReminderTitles.contains(title);
    });
    _memLegacyPurged = true;
  }

  /// Initializes storage cleanly with ZERO auto-seeded tasks, routines, or reminders.
  Future<void> initialize() async {
    if (inMemoryOnly) {
      runLegacyPurgeInMemoryForTest();
      return;
    }
    await _database();
  }

  /// Kept as an alias so existing callers compile cleanly; never seeds defaults.
  Future<void> initializeAndSeed() => initialize();

  // ------------------------------------------------------------------
  // TASKS CRUD
  // ------------------------------------------------------------------
  ScheduledTask _taskFromRow(Map<String, dynamic> row) {
    return ScheduledTask(
      id: row['id'] as String,
      title: row['title'] as String,
      description: (row['description'] as String?) ?? '',
      triggerType: (row['trigger_type'] as String?) ?? 'time',
      scheduleType: (row['schedule_type'] as String?) ?? 'daily',
      cronExpression: row['cron_expression'] as String?,
      timeOfDay: row['time_of_day'] as String?,
      dayOfWeek: row['day_of_week'] as String?,
      eventType: row['event_type'] as String?,
      isActive: (row['is_active'] as int? ?? 1) == 1,
      isCompleted: (row['is_completed'] as int? ?? 0) == 1,
      completedAt: row['completed_at'] != null
          ? DateTime.tryParse(row['completed_at'] as String)
          : null,
      taskType: (row['task_type'] as String?) ?? 'automation',
      lastRun: row['last_run'] != null ? DateTime.tryParse(row['last_run'] as String) : null,
      nextRun: row['next_run'] != null ? DateTime.tryParse(row['next_run'] as String) : null,
    );
  }

  Future<void> _recordTaskAudit({
    required String taskId,
    required String title,
    required String action,
    required String caller,
    String? reason,
  }) async {
    final nowIso = DateTime.now().toIso8601String();
    DiagnosticLogService.instance.log(
      'TASK_DB',
      '$action "$title" ($taskId) by $caller${reason != null && reason.isNotEmpty ? ' [$reason]' : ''}',
    );
    if (inMemoryOnly) {
      _memAuditLogs.insert(0, {
        'id': _memAuditLogs.length + 1,
        'task_id': taskId,
        'title': title,
        'action': action,
        'caller': caller,
        'reason': reason ?? '',
        'timestamp': nowIso,
      });
      if (_memAuditLogs.length > 200) _memAuditLogs.removeLast();
      return;
    }
    try {
      final db = await _database();
      await db.insert('task_audit_log', {
        'task_id': taskId,
        'title': title,
        'action': action,
        'caller': caller,
        'reason': reason ?? '',
        'timestamp': nowIso,
      });
    } catch (_) {}
  }

  Future<void> recordTaskAuditEvent({
    required String taskId,
    required String title,
    required String action,
    required String caller,
    String? reason,
  }) =>
      _recordTaskAudit(
        taskId: taskId,
        title: title,
        action: action,
        caller: caller,
        reason: reason,
      );

  Future<List<Map<String, dynamic>>> listTaskAuditLogs({int limit = 100}) async {
    await initializeAndSeed();
    if (inMemoryOnly) {
      return List<Map<String, dynamic>>.from(_memAuditLogs.take(limit));
    }
    final db = await _database();
    return db.query(
      'task_audit_log',
      orderBy: 'id DESC',
      limit: limit,
    );
  }

  Future<List<ScheduledTask>> listTasks({String? status}) async {
    await initializeAndSeed();
    if (inMemoryOnly) {
      if (status == 'active') {
        return _memTasks.where((t) => t.isActive && !t.isCompleted).toList();
      }
      if (status == 'paused') {
        return _memTasks.where((t) => !t.isActive && !t.isCompleted).toList();
      }
      if (status == 'completed') {
        return _memTasks.where((t) => t.isCompleted).toList();
      }
      return List.unmodifiable(_memTasks);
    }

    final db = await _database();
    String? where;
    if (status == 'active') where = 'is_active = 1 AND is_completed = 0';
    if (status == 'paused') where = 'is_active = 0 AND is_completed = 0';
    if (status == 'completed') where = 'is_completed = 1';

    final rows = await db.query(
      'tasks',
      where: where,
      orderBy: 'is_completed ASC, created_at DESC',
    );
    return rows.map(_taskFromRow).toList();
  }

  Future<ScheduledTask?> getTask(String taskId) async {
    await initializeAndSeed();
    if (inMemoryOnly) {
      for (final t in _memTasks) {
        if (t.id == taskId) return t;
      }
      return null;
    }
    final db = await _database();
    final rows = await db.query('tasks', where: 'id = ?', whereArgs: [taskId], limit: 1);
    return rows.isEmpty ? null : _taskFromRow(rows.first);
  }

  Future<ScheduledTask> createTask({
    required String title,
    String description = '',
    String triggerType = 'time',
    String scheduleType = 'daily',
    String? timeOfDay = '08:30',
    String? dayOfWeek,
    String? cronExpression,
    String? eventType,
    String taskType = 'automation',
    bool isActive = true,
    String caller = 'user',
    String? reason,
  }) async {
    await initializeAndSeed();
    final id = 'task_${_uuid.v4().substring(0, 8)}';
    final nowIso = DateTime.now().toIso8601String();
    final effectiveTime =
        triggerType == 'time' ? (timeOfDay ?? '08:30') : null;

    if (inMemoryOnly) {
      final created = ScheduledTask(
        id: id,
        title: title,
        description: description,
        triggerType: triggerType,
        scheduleType: scheduleType,
        timeOfDay: effectiveTime,
        dayOfWeek: dayOfWeek,
        cronExpression: cronExpression,
        eventType: eventType,
        taskType: taskType,
        isActive: isActive,
        nextRun: DateTime.now(),
      );
      _memTasks.insert(0, created);
      await _recordTaskAudit(
        taskId: id,
        title: title,
        action: 'create',
        caller: caller,
        reason: reason ?? scheduleType,
      );
      return created;
    }

    final db = await _database();
    final row = {
      'id': id,
      'title': title,
      'description': description,
      'trigger_type': triggerType,
      'schedule_type': scheduleType,
      'cron_expression': cronExpression,
      'time_of_day': effectiveTime,
      'day_of_week': dayOfWeek,
      'event_type': eventType,
      'is_active': isActive ? 1 : 0,
      'is_completed': 0,
      'completed_at': null,
      'task_type': taskType,
      'last_run': null,
      'next_run': nowIso,
      'created_at': nowIso,
    };
    await db.insert('tasks', row);
    await _recordTaskAudit(
      taskId: id,
      title: title,
      action: 'create',
      caller: caller,
      reason: reason ?? scheduleType,
    );
    return _taskFromRow(row);
  }

  Future<ScheduledTask?> updateTask({
    required String taskId,
    String? title,
    String? description,
    String? timeOfDay,
    String? scheduleType,
    String? dayOfWeek,
    String? cronExpression,
    bool? isActive,
    bool? isCompleted,
    DateTime? completedAt,
    String caller = 'user',
    String? reason,
  }) async {
    final existing = await getTask(taskId);
    if (existing == null) return null;

    final updated = existing.copyWith(
      title: title,
      description: description,
      timeOfDay: timeOfDay,
      scheduleType: scheduleType,
      dayOfWeek: dayOfWeek,
      cronExpression: cronExpression,
      isActive: isActive,
      isCompleted: isCompleted,
      completedAt: completedAt,
    );

    if (inMemoryOnly) {
      final idx = _memTasks.indexWhere((t) => t.id == taskId);
      if (idx != -1) _memTasks[idx] = updated;
      await _recordTaskAudit(
        taskId: taskId,
        title: updated.title,
        action: 'update',
        caller: caller,
        reason: reason,
      );
      return updated;
    }

    final db = await _database();
    await db.update(
      'tasks',
      {
        'title': updated.title,
        'description': updated.description,
        'time_of_day': updated.timeOfDay,
        'schedule_type': updated.scheduleType,
        'day_of_week': updated.dayOfWeek,
        'cron_expression': updated.cronExpression,
        'is_active': updated.isActive ? 1 : 0,
        'is_completed': updated.isCompleted ? 1 : 0,
        'completed_at': updated.completedAt?.toIso8601String(),
      },
      where: 'id = ?',
      whereArgs: [taskId],
    );
    await _recordTaskAudit(
      taskId: taskId,
      title: updated.title,
      action: 'update',
      caller: caller,
      reason: reason,
    );
    return updated;
  }

  Future<bool?> toggleTask(String taskId, {String caller = 'user'}) async {
    final existing = await getTask(taskId);
    if (existing == null) return null;
    final next = !existing.isActive;
    await updateTask(
      taskId: taskId,
      isActive: next,
      isCompleted: next ? false : existing.isCompleted,
      caller: caller,
      reason: next ? 'resumed' : 'paused',
    );
    return next;
  }

  Future<void> markTaskRan(String taskId, {String caller = 'scheduler'}) async {
    final existing = await getTask(taskId);
    final now = DateTime.now();
    if (inMemoryOnly) {
      final idx = _memTasks.indexWhere((t) => t.id == taskId);
      if (idx != -1) _memTasks[idx] = _memTasks[idx].copyWith(lastRun: now);
      await _recordTaskAudit(
        taskId: taskId,
        title: existing?.title ?? taskId,
        action: 'run',
        caller: caller,
      );
      return;
    }
    final db = await _database();
    await db.update(
      'tasks',
      {'last_run': now.toIso8601String()},
      where: 'id = ?',
      whereArgs: [taskId],
    );
    await _recordTaskAudit(
      taskId: taskId,
      title: existing?.title ?? taskId,
      action: 'run',
      caller: caller,
    );
  }

  Future<void> markTaskCompleted(
    String taskId, {
    String caller = 'scheduler',
    String? reason,
  }) async {
    final existing = await getTask(taskId);
    if (existing == null) return;
    final now = DateTime.now();
    if (inMemoryOnly) {
      final idx = _memTasks.indexWhere((t) => t.id == taskId);
      if (idx != -1) {
        _memTasks[idx] = _memTasks[idx].copyWith(
          isActive: false,
          isCompleted: true,
          completedAt: now,
          lastRun: now,
        );
      }
      await _recordTaskAudit(
        taskId: taskId,
        title: existing.title,
        action: 'complete',
        caller: caller,
        reason: reason ?? 'Moved to Completed',
      );
      return;
    }
    final db = await _database();
    await db.update(
      'tasks',
      {
        'is_active': 0,
        'is_completed': 1,
        'completed_at': now.toIso8601String(),
        'last_run': now.toIso8601String(),
      },
      where: 'id = ?',
      whereArgs: [taskId],
    );
    await _recordTaskAudit(
      taskId: taskId,
      title: existing.title,
      action: 'complete',
      caller: caller,
      reason: reason ?? 'Moved to Completed',
    );
  }

  Future<bool> deleteTask(
    String taskId, {
    String caller = 'user',
    String? reason,
  }) async {
    final existing = await getTask(taskId);
    if (inMemoryOnly) {
      final before = _memTasks.length;
      _memTasks.removeWhere((t) => t.id == taskId);
      final removed = _memTasks.length < before;
      if (removed) {
        await _recordTaskAudit(
          taskId: taskId,
          title: existing?.title ?? taskId,
          action: 'delete',
          caller: caller,
          reason: reason,
        );
      }
      return removed;
    }
    final db = await _database();
    final count = await db.delete('tasks', where: 'id = ?', whereArgs: [taskId]);
    if (count > 0) {
      await _recordTaskAudit(
        taskId: taskId,
        title: existing?.title ?? taskId,
        action: 'delete',
        caller: caller,
        reason: reason,
      );
    }
    return count > 0;
  }

  // ------------------------------------------------------------------
  // REMINDERS CRUD
  // ------------------------------------------------------------------
  Future<List<Map<String, dynamic>>> listReminders({bool includeCompleted = false}) async {
    await initializeAndSeed();
    if (inMemoryOnly) {
      return _memReminders
          .where((r) => includeCompleted || r['is_completed'] != true)
          .map((r) => Map<String, dynamic>.from(r))
          .toList();
    }
    final db = await _database();
    final rows = await db.query(
      'reminders',
      where: includeCompleted ? null : 'is_completed = 0',
      orderBy: 'created_at DESC',
    );
    return rows
        .map((r) => {
              'id': r['id'],
              'title': r['title'],
              'due_date': r['due_date'] ?? 'Upcoming',
              'is_completed': (r['is_completed'] as int? ?? 0) == 1,
              'created_at': r['created_at'],
            })
        .toList();
  }

  Future<Map<String, dynamic>> createReminder({
    required String title,
    String? dueDate,
  }) async {
    await initializeAndSeed();
    final id = 'rem_${_uuid.v4().substring(0, 8)}';
    final nowIso = DateTime.now().toIso8601String();
    final due = dueDate?.trim().isNotEmpty == true ? dueDate!.trim() : 'Today';

    if (inMemoryOnly) {
      final item = {
        'id': id,
        'title': title,
        'due_date': due,
        'is_completed': false,
        'created_at': nowIso,
      };
      _memReminders.insert(0, item);
      return {'status': 'created', 'reminder': item};
    }

    final db = await _database();
    await db.insert('reminders', {
      'id': id,
      'title': title,
      'due_date': due,
      'is_completed': 0,
      'created_at': nowIso,
    });
    return {
      'status': 'created',
      'reminder': {
        'id': id,
        'title': title,
        'due_date': due,
        'is_completed': false,
        'created_at': nowIso,
      },
    };
  }

  Future<bool> deleteReminder(String reminderId) async {
    if (inMemoryOnly) {
      final before = _memReminders.length;
      _memReminders.removeWhere((r) => r['id'] == reminderId);
      return _memReminders.length < before;
    }
    final db = await _database();
    final count = await db.delete('reminders', where: 'id = ?', whereArgs: [reminderId]);
    return count > 0;
  }

  // ------------------------------------------------------------------
  // CONVERSATIONS & MESSAGES
  // ------------------------------------------------------------------
  Future<List<ConversationSummary>> listConversations() async {
    await initializeAndSeed();
    if (inMemoryOnly) {
      return _memConversations
          .map((c) => ConversationSummary(
                id: c['id'] as String,
                title: c['title'] as String,
                lastMessage: c['last_message'] as String?,
                messageCount: c['message_count'] as int? ?? 0,
                createdAt: DateTime.parse(c['created_at'] as String),
                updatedAt: DateTime.parse(c['updated_at'] as String),
              ))
          .toList();
    }
    final db = await _database();
    final rows = await db.query('conversations', orderBy: 'updated_at DESC');
    return rows
        .map((r) => ConversationSummary(
              id: r['id'] as String,
              title: (r['title'] as String?) ?? 'New Chat',
              lastMessage: r['last_message'] as String?,
              messageCount: (r['message_count'] as int?) ?? 0,
              createdAt: DateTime.tryParse((r['created_at'] as String?) ?? '') ??
                  DateTime.now(),
              updatedAt: DateTime.tryParse((r['updated_at'] as String?) ?? '') ??
                  DateTime.now(),
            ))
        .toList();
  }

  Future<ConversationSummary> createConversation({String title = 'New Chat'}) async {
    await initializeAndSeed();
    final id = 'conv_${_uuid.v4().substring(0, 10)}';
    final now = DateTime.now();
    final nowIso = now.toIso8601String();

    if (inMemoryOnly) {
      _memConversations.insert(0, {
        'id': id,
        'title': title,
        'last_message': null,
        'message_count': 0,
        'created_at': nowIso,
        'updated_at': nowIso,
      });
      return ConversationSummary(
        id: id,
        title: title,
        messageCount: 0,
        createdAt: now,
        updatedAt: now,
      );
    }

    final db = await _database();
    await db.insert('conversations', {
      'id': id,
      'title': title,
      'last_message': null,
      'message_count': 0,
      'created_at': nowIso,
      'updated_at': nowIso,
    });
    return ConversationSummary(
      id: id,
      title: title,
      messageCount: 0,
      createdAt: now,
      updatedAt: now,
    );
  }

  Future<String> ensureConversation(String? conversationId, {String title = 'New Chat'}) async {
    if (conversationId != null && conversationId.isNotEmpty) {
      if (inMemoryOnly) {
        if (_memConversations.any((c) => c['id'] == conversationId)) {
          return conversationId;
        }
      } else {
        final db = await _database();
        final rows = await db.query(
          'conversations',
          columns: ['id'],
          where: 'id = ?',
          whereArgs: [conversationId],
          limit: 1,
        );
        if (rows.isNotEmpty) return conversationId;
      }
    }
    final created = await createConversation(title: title);
    return created.id;
  }

  Future<List<ChatMessage>> getConversationMessages(String conversationId) async {
    await initializeAndSeed();
    if (inMemoryOnly) {
      return _memMessages
          .where((m) => m['conversation_id'] == conversationId)
          .map(_messageFromRow)
          .toList();
    }
    final db = await _database();
    final rows = await db.query(
      'messages',
      where: 'conversation_id = ?',
      whereArgs: [conversationId],
      orderBy: 'timestamp ASC',
    );
    return rows.map(_messageFromRow).toList();
  }

  ChatMessage _messageFromRow(Map<String, dynamic> r) {
    final toolJson = r['tool_calls_json'] as String?;
    final confJson = r['confirmation_json'] as String?;
    return ChatMessage(
      id: r['id'] as String,
      text: r['content'] as String,
      isUser: (r['is_user'] as int? ?? 0) == 1,
      isVoice: (r['is_voice'] as int? ?? 0) == 1,
      timestamp:
          DateTime.tryParse((r['timestamp'] as String?) ?? '') ?? DateTime.now(),
      toolCalls: toolJson != null && toolJson.isNotEmpty
          ? List<String>.from(jsonDecode(toolJson) as List)
          : null,
      confirmation: confJson != null && confJson.isNotEmpty
          ? ActionConfirmation.fromJson(
              Map<String, dynamic>.from(jsonDecode(confJson) as Map),
            )
          : null,
    );
  }

  Future<void> addMessage({
    required String conversationId,
    required ChatMessage message,
  }) async {
    await initializeAndSeed();
    final nowIso = message.timestamp.toIso8601String();
    final toolJson =
        message.toolCalls != null ? jsonEncode(message.toolCalls) : null;
    final confJson =
        message.confirmation != null ? jsonEncode(message.confirmation!.toJson()) : null;

    if (inMemoryOnly) {
      _memMessages.add({
        'id': message.id,
        'conversation_id': conversationId,
        'is_user': message.isUser ? 1 : 0,
        'content': message.text,
        'tool_calls_json': toolJson,
        'confirmation_json': confJson,
        'is_voice': message.isVoice ? 1 : 0,
        'timestamp': nowIso,
      });
      final idx = _memConversations.indexWhere((c) => c['id'] == conversationId);
      if (idx != -1) {
        final c = _memConversations[idx];
        final prevCount = (c['message_count'] as int? ?? 0);
        c['last_message'] = message.text;
        c['message_count'] = prevCount + 1;
        c['updated_at'] = nowIso;
        if (message.isUser && prevCount == 0 && (c['title'] == 'New Chat')) {
          c['title'] = message.text.length > 36
              ? '${message.text.substring(0, 36)}...'
              : message.text;
        }
      }
      return;
    }

    final db = await _database();
    await db.insert(
      'messages',
      {
        'id': message.id,
        'conversation_id': conversationId,
        'is_user': message.isUser ? 1 : 0,
        'content': message.text,
        'tool_calls_json': toolJson,
        'confirmation_json': confJson,
        'is_voice': message.isVoice ? 1 : 0,
        'timestamp': nowIso,
      },
      conflictAlgorithm: ConflictAlgorithm.replace,
    );

    final convRows = await db.query(
      'conversations',
      where: 'id = ?',
      whereArgs: [conversationId],
      limit: 1,
    );
    if (convRows.isNotEmpty) {
      final conv = convRows.first;
      final prevCount = (conv['message_count'] as int?) ?? 0;
      String nextTitle = (conv['title'] as String?) ?? 'New Chat';
      if (message.isUser && prevCount == 0 && nextTitle == 'New Chat') {
        nextTitle = message.text.length > 36
            ? '${message.text.substring(0, 36)}...'
            : message.text;
      }
      await db.update(
        'conversations',
        {
          'title': nextTitle,
          'last_message': message.text,
          'message_count': prevCount + 1,
          'updated_at': nowIso,
        },
        where: 'id = ?',
        whereArgs: [conversationId],
      );
    }
  }

  /// Appends a system/assistant message (such as a fired reminder record) into
  /// the active conversation so it appears directly in Chat when opened.
  Future<String> appendSystemChatMessage({
    required String text,
    String? preferredConversationId,
  }) async {
    await initializeAndSeed();
    String? convId = preferredConversationId;
    if ((convId == null || convId.isEmpty) && !inMemoryOnly) {
      try {
        final prefs = await SharedPreferences.getInstance();
        convId = prefs.getString('iky_active_conversation_id');
      } catch (_) {}
    }
    if ((convId == null || convId.isEmpty)) {
      final existing = await listConversations();
      if (existing.isNotEmpty) {
        convId = existing.first.id;
      }
    }
    final ensuredId = await ensureConversation(convId);
    if (!inMemoryOnly) {
      try {
        final prefs = await SharedPreferences.getInstance();
        await prefs.setString('iky_active_conversation_id', ensuredId);
      } catch (_) {}
    }
    final msg = ChatMessage(
      id: 'rem_msg_${_uuid.v4().substring(0, 10)}',
      text: text,
      isUser: false,
      timestamp: DateTime.now(),
    );
    await addMessage(conversationId: ensuredId, message: msg);
    return ensuredId;
  }

  Future<void> updateMessageConfirmation(
      String messageId, ActionConfirmation confirmation) async {
    final confJson = jsonEncode(confirmation.toJson());
    if (inMemoryOnly) {
      final idx = _memMessages.indexWhere((m) => m['id'] == messageId);
      if (idx != -1) _memMessages[idx]['confirmation_json'] = confJson;
      return;
    }
    final db = await _database();
    await db.update(
      'messages',
      {'confirmation_json': confJson},
      where: 'id = ?',
      whereArgs: [messageId],
    );
  }

  Future<bool> deleteConversation(String conversationId) async {
    if (inMemoryOnly) {
      _memMessages.removeWhere((m) => m['conversation_id'] == conversationId);
      final before = _memConversations.length;
      _memConversations.removeWhere((c) => c['id'] == conversationId);
      return _memConversations.length < before;
    }
    final db = await _database();
    await db.delete('messages', where: 'conversation_id = ?', whereArgs: [conversationId]);
    final deleted =
        await db.delete('conversations', where: 'id = ?', whereArgs: [conversationId]);
    return deleted > 0;
  }

  // ------------------------------------------------------------------
  // USER MEMORIES / PREFERENCES
  // ------------------------------------------------------------------
  Future<Map<String, dynamic>> setMemory(
    String key,
    String value, {
    String category = 'preference',
  }) async {
    await initializeAndSeed();
    final cleanKey = key.trim().toLowerCase().replaceAll(' ', '_');
    final cleanVal = value.trim();
    if (cleanKey.isEmpty || cleanVal.isEmpty) {
      return {'status': 'error', 'message': 'Key and value are required.'};
    }
    final nowIso = DateTime.now().toIso8601String();
    final row = {
      'key': cleanKey,
      'value': cleanVal,
      'category': category.trim().isEmpty ? 'preference' : category.trim(),
      'updated_at': nowIso,
    };

    if (inMemoryOnly) {
      _memMemories[cleanKey] = row;
      return {'status': 'saved', ...row};
    }

    final db = await _database();
    await db.insert('memories', row, conflictAlgorithm: ConflictAlgorithm.replace);
    return {'status': 'saved', ...row};
  }

  Future<List<Map<String, dynamic>>> getAllMemories() async {
    await initializeAndSeed();
    if (inMemoryOnly) {
      return _memMemories.values.map((m) => Map<String, dynamic>.from(m)).toList();
    }
    final db = await _database();
    final rows = await db.query('memories', orderBy: 'updated_at DESC');
    return rows.map((r) => Map<String, dynamic>.from(r)).toList();
  }

  Future<bool> deleteMemory(String key) async {
    final cleanKey = key.trim().toLowerCase().replaceAll(' ', '_');
    if (inMemoryOnly) {
      return _memMemories.remove(cleanKey) != null;
    }
    final db = await _database();
    final count = await db.delete('memories', where: 'key = ?', whereArgs: [cleanKey]);
    return count > 0;
  }

  Future<String> formatMemoriesForPrompt() async {
    final mems = await getAllMemories();
    if (mems.isEmpty) return '';
    final lines = ['USER PERSISTENT PREFERENCES & MEMORY (from local SQLite):'];
    for (final m in mems.take(25)) {
      lines.add('- ${m['key']} (${m['category']}): ${m['value']}');
    }
    return lines.join('\n');
  }

  // ------------------------------------------------------------------
  // PROCESSED EMAIL IDS (DEDUPLICATION)
  // ------------------------------------------------------------------
  Future<bool> isEmailProcessed(String messageId) async {
    if (messageId.isEmpty) return true;
    if (inMemoryOnly) return _memProcessedEmails.contains(messageId);
    final db = await _database();
    final rows = await db.query(
      'processed_emails',
      columns: ['message_id'],
      where: 'message_id = ?',
      whereArgs: [messageId],
      limit: 1,
    );
    return rows.isNotEmpty;
  }

  Future<void> markEmailProcessed(
    String messageId, {
    String sender = '',
    String subject = '',
  }) async {
    if (messageId.isEmpty) return;
    if (inMemoryOnly) {
      _memProcessedEmails.add(messageId);
      return;
    }
    final db = await _database();
    await db.insert(
      'processed_emails',
      {
        'message_id': messageId,
        'processed_at': DateTime.now().toIso8601String(),
      },
      conflictAlgorithm: ConflictAlgorithm.ignore,
    );
  }

  // ------------------------------------------------------------------
  // PENDING SAFETY ACTIONS
  // ------------------------------------------------------------------
  Future<ActionConfirmation> createPendingAction({
    required String actionType,
    required String title,
    required String summary,
    required Map<String, dynamic> payload,
  }) async {
    await initializeAndSeed();
    final actionId = 'act_${_uuid.v4().substring(0, 10)}';
    final conf = ActionConfirmation(
      actionId: actionId,
      actionType: actionType,
      title: title,
      summary: summary,
      payload: payload,
    );
    if (inMemoryOnly) {
      _memPendingActions[actionId] = conf;
      return conf;
    }
    final db = await _database();
    await db.insert('pending_actions', {
      'action_id': actionId,
      'action_type': actionType,
      'title': title,
      'summary': summary,
      'payload_json': jsonEncode(payload),
      'is_confirmed': 0,
      'is_cancelled': 0,
      'created_at': DateTime.now().toIso8601String(),
    });
    return conf;
  }

  Future<ActionConfirmation?> getPendingAction(String actionId) async {
    if (inMemoryOnly) return _memPendingActions[actionId];
    final db = await _database();
    final rows = await db.query(
      'pending_actions',
      where: 'action_id = ?',
      whereArgs: [actionId],
      limit: 1,
    );
    if (rows.isEmpty) return null;
    final r = rows.first;
    return ActionConfirmation(
      actionId: r['action_id'] as String,
      actionType: r['action_type'] as String,
      title: r['title'] as String,
      summary: r['summary'] as String,
      payload: Map<String, dynamic>.from(
        jsonDecode(r['payload_json'] as String) as Map,
      ),
      isConfirmed: (r['is_confirmed'] as int? ?? 0) == 1,
      isCancelled: (r['is_cancelled'] as int? ?? 0) == 1,
    );
  }

  Future<void> markPendingActionResolved(String actionId, bool confirmed) async {
    if (inMemoryOnly) {
      final existing = _memPendingActions[actionId];
      if (existing != null) {
        if (confirmed) existing.isConfirmed = true;
        if (!confirmed) existing.isCancelled = true;
      }
      return;
    }
    final db = await _database();
    await db.update(
      'pending_actions',
      {
        'is_confirmed': confirmed ? 1 : 0,
        'is_cancelled': confirmed ? 0 : 1,
      },
      where: 'action_id = ?',
      whereArgs: [actionId],
    );
  }
}
