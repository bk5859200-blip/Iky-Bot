import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Holds compile-time AI/Voice keys (never shown or edited in UI) and
/// encrypted user-linked email/Google/fallback credentials via Android Keystore.
class SecretStoreService extends ChangeNotifier {
  static const String _buildGeminiKey = String.fromEnvironment('GEMINI_API_KEY');
  static const String _buildGeminiModel = String.fromEnvironment('GEMINI_MODEL');
  static const String _buildElevenLabsKey =
      String.fromEnvironment('ELEVENLABS_API_KEY');
  static const String _buildGmailAddress =
      String.fromEnvironment('GMAIL_ADDRESS');
  static const String _buildGmailAppPassword =
      String.fromEnvironment('GMAIL_APP_PASSWORD');
  static const String _buildCalendarIcalUrl =
      String.fromEnvironment('CALENDAR_ICAL_URL');
  static const String _buildGoogleWebClientId =
      String.fromEnvironment('GOOGLE_WEB_CLIENT_ID');
  static const String _buildGithubRepo =
      String.fromEnvironment('GITHUB_REPO');
  static const String _buildGithubToken =
      String.fromEnvironment('GITHUB_TOKEN');

  static const String kGmailAddress = 'iky_secret_gmail_address';
  static const String kGmailAppPassword = 'iky_secret_gmail_app_password';
  static const String kCalendarIcalUrl = 'iky_secret_calendar_ical_url';
  static const String kGoogleEmail = 'iky_secret_google_email';
  static const String kGoogleAccessToken = 'iky_secret_google_access_token';
  static const String kDiscoveredGeminiModel = 'iky_discovered_gemini_model';
  static const String _prefGoogleEmailBackup = 'iky_connected_google_email';
  static const String _prefAppPasswordEmailBackup = 'iky_connected_app_email';

  static const String defaultGeminiModel = 'gemini-3.1-flash-lite';
  static const String aliceElevenLabsVoiceId = 'Xb7hH8MSUJpSbSDYk0k2';
  static const String defaultElevenLabsVoiceId = aliceElevenLabsVoiceId;

  final FlutterSecureStorage? _storage;
  final Map<String, String> _cache = {};
  bool _loaded = false;

  SecretStoreService({bool skipPlatformInit = false})
      : _storage = skipPlatformInit
            ? null
            : const FlutterSecureStorage(
                aOptions: AndroidOptions(encryptedSharedPreferences: true),
              );

  bool get loaded => _loaded;

  String _getSecure(String storageKey, String buildDefault) {
    final stored = _cache[storageKey];
    if (stored != null && stored.trim().isNotEmpty) {
      return stored.trim();
    }
    return buildDefault.trim();
  }

  /// Build-time only; never stored in SharedPreferences or exposed to UI.
  String get geminiApiKey => _buildGeminiKey.trim();

  String get geminiModel {
    final cached = _cache[kDiscoveredGeminiModel];
    if (cached != null && cached.trim().isNotEmpty) {
      return cached.trim();
    }
    final m = _buildGeminiModel.trim();
    if (m.isEmpty) {
      return defaultGeminiModel;
    }
    return m;
  }

  /// Build-time only; never stored in SharedPreferences or exposed to UI.
  String get elevenlabsApiKey => _buildElevenLabsKey.trim();

  String get defaultVoiceId => defaultElevenLabsVoiceId;

  String get gmailAddress => _getSecure(kGmailAddress, _buildGmailAddress);
  String get gmailAppPassword =>
      _getSecure(kGmailAppPassword, _buildGmailAppPassword)
          .replaceAll(RegExp(r'\s+'), '');
  String get calendarIcalUrl =>
      _getSecure(kCalendarIcalUrl, _buildCalendarIcalUrl);
  String get googleWebClientId => _buildGoogleWebClientId.trim();

  String get googleEmail => _getSecure(kGoogleEmail, '');
  String get googleAccessToken => _getSecure(kGoogleAccessToken, '');

  bool get hasGemini => geminiApiKey.isNotEmpty;
  bool get hasElevenLabs => elevenlabsApiKey.isNotEmpty;
  bool get hasGoogleAuth => googleEmail.isNotEmpty;
  bool get hasGoogleToken =>
      googleEmail.isNotEmpty && googleAccessToken.isNotEmpty;
  bool get hasAppPassword =>
      gmailAddress.isNotEmpty && gmailAppPassword.isNotEmpty;
  bool get hasGmail => hasGoogleAuth || hasAppPassword;
  String get activeEmailAddress =>
      hasGoogleAuth ? googleEmail : gmailAddress;
  String get emailAuthMode => hasGoogleAuth
      ? 'Google Sign-In'
      : (hasAppPassword ? 'App Password' : 'Not connected');
  bool get hasCalendarFallback => calendarIcalUrl.isNotEmpty;
  String get githubRepo => _testGithubRepo ?? _buildGithubRepo.trim();
  String get githubToken => _testGithubToken ?? _buildGithubToken.trim();
  bool get hasGithubUpdater => githubRepo.isNotEmpty && githubToken.isNotEmpty;

