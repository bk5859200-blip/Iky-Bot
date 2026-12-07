import 'package:flutter/foundation.dart';
import 'package:intl/intl.dart';
import 'package:shared_preferences/shared_preferences.dart';

class DiagnosticEntry {
  final DateTime timestamp;
  final String category;
  final String message;

  DiagnosticEntry({
    required this.timestamp,
    required this.category,
    required this.message,
  });

  String get formatted {
    final ts = DateFormat('MM-dd HH:mm:ss').format(timestamp.toLocal());
    return '[$ts] [$category] $message';
  }
}

/// Hidden in-app diagnostic ring-buffer (secrets/keys are never recorded).
/// Reachable only via 7 taps on the version label inside Settings -> About.
class DiagnosticLogService extends ChangeNotifier {
  static final DiagnosticLogService instance = DiagnosticLogService._internal();
  static const String _prefKey = 'iky_hidden_diag_logs_v2';
  static const int _maxEntries = 100;

  final List<DiagnosticEntry> _entries = [];
  bool _loaded = false;

  DiagnosticLogService._internal();

  List<DiagnosticEntry> get entries => List.unmodifiable(_entries.reversed);

  Future<void> initialize() async {
    if (_loaded) return;
    _loaded = true;
    try {
      final prefs = await SharedPreferences.getInstance();
      final lines = prefs.getStringList(_prefKey) ?? const <String>[];
      for (final line in lines) {
        final sep1 = line.indexOf('|');
        final sep2 = sep1 >= 0 ? line.indexOf('|', sep1 + 1) : -1;
        if (sep1 > 0 && sep2 > sep1) {
          final dt = DateTime.tryParse(line.substring(0, sep1)) ?? DateTime.now();
          final cat = line.substring(sep1 + 1, sep2);
          final msg = line.substring(sep2 + 1);
          _entries.add(DiagnosticEntry(timestamp: dt, category: cat, message: msg));
        }
      }
    } catch (_) {}
  }

  void log(String category, String message) {
    final safeMsg = _redactSecrets(message);
    final entry = DiagnosticEntry(
      timestamp: DateTime.now(),
      category: category,
      message: safeMsg,
    );
    _entries.add(entry);
    if (_entries.length > _maxEntries) {
      _entries.removeRange(0, _entries.length - _maxEntries);
    }
    notifyListeners();
    _persistAsync();
  }

  Future<void> clear() async {
    _entries.clear();
    notifyListeners();
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove(_prefKey);
    } catch (_) {}
  }

  void _persistAsync() {
    Future(() async {
      try {
        final prefs = await SharedPreferences.getInstance();
        final encoded = _entries
            .map((e) => '${e.timestamp.toIso8601String()}|${e.category}|${e.message}')
            .toList();
        await prefs.setStringList(_prefKey, encoded);
      } catch (_) {}
    });
  }

  static String _redactSecrets(String raw) {
    var out = raw;
    out = out.replaceAll(RegExp(r'AIza[0-9A-Za-z\-_]{20,}'), '[REDACTED_KEY]');
    out = out.replaceAll(RegExp(r'sk_[0-9A-Za-z]{16,}'), '[REDACTED_KEY]');
    out = out.replaceAll(RegExp(r'ya29\.[0-9A-Za-z\-_\.]+'), '[REDACTED_TOKEN]');
    out = out.replaceAll(RegExp(r'ghp_[0-9A-Za-z]{16,}'), '[REDACTED_GH]');
    out = out.replaceAll(RegExp(r'github_pat_[0-9A-Za-z_]{16,}'), '[REDACTED_GH]');
    return out;
  }
}
