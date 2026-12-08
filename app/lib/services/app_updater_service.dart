import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:device_info_plus/device_info_plus.dart';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:package_info_plus/package_info_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart';

enum UpdateCheckStatus {
  idle,
  checking,
  upToDate,
  updateAvailable,
  aheadOfLatest,
  noReleases,
  offline,
  rateLimited,
  unknown,
}

class ReleaseAsset {
  final String name;
  final String downloadUrl;
  final int sizeBytes;

  const ReleaseAsset({
    required this.name,
    required this.downloadUrl,
    this.sizeBytes = 0,
  });

  factory ReleaseAsset.fromJson(Map<String, dynamic> json) {
    return ReleaseAsset(
      name: (json['name'] ?? '').toString(),
      downloadUrl: (json['browser_download_url'] ?? '').toString(),
      sizeBytes: (json['size'] as num?)?.toInt() ?? 0,
    );
  }
}

class ReleaseInfo {
  final String tagName;
  final String version;
  final String releaseNotes;
  final String htmlUrl;
  final List<ReleaseAsset> assets;

  const ReleaseInfo({
    required this.tagName,
    required this.version,
    required this.releaseNotes,
    required this.htmlUrl,
    this.assets = const [],
  });

  factory ReleaseInfo.fromGitHubJson(Map<String, dynamic> json) {
    final rawTag = (json['tag_name'] ?? '').toString().trim();
    final normVer = AppUpdaterService.normalizeVersion(rawTag);
    final rawNotes = (json['body'] ?? '').toString();
    final htmlUrl = (json['html_url'] ?? AppUpdaterService.releasesPageUrl)
        .toString()
        .trim();
    final rawAssets = (json['assets'] as List<dynamic>? ?? []);
    final assets = rawAssets
        .whereType<Map>()
        .map((a) => ReleaseAsset.fromJson(Map<String, dynamic>.from(a)))
        .where((a) => a.name.isNotEmpty && a.downloadUrl.isNotEmpty)
        .toList();
    return ReleaseInfo(
      tagName: rawTag,
      version: normVer,
      releaseNotes: AppUpdaterService.plainTextSummary(rawNotes),
      htmlUrl: htmlUrl.isNotEmpty ? htmlUrl : AppUpdaterService.releasesPageUrl,
      assets: assets,
    );
  }
}

/// Token-free GitHub Releases updater against `bk5859200-blip/Iky-Bot`.
/// Caches responses for 6 hours, checks silently at most once per 24 hours on
/// launch, selects the matching ABI APK, and launches downloads in the browser.
class AppUpdaterService extends ChangeNotifier {
  static const String githubRepo = 'bk5859200-blip/Iky-Bot';
  static const String latestReleaseApiUrl =
      'https://api.github.com/repos/$githubRepo/releases/latest';
  static const String releasesPageUrl =
      'https://github.com/$githubRepo/releases/latest';

  static const Duration cacheTtl = Duration(hours: 6);
  static const Duration autoCheckInterval = Duration(hours: 24);

  static const String _prefCacheJson = 'iky_updater_cached_json';
  static const String _prefCacheStatus = 'iky_updater_cached_status';
  static const String _prefCacheAtMs = 'iky_updater_cached_at_ms';
  static const String _prefAutoCheckedAtMs = 'iky_updater_auto_checked_at_ms';
  static const String _prefDismissedVersion = 'iky_updater_dismissed_version';

  static const String downloadInstallHint =
      'When the download finishes, open it and tap Install. Android may ask you to allow installs from your browser.';

  final bool _skipPlatformInit;
  final String? _versionOverride;
  final http.Client? _httpClient;
  final Future<bool> Function(Uri uri)? _launchUrlOverride;
  final List<String>? _supportedAbisOverride;
  final DateTime Function() _now;

  String _currentVersion = '2.0.4';
  String _buildNumber = '205';
  UpdateCheckStatus _status = UpdateCheckStatus.idle;
  ReleaseInfo? _latestRelease;
  String? _dismissedVersion;
  String? _cachedChecksumText;
  String? _downloadHint;

  AppUpdaterService({
    bool skipPlatformInit = false,
    String? versionOverride,
    http.Client? httpClient,
    Future<bool> Function(Uri uri)? launchUrlOverride,
    List<String>? supportedAbisOverride,
    DateTime Function()? nowOverride,
  })  : _skipPlatformInit = skipPlatformInit,
        _versionOverride = versionOverride,
        _httpClient = httpClient,
        _launchUrlOverride = launchUrlOverride,
        _supportedAbisOverride = supportedAbisOverride,
        _now = nowOverride ?? DateTime.now {
    if (versionOverride != null && versionOverride.trim().isNotEmpty) {
      _currentVersion = normalizeVersion(versionOverride);
    }
  }

