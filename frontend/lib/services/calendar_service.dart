import 'dart:convert';
import 'package:device_calendar/device_calendar.dart';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:intl/intl.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'diagnostic_log_service.dart';
import 'google_auth_service.dart';
import 'secret_store_service.dart';

enum CalendarPermResult { granted, denied, permanentlyDenied, error }

class CalendarEventItem {
  final String id;
  final String title;
  final String startTime;
  final String endTime;
  final String date;
  final List<String> attendees;
  final DateTime sortKey;

  CalendarEventItem({
    required this.id,
    required this.title,
    required this.startTime,
    required this.endTime,
    required this.date,
    required this.attendees,
    required this.sortKey,
  });

  Map<String, dynamic> toJson() => {
        'id': id,
        'title': title,
        'start_time': startTime,
        'end_time': endTime,
        'date': date,
        'attendees': attendees,
      };
}

/// Reads the phone's synced Android calendars via `device_calendar` + `permission_handler`,
/// or via Google Calendar REST API using Google Sign-In (`calendar.readonly`) as a
/// zero-device-permission route, with hidden `.ics` feed fallback if configured.
class CalendarService {
  static const String _prefUseGoogleCal = 'iky_use_google_calendar_rest';

  final SecretStoreService _secrets;
  final GoogleAuthService? _googleAuth;
  final http.Client? _httpClient;
  final DeviceCalendarPlugin? _devicePlugin;
  final bool _skipPlatformInit;

  bool _permissionGranted = false;
  bool _permanentlyDenied = false;
  bool _useGoogleRest = false;
  int _syncedCalendarCount = 0;
  String _lastRouteUsed = 'none';
  CalendarPermResult _lastPermResult = CalendarPermResult.denied;

  CalendarService(
    this._secrets, {
    GoogleAuthService? googleAuth,
    http.Client? httpClient,
    bool skipPlatformInit = false,
  })  : _googleAuth = googleAuth,
        _httpClient = httpClient,
        _skipPlatformInit = skipPlatformInit,
        _devicePlugin =
            (skipPlatformInit || kIsWeb) ? null : DeviceCalendarPlugin();

  bool get hasPermission => _permissionGranted;
  bool get isPermanentlyDenied => _permanentlyDenied;
  bool get useGoogleRest => _useGoogleRest;
  int get syncedCalendarCount => _syncedCalendarCount;
  String get lastRouteUsed => _lastRouteUsed;
  CalendarPermResult get lastPermResult => _lastPermResult;
  bool get isGoogleCalendarReady =>
      _useGoogleRest && _secrets.hasGoogleAuth;
  bool get isConfigured =>
      _permissionGranted || isGoogleCalendarReady || _secrets.hasCalendarFallback;