  Future<void> initialize() async {
    if (_storage == null) {
      _loaded = true;
      notifyListeners();
      return;
    }
    try {
      const keys = [
        kGmailAddress,
        kGmailAppPassword,
        kCalendarIcalUrl,
        kGoogleEmail,
        kGoogleAccessToken,
        kDiscoveredGeminiModel,
      ];
      for (final k in keys) {
        final v = await _storage!.read(key: k);
        if (v != null && v.trim().isNotEmpty) {
          _cache[k] = v;
        }
      }
    } catch (e) {
      debugPrint('SecretStoreService init warning: ${e.runtimeType}');
    }
    try {
      final prefs = await SharedPreferences.getInstance();
      if ((_cache[kGoogleEmail] ?? '').trim().isEmpty) {
        final backupEmail = prefs.getString(_prefGoogleEmailBackup) ?? '';
        if (backupEmail.trim().isNotEmpty) {
          _cache[kGoogleEmail] = backupEmail.trim();
        }
      }
      if ((_cache[kGmailAddress] ?? '').trim().isEmpty) {
        final backupAppEmail =
            prefs.getString(_prefAppPasswordEmailBackup) ?? '';
        if (backupAppEmail.trim().isNotEmpty) {
          _cache[kGmailAddress] = backupAppEmail.trim();
        }
      }
    } catch (_) {}
    _loaded = true;
    notifyListeners();
  }

  /// Test-only helper to inject temporary keys in memory during unit tests.
  String? _testGeminiOverride;
  String? _testElevenOverride;
  String? _testGithubRepo;
  String? _testGithubToken;
  void setTestOverrides({
    String? geminiKey,
    String? elevenLabsKey,
    String? githubRepo,
    String? githubToken,
  }) {
    _testGeminiOverride = geminiKey;
    _testElevenOverride = elevenLabsKey;
    _testGithubRepo = githubRepo;
    _testGithubToken = githubToken;
  }

  String get effectiveGeminiKey => _testGeminiOverride ?? geminiApiKey;
  String get effectiveElevenKey => _testElevenOverride ?? elevenlabsApiKey;

  Future<void> _writeKey(String key, String? val) async {
    if (val == null) return;
    final clean = val.trim();
    _cache[key] = clean;
    if (_storage != null) {
      if (clean.isEmpty) {
        await _storage!.delete(key: key);
      } else {
        await _storage!.write(key: key, value: clean);
      }
    }
  }

  Future<void> saveDiscoveredGeminiModel(String model) async {
    final clean = model.trim();
    if (clean.isEmpty) return;
    await _writeKey(kDiscoveredGeminiModel, clean);
  }

  Future<void> saveLinkedAccounts({
    String? gmailAddress,
    String? gmailAppPassword,
    String? calendarIcalUrl,
  }) async {
    await _writeKey(kGmailAddress, gmailAddress);
    if (gmailAppPassword != null) {
      await _writeKey(
        kGmailAppPassword,
        gmailAppPassword.replaceAll(RegExp(r'\s+'), ''),
      );
    }
    await _writeKey(kCalendarIcalUrl, calendarIcalUrl);
    if (_storage != null && gmailAddress != null) {
      try {
        final prefs = await SharedPreferences.getInstance();
        if (gmailAddress.trim().isEmpty) {
          await prefs.remove(_prefAppPasswordEmailBackup);
        } else {
          await prefs.setString(
              _prefAppPasswordEmailBackup, gmailAddress.trim());
        }
      } catch (_) {}
    }
    notifyListeners();
  }

  Future<void> saveGoogleAccount({
    required String email,
    required String accessToken,
  }) async {
    await _writeKey(kGoogleEmail, email);
    await _writeKey(kGoogleAccessToken, accessToken);
    if (_storage != null && email.trim().isNotEmpty) {
      try {
        final prefs = await SharedPreferences.getInstance();
        await prefs.setString(_prefGoogleEmailBackup, email.trim());
      } catch (_) {}
    }
    notifyListeners();
  }

  Future<void> clearGoogleAccount() async {
    await _writeKey(kGoogleEmail, '');
    await _writeKey(kGoogleAccessToken, '');
    if (_storage != null) {
      try {
        final prefs = await SharedPreferences.getInstance();
        await prefs.remove(_prefGoogleEmailBackup);
      } catch (_) {}
    }
    notifyListeners();
  }

  Future<void> clearGmail() async {
    await clearGoogleAccount();
    await saveLinkedAccounts(gmailAddress: '', gmailAppPassword: '');
  }
}
