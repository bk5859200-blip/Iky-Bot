import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:audioplayers/audioplayers.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:speech_to_text/speech_to_text.dart' as stt;
import '../utils/time_formatter.dart';
import 'diagnostic_log_service.dart';
import 'secret_store_service.dart';

class VoiceProfile {
  final String id;
  final String name;
  final String description;

  const VoiceProfile({
    required this.id,
    required this.name,
    required this.description,
  });

  bool get isCustom => id == VoiceService.customVoiceId;
}

/// ElevenLabs-only voice engine: tries custom voice (`56AoDkrOh6qfVPDXZ7Pt`) first,
/// locks it cleanly (`Needs a paid ElevenLabs plan`) if ElevenLabs returns 402/403
/// while selecting Alice, silently re-checks at startup, and caches MP3s by hash.
class VoiceService extends ChangeNotifier {
  static const String modelId = 'eleven_turbo_v2_5';
  static const String outputFormat = 'mp3_44100_128';
  static const int maxSpeechChars = 420;

  static const String customVoiceId = SecretStoreService.customElevenLabsVoiceId;
  static const String aliceVoiceId = SecretStoreService.aliceElevenLabsVoiceId;
  static const String customVoicePaidPlanNotice =
      'Your custom voice needs a paid ElevenLabs plan to work in the app - using Alice for now';

  static const List<VoiceProfile> curatedVoices = [
    VoiceProfile(
      id: customVoiceId,
      name: 'My voice',
      description: 'Your personal ElevenLabs voice',
    ),
    VoiceProfile(
      id: aliceVoiceId,
      name: 'Alice',
      description: 'British · Calm & Clear',
    ),
    VoiceProfile(
      id: 'pFZP5JQG7iQjIQuC4Bku',
      name: 'Lily',
      description: 'British · Warm & Polished',
    ),
    VoiceProfile(
      id: 'EXAVITQu4vr4xnSDxMaL',
      name: 'Sarah',
      description: 'Soft & Reassuring',
    ),
  ];

  final SecretStoreService _secrets;
  final AudioPlayer? _audioPlayer;
  final stt.SpeechToText? _speech;
  final bool _skipPlatformInit;
  final http.Client? _httpClient;

  bool _isSpeaking = false;
  bool _isListening = false;
  bool _readUpdatesAloud = true;
  String _lastWords = '';
  String _selectedVoiceId = customVoiceId;
  bool _customVoiceLocked = false;
  int? _lastHttpStatus;
  int? _lastAudioTimeMs;
  String? _unavailableMessage;
  bool _shownPaidNotice = false;
  String? lastSynthesizedText;

  // Sentence playback pipeline
  int _sessionCounter = 0;
  final List<String> _sentenceQueue = [];
  final Map<String, Future<File?>> _inFlightFetches = {};
  bool _processingQueue = false;
  Completer<void>? _currentPlayCompleter;
  void Function(String message)? onVoiceUnavailable;

  bool get isSpeaking => _isSpeaking;
  bool get isListening => _isListening;
  bool get readUpdatesAloud => _readUpdatesAloud;
  String get lastWords => _lastWords;
  String get selectedVoiceId => _selectedVoiceId;
  bool get customVoiceLocked => _customVoiceLocked;
  VoiceProfile get selectedVoiceProfile => curatedVoices.firstWhere(
        (v) => v.id == _selectedVoiceId,
        orElse: () => curatedVoices.first,
      );
  int? get lastHttpStatus => _lastHttpStatus;
  int? get lastAudioTimeMs => _lastAudioTimeMs;
  String? get unavailableMessage => _unavailableMessage;

  VoiceService(
    this._secrets, {
    bool skipPlatformInit = false,
    http.Client? httpClient,
  })  : _skipPlatformInit = skipPlatformInit,
        _httpClient = httpClient,
        _audioPlayer = skipPlatformInit ? null : AudioPlayer(),
        _speech = skipPlatformInit ? null : stt.SpeechToText() {
    _selectedVoiceId = _secrets.defaultVoiceId;
    if (!skipPlatformInit) {
      _initAudioPlayer();
      _loadPrefs();
    }
  }