  String get currentVersion => _currentVersion;
  String get buildNumber => _buildNumber;
  UpdateCheckStatus get status => _status;
  ReleaseInfo? get latestRelease => _latestRelease;
  String? get downloadHint => _downloadHint;
  String? get cachedChecksumText => _cachedChecksumText;

  bool get hasAvailableUpdate =>
      _status == UpdateCheckStatus.updateAvailable && _latestRelease != null;

  bool get showHomeBanner =>
      hasAvailableUpdate &&
      _dismissedVersion != _latestRelease!.version;

  ReleaseAsset? get checksumAsset {
    final assets = _latestRelease?.assets;
    if (assets == null) return null;
    for (final a in assets) {
      if (a.name.toUpperCase() == 'SHA256SUMS.TXT') return a;
    }
    return null;
  }

  String get statusMessage {
    switch (_status) {
      case UpdateCheckStatus.idle:
        return 'Tap Check for updates to see if a newer build is available.';
      case UpdateCheckStatus.checking:
        return 'Checking...';
      case UpdateCheckStatus.upToDate:
        return "You're on the latest version (v$_currentVersion).";
      case UpdateCheckStatus.updateAvailable:
        final latest = _latestRelease?.version ?? '';
        return 'Version $latest is available (you have $_currentVersion)';
      case UpdateCheckStatus.aheadOfLatest:
        return "You're on a newer build than the latest release.";
      case UpdateCheckStatus.noReleases:
        return 'No releases found yet.';
      case UpdateCheckStatus.offline:
        return "Couldn't reach GitHub. Check your connection.";
      case UpdateCheckStatus.rateLimited:
        return 'Too many checks. Try again in a little while.';
      case UpdateCheckStatus.unknown:
        return "Couldn't read release version info.";
    }
  }

  Future<void> initialize() async {
    if (!_skipPlatformInit) {
      if (_versionOverride == null) {
        try {
          final info = await PackageInfo.fromPlatform();
          if (info.version.isNotEmpty) {
            _currentVersion = normalizeVersion(info.version);
          }
          if (info.buildNumber.isNotEmpty) {
            _buildNumber = info.buildNumber;
          }
        } catch (_) {}
      }
      try {
        final prefs = await SharedPreferences.getInstance();
        _dismissedVersion = prefs.getString(_prefDismissedVersion);
        final cachedJson = prefs.getString(_prefCacheJson);
        final cachedAtMs = prefs.getInt(_prefCacheAtMs) ?? 0;
        final cachedStatus = prefs.getInt(_prefCacheStatus);
        final age = _now()
            .difference(DateTime.fromMillisecondsSinceEpoch(cachedAtMs));
        if (age <= cacheTtl && cachedJson != null && cachedJson.isNotEmpty) {
          _applyReleaseJson(jsonDecode(cachedJson) as Map<String, dynamic>);
        } else if (age <= cacheTtl && cachedStatus == 404) {
          _status = UpdateCheckStatus.noReleases;
        }
      } catch (_) {}
    }
    notifyListeners();
  }

  /// Strips leading "v", build metadata (+...), and prerelease tags (-...).
  static String normalizeVersion(String raw) {
    var clean = raw.trim();
    if (clean.startsWith('v') || clean.startsWith('V')) {
      clean = clean.substring(1);
    }
    final plusIdx = clean.indexOf('+');
    if (plusIdx != -1) {
      clean = clean.substring(0, plusIdx);
    }
    final dashIdx = clean.indexOf('-');
    if (dashIdx != -1) {
      clean = clean.substring(0, dashIdx);
    }
    return clean.trim();
  }

  static List<int>? parseSemver(String raw) {
    final norm = normalizeVersion(raw);
    final match = RegExp(r'^(\d+)\.(\d+)(?:\.(\d+))?$').firstMatch(norm);
    if (match == null) return null;
    final major = int.tryParse(match.group(1)!);
    final minor = int.tryParse(match.group(2)!);
    final patch = int.tryParse(match.group(3) ?? '0');
    if (major == null || minor == null || patch == null) return null;
    return [major, minor, patch];
  }

