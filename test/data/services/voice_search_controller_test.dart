import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moonfin/data/services/voice_search_controller.dart';
import 'package:moonfin/util/platform_detection.dart';
import 'package:speech_to_text/speech_recognition_error.dart';
import 'package:speech_to_text/speech_recognition_result.dart';
import 'package:speech_to_text/speech_to_text.dart' as stt;

/// Stands in for the plugin, one instance shared by every controller like the
/// real singleton.
class _FakeSpeech extends Fake implements stt.SpeechToText {
  @override
  stt.SpeechStatusListener? statusListener;

  @override
  stt.SpeechErrorListener? errorListener;

  int listenCalls = 0;
  stt.SpeechResultListener? onResult;

  /// When set, listen waits for it, like the plugin while it sets up audio.
  Future<void>? listenGate;

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      switch (invocation.memberName) {
        #initialize => Future<bool>.value(true),
        #listen => () {
          listenCalls++;
          onResult =
              invocation.namedArguments[#onResult] as stt.SpeechResultListener?;
          return listenGate ?? Future<void>.value();
        }(),
        #stop || #cancel => Future<void>.value(),
        _ => super.noSuchMethod(invocation),
      };
}

Future<VoiceSearchStartResult> _listen(
  VoiceSearchController controller, {
  void Function()? onError,
}) => controller.startListening(
  localeCode: 'en_US',
  onText: (_, {required isFinal}) {},
  onError: onError,
);

const _permissions = MethodChannel(
  'flutter.baseflow.com/permissions/methods',
);

/// An Android TV whose microphone permission is granted.
void _onTv() {
  debugDefaultTargetPlatformOverride = TargetPlatform.android;
  PlatformDetection.setInterfaceLayout(InterfaceLayout.tv);
  TestWidgetsFlutterBinding.ensureInitialized();
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  messenger.setMockMethodCallHandler(_permissions, (_) async => 1);
  addTearDown(() => messenger.setMockMethodCallHandler(_permissions, null));
}

