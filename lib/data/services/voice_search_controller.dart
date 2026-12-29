import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:speech_to_text/speech_recognition_error.dart';
import 'package:speech_to_text/speech_to_text.dart' as stt;

import '../../util/platform_detection.dart';

typedef VoiceSearchTextListener =
    void Function(String text, {required bool isFinal});

enum VoiceSearchStartResult {
  listeningStarted,
  unavailable,
  permissionDenied,
  permissionDeniedPermanently,
  failed,
}

enum _MicrophonePermissionState { granted, denied, permanentlyDenied }

/// Whether the mic buttons have a recognizer behind them: one answer for all of
/// them, kept until the app closes.
class VoiceAvailability extends ChangeNotifier implements ValueListenable<bool> {
  Future<void>? _check;
  bool _missing = false;
  bool _broken = false;
  bool _heard = false;
  int _silentInRow = 0;

  /// Linux and tvOS have no speech recognizer for the plugin to use, and a
  /// Fire TV keeps its remote's microphone for Alexa.
  @override
  bool get value =>
      !_missing &&
      !_broken &&
      !PlatformDetection.isLinux &&
      !PlatformDetection.isAppleTV &&
      !PlatformDetection.isFireTv;

  /// Many TVs sold in China ship without a recognizer, and the plugin only
  /// finds out after asking for the microphone, so Android is asked first.
  Future<void> check() => _check ??= _ask();

  Future<void> _ask() async {
    if (!value || !PlatformDetection.isAndroid) return;
    bool? found;
    try {
      found = await const MethodChannel(
        'org.moonfin.androidtv/platform',
      ).invokeMethod<bool>('hasSpeechRecognizer');
    } catch (_) {}
    // Started without its activity, for a car say, nothing answers. The mic then
    // stays, and says so itself if it can't listen.
    if (found != false) return;
    _missing = true;
    notifyListeners();
  }

  /// Only a TV has the phone button to put in the mic's place. Anywhere else a
  /// passing error would leave nothing to try again with.
  void _markBroken() {
    if (_broken || !PlatformDetection.isTV || PlatformDetection.isDesktop) {
      return;
    }
    _broken = true;
    notifyListeners();
  }

  // A recognizer that never reacts looks like a quiet user once, so it takes
  // two in a row, and no words at all this run.
  void _silent() {
    if (++_silentInRow >= 2 && !_heard) _markBroken();
  }

  @visibleForTesting
  void reset() {
    _check = null;
    _missing = _broken = _heard = false;
    _silentInRow = 0;
  }
}

class VoiceSearchController extends ChangeNotifier {
  VoiceSearchController({stt.SpeechToText? speechToText})
    : _speechToText = speechToText ?? stt.SpeechToText();

  static final availability = VoiceAvailability();

  /// The error code for a listen that ended with no words and no error.
  static const nothingHeard = 'nothing_heard';

  /// Whether [code] means the recognizer is there but doesn't work.
  static bool isBrokenCode(String code) => const [
    'error_client',
    'error_server',
    'error_language',
    // The recognizer's own, raised although the app has the microphone.
    'error_permission',
    'error_unknown',
    'speech_unavailable',
    'speech_listen_failed',
  ].any(code.startsWith);

  // The plugin stops at a pause and a recognizer may only answer after that.
  static const _lateAnswer = Duration(seconds: 3);

  final stt.SpeechToText _speechToText;
  VoidCallback? _onListenError;

  /// Set until words, an error or the user's stop settle the current listen.
  bool _awaitingAnswer = false;
  Timer? _silenceTimer;

  bool _isListening = false;
  bool _isInitializing = false;
  bool _isStarting = false;
  bool _isReady = false;
  String? _lastErrorCode;
  bool _lastErrorPermanent = false;
  bool _permissionDenied = false;
  bool _permissionPermanentlyDenied = false;

  bool get isListening => _isListening;
  bool get isInitializing => _isInitializing;
  bool get isReady => _isReady;
  String? get lastErrorCode => _lastErrorCode;
  bool get lastErrorPermanent => _lastErrorPermanent;
  bool get permissionDenied => _permissionDenied;
  bool get permissionPermanentlyDenied => _permissionPermanentlyDenied;

  void clearError() {
    _lastErrorCode = null;
    _lastErrorPermanent = false;
    _permissionDenied = false;
    _permissionPermanentlyDenied = false;
    notifyListeners();
  }

  /// [onError] runs when the listen fails after it started, including when it
  /// ends without having heard anything.
  Future<VoiceSearchStartResult> startListening({
    required String localeCode,
    required VoiceSearchTextListener onText,
    VoidCallback? onError,
  }) async {
    // A second tap before the first listen has started would hand the plugin
    // two overlapping listen calls. On macOS each one builds its own audio
    // engine on a separate thread and the second frees the first's input node
    // while it is still being read, which crashes the app.
    if (_isListening || _isStarting) {
      return VoiceSearchStartResult.listeningStarted;
    }
    _isStarting = true;
    try {
      return await _startListening(
        localeCode: localeCode,
        onText: onText,
        onError: onError,
      );
    } finally {
      _isStarting = false;
    }
  }