  /// Returns `< 0` if `a < b`, `0` if equal, `> 0` if `a > b`, `null` if unparsable.
  static int? compareSemver(String a, String b) {
    final pa = parseSemver(a);
    final pb = parseSemver(b);
    if (pa == null || pb == null) return null;
    for (int i = 0; i < 3; i++) {
      if (pa[i] != pb[i]) return pa[i] - pb[i];
    }
    return 0;
  }

  static String plainTextSummary(String markdown, {int maxLines = 5}) {
    final lines = markdown
        .replaceAll('\r\n', '\n')
        .split('\n')
        .map((l) => l
            .replaceAll(RegExp(r'^#{1,6}\s*'), '')
            .replaceAll(RegExp(r'^[-*•]\s*'), '• ')
            .replaceAll('**', '')
            .replaceAll('`', '')
            .trim())
        .where((l) => l.isNotEmpty)
        .take(maxLines)
        .toList();
    return lines.join('\n');
  }

  /// Picks the matching `.apk` asset for the device ABI, falling back to the
  /// single `.apk` asset if present, or `null` to open the release page.
  static ReleaseAsset? selectApkAsset(
    List<ReleaseAsset> assets,
    List<String> supportedAbis,
  ) {
    final apks = assets
        .where((a) => a.name.toLowerCase().endsWith('.apk'))
        .toList();
    if (apks.isEmpty) return null;

    for (final rawAbi in supportedAbis) {
      final abi = rawAbi.toLowerCase().trim();
      for (final asset in apks) {
        final name = asset.name.toLowerCase();
        if (name.contains(abi)) return asset;
        if (abi.startsWith('arm64') && name.contains('arm64-v8a')) {
          return asset;
        }
        if (abi.startsWith('armeabi') && name.contains('armeabi-v7a')) {
          return asset;
        }
      }
    }

    if (apks.length == 1) {
      return apks.first;
    }
    return null;
  }

  Future<List<String>> _getDeviceAbis() async {
    if (_supportedAbisOverride != null) return _supportedAbisOverride!;
    if (_skipPlatformInit || kIsWeb || !Platform.isAndroid) {
      return const ['arm64-v8a', 'armeabi-v7a'];
    }
    try {
      final androidInfo = await DeviceInfoPlugin().androidInfo;
      if (androidInfo.supportedAbis.isNotEmpty) {
        return androidInfo.supportedAbis;
      }
    } catch (_) {}
    return const ['arm64-v8a', 'armeabi-v7a'];
  }

  void _applyReleaseJson(Map<String, dynamic> decoded) {
    final info = ReleaseInfo.fromGitHubJson(decoded);
    _latestRelease = info;
    final cmp = compareSemver(_currentVersion, info.version);
    if (cmp == null) {
      _status = UpdateCheckStatus.unknown;
    } else if (cmp < 0) {
      _status = UpdateCheckStatus.updateAvailable;
    } else if (cmp > 0) {
      _status = UpdateCheckStatus.aheadOfLatest;
    } else {
      _status = UpdateCheckStatus.upToDate;
    }
  }

  /// Checks GitHub Releases API (respecting 6h cache unless `forceRefresh: true`).
  Future<UpdateCheckStatus> checkForUpdates({bool forceRefresh = false}) async {
    if (!forceRefresh && !_skipPlatformInit) {
      try {
        final prefs = await SharedPreferences.getInstance();
        final cachedAtMs = prefs.getInt(_prefCacheAtMs) ?? 0;
        final age = _now()
            .difference(DateTime.fromMillisecondsSinceEpoch(cachedAtMs));
        if (age < cacheTtl) {
          final cachedJson = prefs.getString(_prefCacheJson);
          final cachedStatus = prefs.getInt(_prefCacheStatus);
          if (cachedJson != null && cachedJson.isNotEmpty) {
            _applyReleaseJson(jsonDecode(cachedJson) as Map<String, dynamic>);
            notifyListeners();
            return _status;
          }
          if (cachedStatus == 404) {
            _status = UpdateCheckStatus.noReleases;
            notifyListeners();
            return _status;
          }
        }
      } catch (_) {}
    }

    _status = UpdateCheckStatus.checking;
    _downloadHint = null;
    notifyListeners();

    final client = _httpClient ?? http.Client();
    try {
      final resp = await client.get(
        Uri.parse(latestReleaseApiUrl),
        headers: {
          'Accept': 'application/vnd.github+json',
          'User-Agent': 'IkyBot-Android/$_currentVersion',
        },
      ).timeout(const Duration(seconds: 10));

      if (resp.statusCode == 200) {
        final decoded = jsonDecode(resp.body) as Map<String, dynamic>;
        _applyReleaseJson(decoded);
        if (!_skipPlatformInit) {
          try {
            final prefs = await SharedPreferences.getInstance();
            await prefs.setString(_prefCacheJson, resp.body);
            await prefs.setInt(_prefCacheStatus, 200);
            await prefs.setInt(
                _prefCacheAtMs, _now().millisecondsSinceEpoch);
          } catch (_) {}
        }
      } else if (resp.statusCode == 404) {
        _latestRelease = null;
        _status = UpdateCheckStatus.noReleases;
        if (!_skipPlatformInit) {
          try {
            final prefs = await SharedPreferences.getInstance();
            await prefs.remove(_prefCacheJson);
            await prefs.setInt(_prefCacheStatus, 404);
            await prefs.setInt(
                _prefCacheAtMs, _now().millisecondsSinceEpoch);
          } catch (_) {}
        }
      } else if (resp.statusCode == 403 || resp.statusCode == 429) {
        _status = UpdateCheckStatus.rateLimited;
      } else {
        _status = UpdateCheckStatus.unknown;
      }
    } on TimeoutException {
      _status = UpdateCheckStatus.offline;
    } on SocketException {
      _status = UpdateCheckStatus.offline;
    } on http.ClientException {
      _status = UpdateCheckStatus.offline;
    } catch (_) {
      _status = UpdateCheckStatus.unknown;
    } finally {
      if (_httpClient == null) client.close();
    }
    notifyListeners();
    return _status;
  }