  Future<void> initialize() async {
    if (_skipPlatformInit) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      _useGoogleRest = prefs.getBool(_prefUseGoogleCal) ?? false;
    } catch (_) {}
    await checkPermission();
  }

  Future<bool> checkPermission() async {
    if (_skipPlatformInit || _devicePlugin == null) return false;
    try {
      final status = await Permission.calendarFullAccess.status;
      _permanentlyDenied = status.isPermanentlyDenied || status.isRestricted;
      var granted = status.isGranted;

      if (!granted) {
        final res = await _devicePlugin!.hasPermissions();
        granted = res.isSuccess && (res.data == true);
      }

      _permissionGranted = granted;
      _lastPermResult = granted
          ? CalendarPermResult.granted
          : (_permanentlyDenied
              ? CalendarPermResult.permanentlyDenied
              : CalendarPermResult.denied);

      if (_permissionGranted) {
        final cals = await _devicePlugin!.retrieveCalendars();
        _syncedCalendarCount = cals.data?.length ?? 0;
      }
      return _permissionGranted;
    } catch (e) {
      DiagnosticLogService.instance.log(
        'Calendar',
        'checkPermission error: ${e.runtimeType}',
      );
      return false;
    }
  }

  Future<CalendarPermResult> requestPermissionWithStatus() async {
    if (_skipPlatformInit || _devicePlugin == null) {
      _lastPermResult = CalendarPermResult.error;
      return CalendarPermResult.error;
    }

    try {
      final sw = Stopwatch()..start();
      var status = await Permission.calendarFullAccess.status;
      if (!status.isGranted) {
        status = await Permission.calendarFullAccess.request();
      }
      sw.stop();

      if (!status.isGranted && !status.isPermanentlyDenied) {
        // Double-check via device_calendar plugin for legacy Android builds
        final devRes = await _devicePlugin!.requestPermissions();
        if (devRes.isSuccess && devRes.data == true) {
          _permissionGranted = true;
          _permanentlyDenied = false;
          _lastPermResult = CalendarPermResult.granted;
          final cals = await _devicePlugin!.retrieveCalendars();
          _syncedCalendarCount = cals.data?.length ?? 0;
          DiagnosticLogService.instance.log(
            'Calendar',
            'Device calendar granted ($_syncedCalendarCount calendars).',
          );
          return CalendarPermResult.granted;
        }
      }

      if (status.isGranted) {
        _permissionGranted = true;
        _permanentlyDenied = false;
        _lastPermResult = CalendarPermResult.granted;
        final cals = await _devicePlugin!.retrieveCalendars();
        _syncedCalendarCount = cals.data?.length ?? 0;
        DiagnosticLogService.instance.log(
          'Calendar',
          'Phone calendar permission granted ($_syncedCalendarCount calendars).',
        );
        return CalendarPermResult.granted;
      }

      // If OS blocked without showing any dialog (<120ms), treat as permanentlyDenied
      if (status.isPermanentlyDenied ||
          status.isRestricted ||
          sw.elapsedMilliseconds < 120) {
        _permissionGranted = false;
        _permanentlyDenied = true;
        _lastPermResult = CalendarPermResult.permanentlyDenied;
        DiagnosticLogService.instance.log(
          'Calendar',
          'Calendar permission blocked/permanently denied (${sw.elapsedMilliseconds}ms).',
        );
        return CalendarPermResult.permanentlyDenied;
      }

      _permissionGranted = false;
      _permanentlyDenied = false;
      _lastPermResult = CalendarPermResult.denied;
      DiagnosticLogService.instance.log('Calendar', 'Calendar permission denied by user.');
      return CalendarPermResult.denied;
    } catch (e) {
      _lastPermResult = CalendarPermResult.error;
      DiagnosticLogService.instance.log(
        'Calendar',
        'requestPermission error: ${e.runtimeType}',
      );
      return CalendarPermResult.error;
    }
  }

  Future<bool> requestPermission() async {
    final res = await requestPermissionWithStatus();
    return res == CalendarPermResult.granted;
  }

  Future<bool> openPhoneAppSettings() async {
    if (_skipPlatformInit || kIsWeb) return false;
    return openAppSettings();
  }

  Future<({bool ok, String message})> enableGoogleCalendarRest() async {
    if (_googleAuth == null) {
      return (
        ok: false,
        message: 'Sign in with Google first under Email setup to use Google Calendar.',
      );
    }
    final ok = await _googleAuth!.requestCalendarScope();
    if (!ok) {
      return (
        ok: false,
        message:
            'Could not enable Google Calendar right now. Make sure you are signed in with Google.',
      );
    }
    _useGoogleRest = true;
    if (!_skipPlatformInit) {
      try {
        final prefs = await SharedPreferences.getInstance();
        await prefs.setBool(_prefUseGoogleCal, true);
      } catch (_) {}
    }
    DiagnosticLogService.instance.log(
      'Calendar',
      'Enabled Google Calendar REST route.',
    );
    return (
      ok: true,
      message: 'Google Calendar connected without phone storage permission!',
    );
  }

  Future<List<Map<String, dynamic>>> getTodayAgenda() async {
    final now = DateTime.now();
    final start = DateTime(now.year, now.month, now.day, 0, 0, 0);
    final end = DateTime(now.year, now.month, now.day, 23, 59, 59);
    return _fetchWindow(start, end);
  }

  Future<List<Map<String, dynamic>>> listUpcomingEvents({
    int daysAhead = 7,
  }) async {
    final now = DateTime.now();
    final end = now.add(Duration(days: daysAhead));
    final items = await _fetchWindow(now, end);
    return items.take(20).toList();
  }

  Future<List<Map<String, dynamic>>> _fetchWindow(
    DateTime start,
    DateTime end,
  ) async {
    if (!_skipPlatformInit && _devicePlugin != null) {
      final hasPerm = await checkPermission();
      if (hasPerm) {
        final events = await _readFromDeviceCalendars(start, end);
        _lastRouteUsed = 'device_calendar';
        DiagnosticLogService.instance.log(
          'Calendar',
          'Read ${events.length} events via device_calendar.',
        );
        return events.map((e) => e.toJson()).toList();
      }
    }

    if (isGoogleCalendarReady) {
      final events = await _readFromGoogleCalendarRest(start, end);
      _lastRouteUsed = 'google_calendar_rest';
      DiagnosticLogService.instance.log(
        'Calendar',
        'Read ${events.length} events via google_calendar_rest.',
      );
      return events.map((e) => e.toJson()).toList();
    }

    if (_secrets.hasCalendarFallback) {
      final raw = await _fetchIcsContent();
      _lastRouteUsed = 'ics';
      return parseIcsEvents(raw, start, end).map((e) => e.toJson()).toList();
    }

    _lastRouteUsed = 'none';
    return [];
  }

  Future<List<CalendarEventItem>> _readFromGoogleCalendarRest(
    DateTime start,
    DateTime end,
  ) async {
    var token = _secrets.googleAccessToken;
    if (token.isEmpty && _googleAuth != null) {
      token = (await _googleAuth!.refreshAccessToken()) ?? '';
    }
    if (token.isEmpty) return [];

    final uri = Uri.https(
      'www.googleapis.com',
      '/calendar/v3/calendars/primary/events',
      {
        'timeMin': start.toUtc().toIso8601String(),
        'timeMax': end.toUtc().toIso8601String(),
        'singleEvents': 'true',
        'orderBy': 'startTime',
        'maxResults': '25',
      },
    );

    final client = _httpClient ?? http.Client();
    try {
      var resp = await client
          .get(uri, headers: {'Authorization': 'Bearer $token'})
          .timeout(const Duration(seconds: 12));

      if (resp.statusCode == 401 && _googleAuth != null) {
        final refreshed = await _googleAuth!.refreshAccessToken();
        if (refreshed != null && refreshed.isNotEmpty) {
          resp = await client
              .get(uri, headers: {'Authorization': 'Bearer $refreshed'})
              .timeout(const Duration(seconds: 12));
        }
      }

      if (resp.statusCode != 200) {
        DiagnosticLogService.instance.log(
          'Calendar',
          'Google Calendar REST HTTP ${resp.statusCode}',
        );
        return [];
      }

      final decoded = jsonDecode(resp.body) as Map<String, dynamic>;
      final items = decoded['items'] as List<dynamic>? ?? [];
      final out = <CalendarEventItem>[];
      for (final raw in items) {
        if (raw is! Map) continue;
        final startMap = raw['start'] as Map<String, dynamic>? ?? {};
        final endMap = raw['end'] as Map<String, dynamic>? ?? {};
        final isAllDay = startMap['date'] != null && startMap['dateTime'] == null;
        final rawStart = (startMap['dateTime'] ?? startMap['date'] ?? '').toString();
        final sDt = DateTime.tryParse(rawStart)?.toLocal();
        if (sDt == null) continue;
        final rawEnd = (endMap['dateTime'] ?? endMap['date'] ?? '').toString();
        final eDt =
            DateTime.tryParse(rawEnd)?.toLocal() ?? sDt.add(const Duration(hours: 1));
        final atts = (raw['attendees'] as List<dynamic>? ?? [])
            .map((a) => ((a['displayName'] ?? a['email'] ?? '')).toString().trim())
            .where((s) => s.isNotEmpty)
            .take(6)
            .toList();

        out.add(CalendarEventItem(
          id: (raw['id'] ?? '${sDt.millisecondsSinceEpoch}').toString(),
          title: ((raw['summary'] ?? 'Untitled Event').toString().trim().isNotEmpty)
              ? raw['summary'].toString().trim()
              : 'Untitled Event',
          startTime: isAllDay ? 'All Day' : DateFormat('h:mm a').format(sDt),
          endTime: isAllDay ? '' : DateFormat('h:mm a').format(eDt),
          date: DateFormat('yyyy-MM-dd').format(sDt),
          attendees: atts,
          sortKey: sDt,
        ));
      }
      out.sort((a, b) => a.sortKey.compareTo(b.sortKey));
      return out;
    } catch (e) {
      DiagnosticLogService.instance.log(
        'Calendar',
        'Google Calendar REST error: ${e.runtimeType}',
      );
      return [];
    } finally {
      if (_httpClient == null) client.close();
    }
  }

  Future<List<CalendarEventItem>> _readFromDeviceCalendars(
    DateTime start,
    DateTime end,
  ) async {
    final calResult = await _devicePlugin!.retrieveCalendars();
    final calendars = calResult.data ?? const <Calendar>[];
    _syncedCalendarCount = calendars.length;

    final out = <CalendarEventItem>[];
    for (final cal in calendars) {
      final calId = cal.id;
      if (calId == null || calId.isEmpty) continue;
      final evRes = await _devicePlugin!.retrieveEvents(
        calId,
        RetrieveEventsParams(startDate: start, endDate: end),
      );
      for (final ev in evRes.data ?? const <Event>[]) {
        final sDt = ev.start?.toLocal();
        if (sDt == null) continue;
        final eDt = ev.end?.toLocal() ?? sDt.add(const Duration(hours: 1));
        final isAllDay = ev.allDay == true;
        out.add(CalendarEventItem(
          id: ev.eventId ?? '${sDt.millisecondsSinceEpoch}',
          title: (ev.title?.trim().isNotEmpty == true)
              ? ev.title!.trim()
              : 'Untitled Event',
          startTime: isAllDay ? 'All Day' : DateFormat('h:mm a').format(sDt),
          endTime: isAllDay ? '' : DateFormat('h:mm a').format(eDt),
          date: DateFormat('yyyy-MM-dd').format(sDt),
          attendees: (ev.attendees ?? const [])
              .map((a) => (a?.name ?? a?.emailAddress ?? '').trim())
              .where((s) => s.isNotEmpty)
              .take(6)
              .toList(),
          sortKey: sDt,
        ));
      }
    }
    out.sort((a, b) => a.sortKey.compareTo(b.sortKey));
    return out;
  }

  Future<String> _fetchIcsContent() async {
    final url = _secrets.calendarIcalUrl;
    if (url.isEmpty) {
      throw StateError('No calendar feed configured.');
    }
    final client = _httpClient ?? http.Client();
    try {
      final resp =
          await client.get(Uri.parse(url)).timeout(const Duration(seconds: 12));
      if (resp.statusCode != 200) {
        throw Exception('HTTP ${resp.statusCode}');
      }
      return resp.body;
    } finally {
      if (_httpClient == null) client.close();
    }
  }

  static List<CalendarEventItem> parseIcsEvents(
    String rawIcs,
    DateTime windowStart,
    DateTime windowEnd,
  ) {
    final unfolded = rawIcs
        .replaceAll('\r\n', '\n')
        .replaceAll('\n ', '')
        .replaceAll('\n\t', '');
    final blocks = unfolded.split('BEGIN:VEVENT');
    final items = <CalendarEventItem>[];

    for (int i = 1; i < blocks.length; i++) {
      final endIdx = blocks[i].indexOf('END:VEVENT');
      final body = endIdx == -1 ? blocks[i] : blocks[i].substring(0, endIdx);
      final lines = body
          .split('\n')
          .map((l) => l.trim())
          .where((l) => l.isNotEmpty);

      String uid = 'evt_$i';
      String summary = 'Untitled Event';
      String? dtStartRaw;
      String? dtEndRaw;
      String? rruleRaw;
      final attendees = <String>[];
      final exdates = <DateTime>{};

      for (final line in lines) {
        final colonIdx = line.indexOf(':');
        if (colonIdx == -1) continue;
        final keyPart = line.substring(0, colonIdx).toUpperCase();
        final valPart = line.substring(colonIdx + 1).trim();
        final propName = keyPart.split(';').first;

        switch (propName) {
          case 'UID':
            uid = valPart;
            break;
          case 'SUMMARY':
            summary = valPart
                .replaceAll(r'\,', ',')
                .replaceAll(r'\;', ';')
                .replaceAll(r'\n', ' ');
            break;
          case 'DTSTART':
            dtStartRaw = valPart;
            break;
          case 'DTEND':
            dtEndRaw = valPart;
            break;
          case 'RRULE':
            rruleRaw = valPart;
            break;
          case 'EXDATE':
            for (final token in valPart.split(',')) {
              final dt = _parseIcsDate(token.trim());
              if (dt != null) {
                exdates.add(DateTime(dt.year, dt.month, dt.day));
              }
            }
            break;
          case 'ATTENDEE':
            final clean = valPart.replaceFirst('mailto:', '').trim();
            if (clean.isNotEmpty) attendees.add(clean);
            break;
        }
      }

      if (dtStartRaw == null) continue;
      final startDt = _parseIcsDate(dtStartRaw);
      if (startDt == null) continue;
      final isAllDay = !dtStartRaw.contains('T');
      final endDt = dtEndRaw != null ? _parseIcsDate(dtEndRaw) : null;
      final duration = (endDt != null && endDt.isAfter(startDt))
          ? endDt.difference(startDt)
          : const Duration(hours: 1);

      if (rruleRaw == null) {
        if (!startDt.isBefore(windowStart) && !startDt.isAfter(windowEnd)) {
          items.add(_toItem(uid, summary, startDt, startDt.add(duration),
              attendees, isAllDay));
        }
      } else {
        for (final occStart in _expandRrule(
          baseStart: startDt,
          rrule: rruleRaw,
          windowStart: windowStart,
          windowEnd: windowEnd,
          exdates: exdates,
        )) {
          items.add(_toItem(uid, summary, occStart, occStart.add(duration),
              attendees, isAllDay));
        }
      }
    }

    items.sort((a, b) => a.sortKey.compareTo(b.sortKey));
    return items;
  }

  static CalendarEventItem _toItem(
    String uid,
    String summary,
    DateTime start,
    DateTime end,
    List<String> attendees,
    bool isAllDay,
  ) {
    return CalendarEventItem(
      id: uid,
      title: summary,
      startTime: isAllDay ? 'All Day' : DateFormat('h:mm a').format(start),
      endTime: isAllDay ? '' : DateFormat('h:mm a').format(end),
      date: DateFormat('yyyy-MM-dd').format(start),
      attendees: attendees,
      sortKey: start,
    );
  }

  static DateTime? _parseIcsDate(String raw) {
    final clean = raw.trim();
    final isUtc = clean.endsWith('Z');
    final core = clean.replaceAll('Z', '');
    if (core.length == 8 && !core.contains('T')) {
      final y = int.tryParse(core.substring(0, 4));
      final m = int.tryParse(core.substring(4, 6));
      final d = int.tryParse(core.substring(6, 8));
      if (y == null || m == null || d == null) return null;
      return DateTime(y, m, d);
    }
    if (core.length >= 15 && core[8] == 'T') {
      final y = int.tryParse(core.substring(0, 4));
      final m = int.tryParse(core.substring(4, 6));
      final d = int.tryParse(core.substring(6, 8));
      final hh = int.tryParse(core.substring(9, 11));
      final mm = int.tryParse(core.substring(11, 13));
      final ss = int.tryParse(core.substring(13, 15));
      if (y == null ||
          m == null ||
          d == null ||
          hh == null ||
          mm == null ||
          ss == null) {
        return null;
      }
      if (isUtc) {
        return DateTime.utc(y, m, d, hh, mm, ss).toLocal();
      }
      return DateTime(y, m, d, hh, mm, ss);
    }
    return null;
  }

  static List<DateTime> _expandRrule({
    required DateTime baseStart,
    required String rrule,
    required DateTime windowStart,
    required DateTime windowEnd,
    required Set<DateTime> exdates,
  }) {
    final params = <String, String>{};
    for (final kv in rrule.split(';')) {
      final parts = kv.split('=');
      if (parts.length == 2) {
        params[parts[0].trim().toUpperCase()] = parts[1].trim().toUpperCase();
      }
    }

    final freq = params['FREQ'];
    final interval = int.tryParse(params['INTERVAL'] ?? '1') ?? 1;
    final until = params['UNTIL'] != null ? _parseIcsDate(params['UNTIL']!) : null;
    final countLimit = int.tryParse(params['COUNT'] ?? '');
    final byDayRaw = params['BYDAY']?.split(',');
    final byDayNums =
        byDayRaw?.map(_icsWeekdayToDart).whereType<int>().toSet();

    final results = <DateTime>[];
    final effectiveEnd = (until != null && until.isBefore(windowEnd))
        ? until
        : windowEnd;

    DateTime cursorDay = DateTime(windowStart.year, windowStart.month, windowStart.day);
    final endDay = DateTime(effectiveEnd.year, effectiveEnd.month, effectiveEnd.day);
    final baseDay = DateTime(baseStart.year, baseStart.month, baseStart.day);
    if (cursorDay.isBefore(baseDay)) cursorDay = baseDay;

    int safety = 0;
    while (!cursorDay.isAfter(endDay) && safety < 400) {
      safety++;
      final dayDiff = cursorDay.difference(baseDay).inDays;
      bool matches = false;

      if (freq == 'DAILY') {
        matches = dayDiff >= 0 && dayDiff % interval == 0;
      } else if (freq == 'WEEKLY') {
        final weekDiff = dayDiff ~/ 7;
        final validWeek = weekDiff % interval == 0;
        final allowedDays = byDayNums ?? {baseStart.weekday};
        matches = validWeek && allowedDays.contains(cursorDay.weekday);
      } else if (freq == 'MONTHLY') {
        final monthsDiff =
            (cursorDay.year - baseStart.year) * 12 + (cursorDay.month - baseStart.month);
        matches = monthsDiff >= 0 &&
            monthsDiff % interval == 0 &&
            cursorDay.day == baseStart.day;
      } else if (freq == 'YEARLY') {
        final yearsDiff = cursorDay.year - baseStart.year;
        matches = yearsDiff >= 0 &&
            yearsDiff % interval == 0 &&
            cursorDay.month == baseStart.month &&
            cursorDay.day == baseStart.day;
      }

      if (matches && !exdates.contains(cursorDay)) {
        final occ = DateTime(
          cursorDay.year,
          cursorDay.month,
          cursorDay.day,
          baseStart.hour,
          baseStart.minute,
          baseStart.second,
        );
        if (!occ.isBefore(windowStart) && !occ.isAfter(effectiveEnd)) {
          results.add(occ);
          if (countLimit != null && results.length >= countLimit) break;
        }
      }
      cursorDay = cursorDay.add(const Duration(days: 1));
    }
    return results;
  }

  static int? _icsWeekdayToDart(String token) {
    final clean = token.replaceAll(RegExp(r'[^A-Z]'), '');
    switch (clean) {
      case 'MO':
        return DateTime.monday;
      case 'TU':
        return DateTime.tuesday;
      case 'WE':
        return DateTime.wednesday;
      case 'TH':
        return DateTime.thursday;
      case 'FR':
        return DateTime.friday;
      case 'SA':
        return DateTime.saturday;
      case 'SU':
        return DateTime.sunday;
      default:
        return null;
    }
  }
}