  Future<VoiceSearchStartResult> _startListening({
    required String localeCode,
    required VoiceSearchTextListener onText,
    VoidCallback? onError,
  }) async {
    _lastErrorCode = null;
    _lastErrorPermanent = false;
    _permissionDenied = false;
    _permissionPermanentlyDenied = false;

    final ready = await _ensureReady();
    if (!ready) {
      if (_permissionPermanentlyDenied) {
        return VoiceSearchStartResult.permissionDeniedPermanently;
      }
      if (_permissionDenied) {
        return VoiceSearchStartResult.permissionDenied;
      }
      return VoiceSearchStartResult.unavailable;
    }

    // The plugin is one instance for the whole app and only takes listeners on
    // its first initialize, so each listen points them back at this controller.
    _speechToText
      ..statusListener = _onStatus
      ..errorListener = _onError;
    _onListenError = onError;
    forgetSilence();
    _awaitingAnswer = true;
    try {
      await _speechToText.listen(
        localeId: localeCode,
        listenFor: const Duration(seconds: 30),
        pauseFor: const Duration(seconds: 3),
        listenOptions: stt.SpeechListenOptions(
          partialResults: true,
          cancelOnError: true,
          listenMode: stt.ListenMode.dictation,
          autoPunctuation: false,
          enableHapticFeedback: false,
        ),
        onResult: (result) {
          final words = result.recognizedWords.trim();
          if (words.isEmpty) return;
          forgetSilence();
          availability
            .._heard = true
            .._silentInRow = 0;
          onText(words, isFinal: result.finalResult);
        },
      );
      _setListening(true);
      return VoiceSearchStartResult.listeningStarted;
    } catch (_) {
      forgetSilence();
      _setError(code: 'speech_listen_failed', permanent: false);
      return VoiceSearchStartResult.failed;
    }
  }

  /// Ends the wait for an answer, so silence isn't reported.
  void forgetSilence() {
    _awaitingAnswer = false;
    _silenceTimer?.cancel();
  }

  Future<void> stopListening() async {
    availability._silentInRow = 0;
    forgetSilence();
    if (!_isListening) return;
    try {
      await _speechToText.stop();
    } catch (_) {}
    _setListening(false);
  }

  Future<void> cancelListening() async {
    forgetSilence();
    try {
      await _speechToText.cancel();
    } catch (_) {}
    _setListening(false);
  }

  Future<bool> _ensureReady() async {
    if (_isReady) return true;
    if (_isInitializing) return false;

    final permission = await _ensureMicrophonePermission();
    if (permission != _MicrophonePermissionState.granted) {
      _permissionDenied = permission == _MicrophonePermissionState.denied;
      _permissionPermanentlyDenied =
          permission == _MicrophonePermissionState.permanentlyDenied;
      _setError(
        code: _permissionPermanentlyDenied
            ? 'permission_permanently_denied'
            : 'permission_denied',
        permanent: _permissionPermanentlyDenied,
      );
      return false;
    }

    _isInitializing = true;
    notifyListeners();
    bool available;
    try {
      available = await _speechToText.initialize();
    } catch (_) {
      // Android throws when the device has no speech recognizer.
      available = false;
    }
    _isInitializing = false;
    _isReady = available;
    if (!available) {
      _setError(code: 'speech_unavailable', permanent: false);
    }
    notifyListeners();
    return available;
  }

  Future<_MicrophonePermissionState> _ensureMicrophonePermission() async {
    if (!PlatformDetection.isAndroid && !PlatformDetection.isIOS) {
      return _MicrophonePermissionState.granted;
    }

    final currentStatus = await Permission.microphone.status;
    if (currentStatus.isGranted) {
      return _MicrophonePermissionState.granted;
    }

    if (currentStatus.isPermanentlyDenied ||
        currentStatus.isRestricted ||
        currentStatus.isLimited) {
      return _MicrophonePermissionState.permanentlyDenied;
    }

    final requested = await Permission.microphone.request();
    if (requested.isGranted) {
      return _MicrophonePermissionState.granted;
    }
    if (requested.isPermanentlyDenied ||
        requested.isRestricted ||
        requested.isLimited) {
      return _MicrophonePermissionState.permanentlyDenied;
    }
    return _MicrophonePermissionState.denied;
  }

  void _onStatus(String status) {
    // Windows also reports sound starting and stopping while it listens.
    if (status == stt.SpeechToText.listeningStatus) {
      _setListening(true);
    } else if (status == stt.SpeechToText.notListeningStatus ||
        status == stt.SpeechToText.doneStatus) {
      _setListening(false);
    }
  }

  void _onError(SpeechRecognitionError error) {
    forgetSilence();
    availability._silentInRow = 0;
    _setError(code: error.errorMsg, permanent: error.permanent);
    _setListening(false);
    _onListenError?.call();
  }

  void _setListening(bool value) {
    if (_isListening == value) return;
    _isListening = value;
    if (!value && _awaitingAnswer) {
      _silenceTimer = Timer(_lateAnswer, () {
        forgetSilence();
        availability._silent();
        _setError(code: nothingHeard, permanent: false);
        _onListenError?.call();
      });
    }
    notifyListeners();
  }

  void _setError({
    required String code,
    required bool permanent,
    bool notify = true,
  }) {
    _lastErrorCode = code;
    _lastErrorPermanent = permanent;
    if (isBrokenCode(code)) availability._markBroken();
    if (notify) {
      notifyListeners();
    }
  }

  @override
  void dispose() {
    // A newer controller may already have taken the listeners.
    if (_speechToText.statusListener == _onStatus) {
      _speechToText
        ..statusListener = null
        ..errorListener = null;
    }
    forgetSilence();
    _speechToText.cancel();
    super.dispose();
  }
}