  /// Runs silently on app launch at most once per 24 hours; never shows errors.
  Future<void> silentAutoCheckOnStartup() async {
    if (_skipPlatformInit) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      final lastMs = prefs.getInt(_prefAutoCheckedAtMs) ?? 0;
      final age =
          _now().difference(DateTime.fromMillisecondsSinceEpoch(lastMs));
      if (age < autoCheckInterval) return;
      await prefs.setInt(_prefAutoCheckedAtMs, _now().millisecondsSinceEpoch);
      final res = await checkForUpdates();
      // Ignore offline/rate-limit silently on background startup check
      if (res == UpdateCheckStatus.offline ||
          res == UpdateCheckStatus.rateLimited ||
          res == UpdateCheckStatus.unknown) {
        _status = UpdateCheckStatus.idle;
        notifyListeners();
      }
    } catch (_) {}
  }

  Future<void> dismissHomeBanner() async {
    final ver = _latestRelease?.version;
    if (ver == null || ver.isEmpty) return;
    _dismissedVersion = ver;
    if (!_skipPlatformInit) {
      try {
        final prefs = await SharedPreferences.getInstance();
        await prefs.setString(_prefDismissedVersion, ver);
      } catch (_) {}
    }
    notifyListeners();
  }

  Future<bool> _openUri(Uri uri) async {
    try {
      if (_launchUrlOverride != null) {
        return await _launchUrlOverride!(uri);
      }
      return await launchUrl(uri, mode: LaunchMode.externalApplication);
    } catch (_) {
      return false;
    }
  }

  Future<bool> downloadUpdate() async {
    final abis = await _getDeviceAbis();
    final asset =
        selectApkAsset(_latestRelease?.assets ?? const [], abis);
    final url = asset?.downloadUrl ??
        _latestRelease?.htmlUrl ??
        releasesPageUrl;
    final launched = await _openUri(Uri.parse(url));
    if (launched) {
      _downloadHint = downloadInstallHint;
      notifyListeners();
    }
    return launched;
  }

  Future<bool> openReleaseNotes() async {
    final url = _latestRelease?.htmlUrl ?? releasesPageUrl;
    return _openUri(Uri.parse(url));
  }

  Future<bool> openReleasesPage() async {
    return _openUri(Uri.parse(releasesPageUrl));
  }

  Future<String?> fetchChecksumText() async {
    if (_cachedChecksumText != null) return _cachedChecksumText;
    final asset = checksumAsset;
    if (asset == null) return null;
    final client = _httpClient ?? http.Client();
    try {
      final resp = await client.get(
        Uri.parse(asset.downloadUrl),
        headers: {'User-Agent': 'IkyBot-Android/$_currentVersion'},
      ).timeout(const Duration(seconds: 8));
      if (resp.statusCode == 200 && resp.body.trim().isNotEmpty) {
        _cachedChecksumText = resp.body.trim();
        return _cachedChecksumText;
      }
    } catch (_) {
    } finally {
      if (_httpClient == null) client.close();
    }
    return null;
  }
}
