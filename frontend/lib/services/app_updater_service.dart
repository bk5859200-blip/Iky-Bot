import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:package_info_plus/package_info_plus.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'diagnostic_log_service.dart';
import 'secret_store_service.dart';

class ReleaseAssetInfo {
  final String version;
  final String tagName;
  final String releaseNotes;
  final String assetName;
  final String apiAssetUrl;
  final int assetSize;
  final String? expectedSha256;
  final DateTime? publishedAt;

  const ReleaseAssetInfo({
    required this.version,
    required this.tagName,
    required this.releaseNotes,
    required this.assetName,
    required this.apiAssetUrl,
    required this.assetSize,
    this.expectedSha256,
    this.publishedAt,
  });
}

class AppUpdaterService extends ChangeNotifier {
  static const MethodChannel _installerChannel =
      MethodChannel('iky/installer');
  static const String _prefLastCheckKey = 'iky_last_update_check_ts';
  static const String _prefUpdateBadgeKey = 'iky_update_badge_available';
  static const String _prefLatestTagKey = 'iky_update_latest_tag';

  final SecretStoreService _secrets;
  final http.Client? _httpClient;
  final bool _skipPlatformInit;
  final String? _versionOverride;

  String _currentVersion = '2.0.3';
  String _buildNumber = '203';
  bool _isChecking = false;
  bool _isDownloading = false;
  double _downloadProgress = 0.0;
  String? _downloadedApkPath;
  ReleaseAssetInfo? _latestRelease;
  bool _updateAvailable = false;
  String? _statusMessage;
  String? _errorMessage;

  AppUpdaterService({
    required SecretStoreService secrets,
    http.Client? httpClient,
    bool skipPlatformInit = false,
    String? versionOverride,
  })  : _secrets = secrets,
        _httpClient = httpClient,
        _skipPlatformInit = skipPlatformInit,
        _versionOverride = versionOverride {
    if (versionOverride != null && versionOverride.trim().isNotEmpty) {
      _currentVersion = normalizeVersion(versionOverride);
    }
  }

  String get currentVersion => _currentVersion;
  String get buildNumber => _buildNumber;
  bool get isConfigured => _secrets.hasGithubUpdater;
  bool get isChecking => _isChecking;
  bool get isDownloading => _isDownloading;
  double get downloadProgress => _downloadProgress;
  String? get downloadedApkPath => _downloadedApkPath;
  ReleaseAssetInfo? get latestRelease => _latestRelease;
  bool get updateAvailable => _updateAvailable;
  String? get statusMessage => _statusMessage;
  String? get errorMessage => _errorMessage;

