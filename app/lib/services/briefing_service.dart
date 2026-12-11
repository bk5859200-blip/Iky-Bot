import 'package:intl/intl.dart';
import '../models/briefing.dart';
import '../utils/time_formatter.dart';
import 'calendar_service.dart';
import 'email_service.dart';
import 'local_db_service.dart';

class BriefingService {
  final LocalDbService _db;
  final EmailService _email;
  final CalendarService _calendar;

  BriefingService(this._db, this._email, this._calendar);

  Future<MorningBriefing> buildTodayBriefing({
    String userName = '',
    String? spokenName,
  }) async {
    final display = userName.trim();
    final spoken =
        (spokenName != null && spokenName.trim().isNotEmpty)
            ? spokenName.trim()
            : display;

    List<Map<String, dynamic>> unread = [];
    List<Map<String, dynamic>> agenda = [];
    final reminders = await _db.listReminders();
    final todayTodos = (await _db.listTodos(done: false))
        .where((t) => t.isDueTodayOrOverdue())
        .toList();

    if (_email.isConfigured) {
      try {
        unread = await _email.readUnreadEmails(maxResults: 5);
      } catch (_) {}
    }

    if (_calendar.isConfigured) {
      try {
        agenda = await _calendar.getTodayAgenda();
      } catch (_) {}
    }

    final items = <BriefingItem>[];
    for (final evt in agenda.take(3)) {
      items.add(BriefingItem(
        title: (evt['title'] ?? 'Event').toString(),
        time: TimeFormatter.formatEmbeddedTimes((evt['start_time'] ?? '').toString()),
        category: 'calendar',
      ));
    }
    for (final mail in unread.take(2)) {
      items.add(BriefingItem(
        title: "Email: ${mail['subject']} from ${mail['sender']}",
        time: (mail['date'] ?? '').toString(),
        category: 'email',
      ));
    }
    for (final rem in reminders.take(2)) {
      items.add(BriefingItem(
        title: (rem['title'] ?? 'Reminder').toString(),
        time: TimeFormatter.formatEmbeddedTimes((rem['due_date'] ?? 'Today').toString()),
        category: 'reminder',
      ));
    }
    for (final todo in todayTodos.take(3)) {
      items.add(BriefingItem(
        title: todo.title,
        time: todo.dueTime != null
            ? TimeFormatter.formatHhMm(todo.dueTime)
            : 'Today',
        category: 'todo',
      ));
    }

    final hour = DateTime.now().hour;
    final partOfDay =
        hour < 12 ? 'morning' : (hour < 17 ? 'afternoon' : 'evening');
    final intro = spoken.isNotEmpty
        ? 'Good $partOfDay, $spoken. Here is your rundown.'
        : 'Good $partOfDay. Here is your rundown.';
    final parts = [intro];

    if (!_email.isConfigured) {
      parts.add('Your inbox is not linked yet.');
    } else if (unread.isNotEmpty) {
      parts.add(
        "You have ${unread.length} unread ${unread.length == 1 ? 'email' : 'emails'}, topped by ${unread.first['subject']}.",
      );
    } else {
      parts.add('Your inbox is completely clear.');
    }

    if (!_calendar.isConfigured) {
      parts.add('Calendar access is not turned on yet.');
    } else if (agenda.isNotEmpty) {
      final firstTime = TimeFormatter.formatEmbeddedTimes(
        (agenda.first['start_time'] ?? '').toString(),
      );
      parts.add(
        "You have ${agenda.length} ${agenda.length == 1 ? 'event' : 'events'} today, starting with ${agenda.first['title']} at $firstTime.",
      );
    } else {
      parts.add('Your calendar is clear for today.');
    }

    if (todayTodos.isNotEmpty) {
      parts.add(
        "On your to-do list today: ${todayTodos.take(2).map((t) => t.title).join(' and ')}.",
      );
    } else if (reminders.isNotEmpty) {
      parts.add("Also keep in mind: ${reminders.first['title']}.");
    }

    parts.add('Over to you.');

    return MorningBriefing(
      greeting: display.isNotEmpty ? 'Hello, $display!' : 'Hello!',
      dateText: DateFormat('EEEE, MMMM d').format(DateTime.now()),
      unreadEmailsCount: unread.length,
      scheduleItemsCount: agenda.length,
      remindersCount: reminders.length + todayTodos.length,
      speechText: parts.join(' '),
      items: items,
    );
  }
}