void main() {
  // Windows skips the mobile permission prompt and is where the sound
  // statuses come from.
  setUp(() => debugDefaultTargetPlatformOverride = TargetPlatform.windows);
  tearDown(() {
    debugDefaultTargetPlatformOverride = null;
    PlatformDetection.setInterfaceLayout(InterfaceLayout.automatic);
    VoiceSearchController.availability.reset();
  });

  test(
    'a later controller still hears the end of listening and errors',
    () async {
      final speech = _FakeSpeech();
      final first = VoiceSearchController(speechToText: speech);
      await _listen(first);
      first.dispose();
      expect(speech.statusListener, isNull);

      final second = VoiceSearchController(speechToText: speech);
      var errors = 0;
      expect(
        await _listen(second, onError: () => errors++),
        VoiceSearchStartResult.listeningStarted,
      );
      expect(second.isListening, isTrue);

      speech.statusListener!(stt.SpeechToText.doneStatus);
      expect(second.isListening, isFalse);

      await _listen(second, onError: () => errors++);
      speech.errorListener!(SpeechRecognitionError('error_no_match', false));
      expect(second.isListening, isFalse);
      expect(second.lastErrorCode, 'error_no_match');
      expect(errors, 1);
    },
  );

  test('sound statuses keep the mic listening until it stops', () async {
    final speech = _FakeSpeech();
    final controller = VoiceSearchController(speechToText: speech);
    await _listen(controller);

    speech.statusListener!('soundDetected');
    speech.statusListener!('soundEnded');
    expect(controller.isListening, isTrue);

    speech.statusListener!(stt.SpeechToText.notListeningStatus);
    expect(controller.isListening, isFalse);
  });

  test('a second tap while listen is starting does not listen twice', () async {
    final speech = _FakeSpeech();
    final gate = Completer<void>();
    speech.listenGate = gate.future;
    final controller = VoiceSearchController(speechToText: speech);

    final first = _listen(controller);
    // Let the first tap get through initialize and into listen.
    await Future<void>.delayed(Duration.zero);
    final second = _listen(controller);
    gate.complete();

    expect(await first, VoiceSearchStartResult.listeningStarted);
    expect(await second, VoiceSearchStartResult.listeningStarted);
    expect(speech.listenCalls, 1);
    expect(controller.isListening, isTrue);
  });

  test('a Fire TV has no voice search', () {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    addTearDown(() => PlatformDetection.setMediaCodecCapabilities(null));
    PlatformDetection.setMediaCodecCapabilities({'deviceModel': 'AFTKM'});
    expect(VoiceSearchController.availability.value, isFalse);

    PlatformDetection.setMediaCodecCapabilities({'deviceModel': 'Chromecast'});
    expect(VoiceSearchController.availability.value, isTrue);
  });

  test('off a TV a passing error keeps the mic', () async {
    final speech = _FakeSpeech();
    final controller = VoiceSearchController(speechToText: speech);

    for (final code in ['error_server', 'error_unknown (1101)']) {
      await _listen(controller);
      speech.errorListener!(SpeechRecognitionError(code, true));
    }

    expect(VoiceSearchController.availability.value, isTrue);
  });

  test('a recognizer that fails leaves every mic on a TV without one', () async {
    _onTv();
    var changes = 0;
    void count() => changes++;
    VoiceSearchController.availability.addListener(count);
    addTearDown(
      () => VoiceSearchController.availability.removeListener(count),
    );
    final speech = _FakeSpeech();
    final controller = VoiceSearchController(speechToText: speech);

    await _listen(controller);
    speech.errorListener!(SpeechRecognitionError('error_no_match', true));
    expect(VoiceSearchController.availability.value, isTrue);

    await _listen(controller);
    speech.errorListener!(SpeechRecognitionError('error_server', true));
    expect(VoiceSearchController.availability.value, isFalse);
    expect(changes, 1);
  });

  test('nothing answering for the recognizer keeps the mic', () async {
    TestWidgetsFlutterBinding.ensureInitialized();
    debugDefaultTargetPlatformOverride = TargetPlatform.android;

    await VoiceSearchController.availability.check();

    expect(VoiceSearchController.availability.value, isTrue);
  });

  test('an Android device is asked for its recognizer once', () async {
    TestWidgetsFlutterBinding.ensureInitialized();
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    const platform = MethodChannel('org.moonfin.androidtv/platform');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    var asked = 0;
    messenger.setMockMethodCallHandler(platform, (call) async {
      asked++;
      return false;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(platform, null));

    await VoiceSearchController.availability.check();
    await VoiceSearchController.availability.check();

    expect(asked, 1);
    expect(VoiceSearchController.availability.value, isFalse);
  });

  testWidgets('two silent listens in a row end voice on a TV only if nothing was ever '
      'heard', (tester) async {
    _onTv();
    final speech = _FakeSpeech();
    final controller = VoiceSearchController(speechToText: speech);
    Future<void> silent() async {
      await _listen(controller);
      speech.statusListener!(stt.SpeechToText.doneStatus);
      await tester.pump(const Duration(seconds: 3));
    }

    await silent();
    expect(VoiceSearchController.availability.value, isTrue);
    await _listen(controller);
    await controller.stopListening();
    await silent();
    expect(VoiceSearchController.availability.value, isTrue);
    await silent();
    expect(VoiceSearchController.availability.value, isFalse);

    VoiceSearchController.availability.reset();
    await _listen(controller);
    speech.onResult!(
      SpeechRecognitionResult([
        SpeechRecognitionWords('dune', null, 1),
      ], ResultType.finalResult.value),
    );
    await silent();
    await silent();
    expect(VoiceSearchController.availability.value, isTrue);
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('silence off a TV keeps the mic', (tester) async {
    final speech = _FakeSpeech();
    final controller = VoiceSearchController(speechToText: speech);

    for (var i = 0; i < 3; i++) {
      await _listen(controller);
      speech.statusListener!(stt.SpeechToText.doneStatus);
      await tester.pump(const Duration(seconds: 3));
      expect(controller.lastErrorCode, VoiceSearchController.nothingHeard);
    }

    expect(VoiceSearchController.availability.value, isTrue);
    debugDefaultTargetPlatformOverride = null;
  });
}