  Future<void> initialize() async {
    if (!_skipPlatformInit && _versionOverride == null) {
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
    if (!_skipPlatformInit) {
      try {
        final prefs = await SharedPreferences.getInstance();
        final hadBadge = prefs.getBool(_prefUpdateBadgeKey) ?? false;
        final cachedTag = prefs.getString(_prefLatestTagKey) ?? '';
        if (hadBadge &&
            cachedTag.isNotEmpty &&
            compareSemver(cachedTag, _currentVersion) > 0) {
          _updateAvailable = true;
        }
      } catch (_) {}
    }
    notifyListeners();
  }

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

  /// Returns >0 if [a] > [b], 0 if equal, <0 if [a] < [b].
  static int compareSemver(String a, String b) {
    final pa = normalizeVersion(a)
        .split('.')
        .map((s) => int.tryParse(s) ?? 0)
        .toList();
    final pb = normalizeVersion(b)
        .split('.')
        .map((s) => int.tryParse(s) ?? 0)
        .toList();
    final len = pa.length > pb.length ? pa.length : pb.length;
    for (int i = 0; i < len; i++) {
      final va = i < pa.length ? pa[i] : 0;
      final vb = i < pb.length ? pb[i] : 0;
      if (va != vb) return va.compareTo(vb);
    }
    return 0;
  }

  static String? extractSha256FromNotes(String notes) {
    final m = RegExp(r'(?:sha-?256[:\s`*=]*)([a-fA-F0-9]{64})', caseSensitive: false)
        .firstMatch(notes);
    if (m != null) return m.group(1)!.toLowerCase();
    return null;
  }

  static ReleaseAssetInfo? parseLatestReleaseJson(Map<String, dynamic> data) {
    final tagName = (data['tag_name'] ?? '').toString().trim();
    if (tagName.isEmpty) return null;
    final version = normalizeVersion(tagName);
    final body = (data['body'] ?? '').toString();
    final assetsRaw = data['assets'] as List<dynamic>? ?? const [];

    Map<String, dynamic>? chosen;
    for (final item in assetsRaw) {
      if (item is! Map) continue;
      final name = (item['name'] ?? '').toString().toLowerCase();
      if (name.endsWith('.apk') && name.contains('arm64')) {
        chosen = Map<String, dynamic>.from(item);
        break;
      }
    }
    chosen ??= () {
      for (final item in assetsRaw) {
        if (item is! Map) continue;
        final name = (item['name'] ?? '').toString().toLowerCase();
        if (name.endsWith('.apk') && !name.contains('x86_64')) {
          return Map<String, dynamic>.from(item);
        }
      }
      return null;
    }();
    if (chosen == null) return null;

    return ReleaseAssetInfo(
      version: version,
      tagName: tagName,
      releaseNotes: body.trim(),
      assetName: (chosen['name'] ?? 'IkyBot.apk').toString(),
      apiAssetUrl: (chosen['url'] ?? '').toString(),
      assetSize: (chosen['size'] as num?)?.toInt() ?? 0,
      expectedSha256: extractSha256FromNotes(body),
      publishedAt: DateTime.tryParse((data['published_at'] ?? '').toString()),
    );
  }

  Future<void> checkDailyInBackground() async {
    if (_skipPlatformInit || !isConfigured) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      final lastTs = prefs.getInt(_prefLastCheckKey) ?? 0;
      final elapsed = DateTime.now().millisecondsSinceEpoch - lastTs;
      if (elapsed < const Duration(hours: 24).inMilliseconds) return;
      await checkForUpdate(silent: true);
    } catch (_) {}
  }