  Future<void> _loadPrefs() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      _readUpdatesAloud = prefs.getBool('iky_read_updates_aloud') ?? true;
      _customVoiceLocked = prefs.getBool('iky_custom_voice_locked') ?? false;
      _shownPaidNotice = prefs.getBool('iky_custom_voice_notice_shown') ?? false;
      final savedId = prefs.getString('iky_selected_voice_id');
      if (savedId != null && curatedVoices.any((v) => v.id == savedId)) {
        _selectedVoiceId =
            (savedId == customVoiceId && _customVoiceLocked)
                ? aliceVoiceId
                : savedId;
      } else {
        _selectedVoiceId =
            _customVoiceLocked ? aliceVoiceId : _secrets.defaultVoiceId;
      }
      notifyListeners();
    } catch (_) {}
    // Silently verify custom voice availability in background at app start
    unawaited(probeCustomVoiceSilently());
  }

  /// Silently probes custom voice once on app start so it unlocks automatically
  /// if upgraded to a paid plan, or locks cleanly without repeating notices.
  Future<void> probeCustomVoiceSilently() async {
    final key = _secrets.effectiveElevenKey;
    if (key.isEmpty) return;

    final client = _httpClient ?? http.Client();
    try {
      final uri = Uri.parse(
        'https://api.elevenlabs.io/v1/text-to-speech/$customVoiceId?output_format=$outputFormat',
      );
      final resp = await client
          .post(
            uri,
            headers: {
              'xi-api-key': key,
              'Accept': 'audio/mpeg',
              'Content-Type': 'application/json',
            },
            body: jsonEncode({
              'text': 'Hi.',
              'model_id': modelId,
            }),
          )
          .timeout(const Duration(seconds: 8));

      if (resp.statusCode == 200) {
        if (_customVoiceLocked) {
          _customVoiceLocked = false;
          _shownPaidNotice = false;
          _selectedVoiceId = customVoiceId;
          DiagnosticLogService.instance.log(
            'Voice',
            'Custom voice unlocked (HTTP 200).',
          );
          await _persistLockAndVoice();
          notifyListeners();
        }
      } else if (resp.statusCode == 402 ||
          resp.statusCode == 403 ||
          resp.statusCode == 404) {
        await _lockCustomVoice(httpCode: resp.statusCode, showNotice: false);
      }
    } catch (_) {
      // Transient network error on probe shouldn't permanently lock/unlock
    } finally {
      if (_httpClient == null) client.close();
    }
  }

  Future<void> _lockCustomVoice({
    required int httpCode,
    required bool showNotice,
  }) async {
    _customVoiceLocked = true;
    if (_selectedVoiceId == customVoiceId) {
      _selectedVoiceId = aliceVoiceId;
    }
    _unavailableMessage = customVoicePaidPlanNotice;
    DiagnosticLogService.instance.log(
      'Voice',
      'Custom voice locked (HTTP $httpCode) -> switched to Alice.',
    );
    if (showNotice && !_shownPaidNotice) {
      _shownPaidNotice = true;
      onVoiceUnavailable?.call(customVoicePaidPlanNotice);
    }
    await _persistLockAndVoice();
    notifyListeners();
  }

  Future<void> _persistLockAndVoice() async {
    if (_skipPlatformInit) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool('iky_custom_voice_locked', _customVoiceLocked);
      await prefs.setBool('iky_custom_voice_notice_shown', _shownPaidNotice);
      await prefs.setString('iky_selected_voice_id', _selectedVoiceId);
    } catch (_) {}
  }

  void _initAudioPlayer() {
    _audioPlayer?.setAudioContext(AudioContext(
      android: const AudioContextAndroid(
        isSpeakerphoneOn: true,
        stayAwake: true,
        contentType: AndroidContentType.speech,
        usageType: AndroidUsageType.assistant,
        audioFocus: AndroidAudioFocus.gainTransientMayDuck,
      ),
    ));

    _audioPlayer?.onPlayerComplete.listen((_) {
      _currentPlayCompleter?.complete();
      _currentPlayCompleter = null;
    });
    _audioPlayer?.onPlayerStateChanged.listen((state) {
      if (state == PlayerState.stopped) {
        _currentPlayCompleter?.complete();
        _currentPlayCompleter = null;
      }
    });
  }

  static String prepareForSpeech(String raw, {int maxChars = maxSpeechChars}) {
    var text = raw.trim();
    if (text.isEmpty) return '';

    text = text.replaceAllMapped(
      RegExp(r'\[([^\]]+)\]\([^)]+\)'),
      (m) => m.group(1) ?? '',
    );
    text = text.replaceAll(RegExp(r'https?://\S+'), '');

    text = text
        .replaceAll(RegExp(r'^#{1,6}\s*', multiLine: true), '')
        .replaceAll(RegExp(r'```[\s\S]*?```'), '')
        .replaceAll('**', '')
        .replaceAll('__', '')
        .replaceAll('`', '')
        .replaceAll(RegExp(r'^[\-\*•]\s+', multiLine: true), '')
        .replaceAll('---', ' ');

    text = text.replaceAll(
      RegExp(
        r'[\u{1F300}-\u{1FAFF}\u{2600}-\u{27BF}\u{FE00}-\u{FE0F}\u{200D}]',
        unicode: true,
      ),
      '',
    );

    text = text.replaceAllMapped(
      RegExp(r'\b([01]?\d|2[0-3]):([0-5]\d)\b(?:\s*(?:am|pm|a\.m\.|p\.m\.))?',
          caseSensitive: false),
      (m) {
        final full = (m.group(0) ?? '').toLowerCase();
        final hh = int.parse(m.group(1)!);
        final mm = int.parse(m.group(2)!);
        final hasAm = full.contains('am') || full.contains('a.m');
        final hasPm = full.contains('pm') || full.contains('p.m');
        return TimeFormatter.spokenTimeWords(
          hh,
          mm,
          explicitAm: hasAm ? true : null,
          explicitPm: hasPm ? true : null,
        );
      },
    );

    text = text.replaceAll(RegExp(r'\s+'), ' ').trim();
    if (text.length <= maxChars) return text;

    final sentences = splitSentences(text);
    final buf = StringBuffer();
    for (final s in sentences) {
      if (buf.isNotEmpty && buf.length + s.length + 1 > maxChars) break;
      if (buf.isNotEmpty) buf.write(' ');
      buf.write(s);
    }
    final built = buf.toString().trim();
    if (built.isNotEmpty && built.length <= maxChars) return built;
    return '${text.substring(0, maxChars - 3).trim()}...';
  }

  static List<String> splitSentences(String cleanedText) {
    final matches =
        RegExp(r'[^.!?]+(?:[.!?]+|$)').allMatches(cleanedText.trim());
    return matches
        .map((m) => m.group(0)?.trim() ?? '')
        .where((s) => s.isNotEmpty)
        .toList();
  }

  static Future<File> cacheFileFor(String voiceId, String sentenceText) async {
    final dir = await getApplicationSupportDirectory();
    final cacheDir = Directory(p.join(dir.path, 'tts_cache'));
    if (!await cacheDir.exists()) {
      await cacheDir.create(recursive: true);
    }
    final hash =
        sha256.convert(utf8.encode('$voiceId::$sentenceText')).toString();
    return File(p.join(cacheDir.path, '$hash.mp3'));
  }

  /// Clears ALL cached TTS audio files (e.g. when user changes name or pronunciation).
  Future<void> invalidateAllCache() async {
    _inFlightFetches.clear();
    if (kIsWeb || _skipPlatformInit) return;
    try {
      final dir = await getApplicationSupportDirectory();
      final cacheDir = Directory(p.join(dir.path, 'tts_cache'));
      if (await cacheDir.exists()) {
        await for (final ent in cacheDir.list()) {
          if (ent is File && ent.path.endsWith('.mp3')) {
            await ent.delete();
          }
        }
      }
      DiagnosticLogService.instance.log(
        'Voice',
        'Invalidated cached TTS audio after profile update.',
      );
    } catch (_) {}
  }

  Future<void> deleteCachedAudioFor(String text) async {
    if (kIsWeb || _skipPlatformInit) return;
    final cleaned = prepareForSpeech(text, maxChars: 240);
    if (cleaned.isEmpty) return;
    for (final v in curatedVoices) {
      try {
        final f = await cacheFileFor(v.id, cleaned);
        if (await f.exists()) {
          await f.delete();
        }
      } catch (_) {}
    }
  }

  Future<String?> precacheAudio(String text) async {
    final cleaned = prepareForSpeech(text, maxChars: 240);
    if (cleaned.isEmpty || _secrets.effectiveElevenKey.isEmpty) return null;
    final voiceToUse = (_selectedVoiceId == customVoiceId && _customVoiceLocked)
        ? aliceVoiceId
        : _selectedVoiceId;
    final res = await _synthesizeWithNotice(cleaned, voiceToUse, allowNotice: false);
    return res.file?.path;
  }

  Future<({File? file, int statusCode, bool fellBackToAlice})>
      _synthesizeWithNotice(
    String sentence,
    String preferredVoiceId, {
    bool allowNotice = false,
  }) async {
    lastSynthesizedText = sentence;
    DiagnosticLogService.instance.log(
      'Voice',
      'Synthesizing speech text="$sentence"',
    );
    final effectiveId = (preferredVoiceId == customVoiceId && _customVoiceLocked)
        ? aliceVoiceId
        : preferredVoiceId;
    final first = await _fetchSentenceAudioRaw(sentence, effectiveId);
    if (first.file != null || (first.statusCode == 200)) {
      return (
        file: first.file,
        statusCode: first.statusCode,
        fellBackToAlice: effectiveId == aliceVoiceId && preferredVoiceId == customVoiceId,
      );
    }

    final code = first.statusCode;
    final isPlanOrNotFound = code == 402 || code == 403 || code == 404;
    if (effectiveId == customVoiceId && isPlanOrNotFound) {
      await _lockCustomVoice(httpCode: code, showNotice: allowNotice);
      final fallback = await _fetchSentenceAudioRaw(sentence, aliceVoiceId);
      return (
        file: fallback.file,
        statusCode: fallback.statusCode,
        fellBackToAlice: fallback.statusCode == 200,
      );
    }

    return (file: null, statusCode: code, fellBackToAlice: false);
  }

  Future<({File? file, int statusCode})> _fetchSentenceAudioRaw(
    String sentence,
    String voiceId,
  ) async {
    final key = _secrets.effectiveElevenKey;
    if (key.isEmpty) {
      _lastHttpStatus = 0;
      return (file: null, statusCode: 0);
    }

    if (!kIsWeb && !_skipPlatformInit) {
      final cached = await cacheFileFor(voiceId, sentence);
      if (await cached.exists() && await cached.length() > 100) {
        _lastHttpStatus = 200;
        return (file: cached, statusCode: 200);
      }
    }

    final cacheKey = '$voiceId::$sentence';
    if (_inFlightFetches.containsKey(cacheKey)) {
      final f = await _inFlightFetches[cacheKey];
      return (file: f, statusCode: f != null ? 200 : (_lastHttpStatus ?? 0));
    }

    int capturedCode = 0;
    final future = () async {
      final uri = Uri.parse(
        'https://api.elevenlabs.io/v1/text-to-speech/$voiceId?output_format=$outputFormat',
      );
      final client = _httpClient ?? http.Client();
      try {
        final resp = await client
            .post(
              uri,
              headers: {
                'xi-api-key': key,
                'Accept': 'audio/mpeg',
                'Content-Type': 'application/json',
              },
              body: jsonEncode({
                'text': sentence,
                'model_id': modelId,
                'voice_settings': {
                  'stability': 0.45,
                  'similarity_boost': 0.80,
                  'style': 0.15,
                  'use_speaker_boost': true,
                },
              }),
            )
            .timeout(const Duration(seconds: 12));

        capturedCode = resp.statusCode;
        _lastHttpStatus = resp.statusCode;
        if (resp.statusCode == 200 && resp.bodyBytes.isNotEmpty) {
          if (!kIsWeb && !_skipPlatformInit) {
            final file = await cacheFileFor(voiceId, sentence);
            await file.writeAsBytes(resp.bodyBytes, flush: true);
            return file;
          }
          return null;
        }
        DiagnosticLogService.instance.log(
          'Voice',
          'ElevenLabs HTTP ${resp.statusCode} for voice=${voiceId == customVoiceId ? "custom" : "premade"}',
        );
        return null;
      } catch (e) {
        capturedCode = 0;
        _lastHttpStatus = 0;
        DiagnosticLogService.instance.log('Voice', 'TTS error: ${e.runtimeType}');
        return null;
      } finally {
        if (_httpClient == null) client.close();
        _inFlightFetches.remove(cacheKey);
      }
    }();

    _inFlightFetches[cacheKey] = future;
    final resFile = await future;
    return (
      file: resFile,
      statusCode: capturedCode != 0 ? capturedCode : (_lastHttpStatus ?? 0),
    );
  }

  Future<void> speak(String text, {bool isPreview = false}) async {
    final cleaned = prepareForSpeech(text);
    if (cleaned.isEmpty) return;

    await stopSpeaking();
    _unavailableMessage = null;
    final sentences = splitSentences(cleaned);
    if (sentences.isEmpty) return;

    await enqueueSentences(sentences, resetQueue: true);
  }

  Future<void> enqueueSentences(
    List<String> newSentences, {
    bool resetQueue = false,
  }) async {
    if (resetQueue) {
      _sessionCounter++;
      _sentenceQueue.clear();
    }
    final cleanedList = newSentences
        .map((s) => prepareForSpeech(s, maxChars: maxSpeechChars))
        .where((s) => s.isNotEmpty)
        .toList();
    if (cleanedList.isEmpty) return;

    _sentenceQueue.addAll(cleanedList);
    if (!_processingQueue) {
      unawaited(_drainSentenceQueue(_sessionCounter));
    }
  }

  Future<void> _drainSentenceQueue(int sessionId) async {
    _processingQueue = true;
    final sw = Stopwatch()..start();
    bool firstAudioMeasured = false;
    bool notifiedFailure = false;

    _isSpeaking = true;
    notifyListeners();

    try {
      while (_sentenceQueue.isNotEmpty && sessionId == _sessionCounter) {
        final current = _sentenceQueue.removeAt(0);
        final res = await _synthesizeWithNotice(
          current,
          _selectedVoiceId,
          allowNotice: true,
        );
        if (sessionId != _sessionCounter) break;

        final file = res.file;
        final activeVoiceForLookahead =
            (_customVoiceLocked || res.fellBackToAlice) ? aliceVoiceId : _selectedVoiceId;
        if (_sentenceQueue.isNotEmpty && file != null) {
          unawaited(_fetchSentenceAudioRaw(
              _sentenceQueue.first, activeVoiceForLookahead));
        }

        if (file == null) {
          if (res.statusCode != 200 &&
              !notifiedFailure &&
              _unavailableMessage == null) {
            notifiedFailure = true;
            _unavailableMessage = 'Voice unavailable right now';
            onVoiceUnavailable?.call('Voice unavailable right now');
          }
          continue;
        }

        if (!firstAudioMeasured) {
          firstAudioMeasured = true;
          _lastAudioTimeMs = sw.elapsedMilliseconds;
        }

        if (!_skipPlatformInit && _audioPlayer != null) {
          _currentPlayCompleter = Completer<void>();
          await _audioPlayer!.play(DeviceFileSource(file.path));
          await _currentPlayCompleter?.future.timeout(
            const Duration(seconds: 30),
            onTimeout: () {},
          );
        }
      }
    } catch (_) {
      if (!notifiedFailure) {
        _unavailableMessage = 'Voice unavailable right now';
        onVoiceUnavailable?.call('Voice unavailable right now');
      }
    } finally {
      _processingQueue = false;
      if (sessionId == _sessionCounter) {
        _isSpeaking = false;
        notifyListeners();
      }
    }
  }

  Future<void> stopSpeaking() async {
    _sessionCounter++;
    _sentenceQueue.clear();
    if (_currentPlayCompleter != null && !_currentPlayCompleter!.isCompleted) {
      _currentPlayCompleter!.complete();
    }
    _currentPlayCompleter = null;
    try {
      await _audioPlayer?.stop();
    } catch (_) {}
    _isSpeaking = false;
    notifyListeners();
  }

  Future<void> startListening({
    required Function(String recognizedText) onResult,
    VoidCallback? onDone,
  }) async {
    if (_skipPlatformInit || _speech == null) {
      _isListening = false;
      notifyListeners();
      onDone?.call();
      return;
    }

    if (_isSpeaking) {
      await stopSpeaking();
    }

    final available = await _speech!.initialize(
      onStatus: (status) {
        if (status == 'done' || status == 'notListening') {
          _isListening = false;
          notifyListeners();
          onDone?.call();
        }
      },
      onError: (_) {
        _isListening = false;
        notifyListeners();
        onDone?.call();
      },
    );

    if (!available) {
      _isListening = false;
      notifyListeners();
      return;
    }

    _lastWords = '';
    _isListening = true;
    notifyListeners();

    await _speech!.listen(
      onResult: (result) {
        _lastWords = result.recognizedWords;
        notifyListeners();
        if (result.finalResult && _lastWords.trim().isNotEmpty) {
          _isListening = false;
          notifyListeners();
          onResult(_lastWords.trim());
        }
      },
      listenFor: const Duration(seconds: 25),
      pauseFor: const Duration(seconds: 3),
    );
  }

  Future<void> stopListening() async {
    try {
      await _speech?.stop();
      _isListening = false;
      notifyListeners();
    } catch (_) {}
  }

  Future<void> toggleReadUpdatesAloud(bool value) async {
    _readUpdatesAloud = value;
    if (!value && _isSpeaking) {
      await stopSpeaking();
    }
    notifyListeners();
    if (_skipPlatformInit) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool('iky_read_updates_aloud', value);
    } catch (_) {}
  }

  Future<void> selectVoice(String voiceId) async {
    if (voiceId == customVoiceId && _customVoiceLocked) return;
    if (!curatedVoices.any((v) => v.id == voiceId)) return;
    _selectedVoiceId = voiceId;
    _unavailableMessage = null;
    notifyListeners();
    await _persistLockAndVoice();
  }

  static Future<bool> playCachedFileInBackground(String path) async {
    final f = File(path);
    if (!await f.exists() || await f.length() < 100) return false;
    final player = AudioPlayer();
    final completer = Completer<void>();
    try {
      await player.setAudioContext(AudioContext(
        android: const AudioContextAndroid(
          isSpeakerphoneOn: false,
          stayAwake: true,
          contentType: AndroidContentType.speech,
          usageType: AndroidUsageType.alarm,
          audioFocus: AndroidAudioFocus.none,
        ),
      ));
      player.onPlayerComplete.listen((_) {
        if (!completer.isCompleted) completer.complete();
      });
      await player.play(DeviceFileSource(f.path));
      await completer.future.timeout(
        const Duration(seconds: 25),
        onTimeout: () {},
      );
      return true;
    } catch (_) {
      return false;
    } finally {
      await player.dispose();
    }
  }
}