  Future<bool> checkForUpdate({bool silent = false}) async {
    if (!isConfigured) {
      if (!silent) {
        _statusMessage = 'Updater is not configured in this build.';
        _errorMessage = 'Add GITHUB_REPO and GITHUB_TOKEN to env.json to enable.';
        notifyListeners();
      }
      return false;
    }

    _isChecking = true;
    if (!silent) {
      _errorMessage = null;
      _statusMessage = 'Checking for updates...';
    }
    notifyListeners();

    final client = _httpClient ?? http.Client();
    try {
      final repo = _secrets.githubRepo;
      final token = _secrets.githubToken;
      final uri = Uri.parse('https://api.github.com/repos/$repo/releases/latest');
      final headers = <String, String>{
        'Accept': 'application/vnd.github+json',
        'X-GitHub-Api-Version': '2022-11-28',
        'User-Agent': 'IkyBot/$_currentVersion',
        if (token.isNotEmpty) 'Authorization': 'Bearer $token',
      };

      final resp =
          await client.get(uri, headers: headers).timeout(const Duration(seconds: 12));

      if (!_skipPlatformInit) {
        final prefs = await SharedPreferences.getInstance();
        await prefs.setInt(
          _prefLastCheckKey,
          DateTime.now().millisecondsSinceEpoch,
        );
      }

      if (resp.statusCode == 404) {
        _updateAvailable = false;
        _latestRelease = null;
        if (!silent) {
          _statusMessage = "You're on the latest version (v$_currentVersion).";
          _errorMessage = null;
        }
        return false;
      }

      if (resp.statusCode == 401 || resp.statusCode == 403) {
        DiagnosticLogService.instance.log(
          'Updater',
          'GitHub check HTTP ${resp.statusCode}',
        );
        if (!silent) {
          _errorMessage =
              'GitHub updater token missing or expired (HTTP ${resp.statusCode}).';
          _statusMessage = null;
        }
        return false;
      }

      if (resp.statusCode != 200) {
        DiagnosticLogService.instance.log(
          'Updater',
          'GitHub check HTTP ${resp.statusCode}',
        );
        if (!silent) {
          _errorMessage = 'Could not reach GitHub releases (HTTP ${resp.statusCode}).';
          _statusMessage = null;
        }
        return false;
      }

      final parsedJson = jsonDecode(resp.body) as Map<String, dynamic>;
      final release = parseLatestReleaseJson(parsedJson);
      if (release == null) {
        _updateAvailable = false;
        if (!silent) {
          _statusMessage = "You're on the latest version (v$_currentVersion).";
          _errorMessage = null;
        }
        return false;
      }

      _latestRelease = release;
      _updateAvailable = compareSemver(release.version, _currentVersion) > 0;
      _errorMessage = null;
      _statusMessage = _updateAvailable
          ? 'Update v${release.version} available'
          : "You're up to date (v$_currentVersion)";

      if (!_skipPlatformInit) {
        final prefs = await SharedPreferences.getInstance();
        await prefs.setBool(_prefUpdateBadgeKey, _updateAvailable);
        await prefs.setString(_prefLatestTagKey, release.version);
      }
      return _updateAvailable;
    } on SocketException {
      if (!silent) {
        _errorMessage = 'Offline — connect to the internet to check for updates.';
        _statusMessage = null;
      }
      return false;
    } on TimeoutException {
      if (!silent) {
        _errorMessage = 'Update check timed out. Try again in a moment.';
        _statusMessage = null;
      }
      return false;
    } catch (e) {
      DiagnosticLogService.instance.log(
        'Updater',
        'Check failed: ${e.runtimeType}',
      );
      if (!silent) {
        _errorMessage = 'Update check failed (${e.runtimeType}).';
        _statusMessage = null;
      }
      return false;
    } finally {
      if (_httpClient == null) client.close();
      _isChecking = false;
      notifyListeners();
    }
  }

  Future<bool> canInstallPackages() async {
    if (kIsWeb || !Platform.isAndroid) return false;
    try {
      final res =
          await _installerChannel.invokeMethod<bool>('canInstallPackages');
      return res ?? true;
    } catch (_) {
      return true;
    }
  }

  Future<void> openInstallSettings() async {
    if (kIsWeb || !Platform.isAndroid) return;
    try {
      await _installerChannel.invokeMethod('openInstallSettings');
    } catch (_) {}
  }

  /// Downloads the release APK asset from GitHub's private API, strips auth headers
  /// across the redirect to GitHub's S3/CDN asset host, verifies byte size + SHA-256,
  /// and stages the APK for installation.
  Future<({bool ok, String message, bool needsPermission})> downloadAndVerifyApk() async {
    final release = _latestRelease;
    if (release == null || release.apiAssetUrl.isEmpty) {
      return (ok: false, message: 'No update package found.', needsPermission: false);
    }

    if (!await canInstallPackages()) {
      await openInstallSettings();
      return (
        ok: false,
        message:
            'Allow "Install unknown apps" for Iky in Android Settings, then tap Download again.',
        needsPermission: true,
      );
    }

    _isDownloading = true;
    _downloadProgress = 0.0;
    _errorMessage = null;
    _downloadedApkPath = null;
    _statusMessage = 'Downloading v${release.version}...';
    notifyListeners();

    final client = _httpClient ?? http.Client();
    try {
      final token = _secrets.githubToken;
      final apiReq = http.Request('GET', Uri.parse(release.apiAssetUrl))
        ..followRedirects = false
        ..headers['Accept'] = 'application/octet-stream'
        ..headers['X-GitHub-Api-Version'] = '2022-11-28'
        ..headers['User-Agent'] = 'IkyBot/$_currentVersion';
      if (token.isNotEmpty) {
        apiReq.headers['Authorization'] = 'Bearer $token';
      }

      http.StreamedResponse resp =
          await client.send(apiReq).timeout(const Duration(seconds: 20));

      // Follow S3 redirect WITHOUT forwarding the GitHub bearer token
      if (resp.statusCode == 301 ||
          resp.statusCode == 302 ||
          resp.statusCode == 303 ||
          resp.statusCode == 307 ||
          resp.statusCode == 308) {
        final loc = resp.headers['location'];
        await resp.stream.drain<void>();
        if (loc == null || loc.isEmpty) {
          throw Exception('Missing download redirect URL');
        }
        final cdnReq = http.Request('GET', Uri.parse(loc))
          ..headers['User-Agent'] = 'IkyBot/$_currentVersion';
        resp = await client.send(cdnReq).timeout(const Duration(seconds: 60));
      }

      if (resp.statusCode != 200) {
        throw HttpException('Download failed (HTTP ${resp.statusCode})');
      }

      final tempDir = await getTemporaryDirectory();
      final outPath = p.join(tempDir.path, 'IkyBot-${release.version}.apk');
      final file = File(outPath);
      if (await file.exists()) await file.delete();

      final totalBytes =
          resp.contentLength ?? (release.assetSize > 0 ? release.assetSize : 0);
      int received = 0;
      final sink = file.openWrite();
      try {
        await for (final chunk in resp.stream.timeout(const Duration(seconds: 30))) {
          sink.add(chunk);
          received += chunk.length;
          if (totalBytes > 0) {
            _downloadProgress = (received / totalBytes).clamp(0.0, 1.0);
            notifyListeners();
          }
        }
      } finally {
        await sink.flush();
        await sink.close();
      }

      if (release.assetSize > 0 && received != release.assetSize) {
        await file.delete();
        throw Exception(
          'Downloaded file size mismatch ($received != ${release.assetSize} bytes)',
        );
      }

      if (release.expectedSha256 != null && release.expectedSha256!.isNotEmpty) {
        final bytes = await file.readAsBytes();
        final actualHash = sha256.convert(bytes).toString().toLowerCase();
        if (actualHash != release.expectedSha256!.toLowerCase()) {
          await file.delete();
          throw Exception('SHA-256 verification failed');
        }
      }

      _downloadedApkPath = outPath;
      _downloadProgress = 1.0;
      _statusMessage = 'Ready to install v${release.version}';
      return (
        ok: true,
        message: 'Verified v${release.version} (${(received / (1024 * 1024)).toStringAsFixed(1)} MB)',
        needsPermission: false,
      );
    } catch (e) {
      DiagnosticLogService.instance.log(
        'Updater',
        'Download failed: ${e.runtimeType}',
      );
      _errorMessage = 'Download failed: ${e.toString()}';
      _statusMessage = null;
      return (ok: false, message: _errorMessage!, needsPermission: false);
    } finally {
      if (_httpClient == null) client.close();
      _isDownloading = false;
      notifyListeners();
    }
  }

  Future<bool> installDownloadedApk() async {
    final path = _downloadedApkPath;
    if (path == null || path.isEmpty || kIsWeb || !Platform.isAndroid) {
      return false;
    }
    try {
      final res = await _installerChannel.invokeMethod<bool>(
        'installApk',
        {'path': path},
      );
      return res ?? false;
    } catch (e) {
      DiagnosticLogService.instance.log(
        'Updater',
        'Install launch error: ${e.runtimeType}',
      );
      _errorMessage = 'Could not launch Android installer.';
      notifyListeners();
      return false;
    }
  }
}
