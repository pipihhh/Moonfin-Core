import 'package:custom_tv_text_field/custom_tv_text_field.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:jellyfin_preference/jellyfin_preference.dart';
import 'package:moonfin/data/services/voice_search_controller.dart';
import 'package:moonfin/l10n/app_localizations.dart';
import 'package:moonfin/ui/util/tv_keyboard_inputs.dart';
import 'package:moonfin/util/platform_detection.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _platform = MethodChannel('org.moonfin.androidtv/platform');
const _permissions = MethodChannel('flutter.baseflow.com/permissions/methods');
const _speech = MethodChannel('plugin.csdcorp.com/speech_to_text');

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();

  void answer(
    MethodChannel channel,
    Future<Object?> Function(MethodCall call)? handler,
  ) => binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, handler);

  void onAndroidTv() {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    PlatformDetection.setInterfaceLayout(InterfaceLayout.tv);
  }

  late PreferenceStore store;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    store = PreferenceStore();
    await store.init();
    GetIt.instance.registerSingleton<PreferenceStore>(store);
  });

  tearDown(() async {
    await GetIt.instance.reset();
    debugDefaultTargetPlatformOverride = null;
    PlatformDetection.setInterfaceLayout(InterfaceLayout.automatic);
    CustomTVTextField.usesSystemKeyboard = () => false;
    CustomKeyboard.resetInputs();
    VoiceSearchController.availability.reset();
    for (final channel in [_platform, _permissions, _speech]) {
      answer(channel, null);
    }
  });

  test('only a TV layout takes typing away from the system keyboard', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    await setUpTvKeyboard();

    expect(CustomTVTextField.usesSystemKeyboard(), isTrue);
    PlatformDetection.setInterfaceLayout(InterfaceLayout.tv);
    expect(CustomTVTextField.usesSystemKeyboard(), isFalse);
    expect(CustomKeyboard.phone, isNotNull);
  });

  test('a computer keeps its own keyboard in the TV layout', () async {
    for (final platform in [
      TargetPlatform.windows,
      TargetPlatform.macOS,
      TargetPlatform.linux,
    ]) {
      debugDefaultTargetPlatformOverride = platform;
      PlatformDetection.setInterfaceLayout(InterfaceLayout.tv);

      await setUpTvKeyboard();

      expect(PlatformDetection.isTV, isTrue);
      expect(CustomTVTextField.usesSystemKeyboard(), isTrue, reason: '$platform');
      expect(CustomKeyboard.voice, isNull, reason: '$platform');
    }
  });

  Future<void> pumpKeyboard(WidgetTester tester) async {
    final controller = KeyboardController()..show();
    final focusNode = FocusNode();
    addTearDown(controller.dispose);
    addTearDown(focusNode.dispose);
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(
          body: CustomKeyboard(
            keyboardController: controller,
            focusNode: focusNode,
            inputPurpose: InputPurpose.search,
          ),
        ),
      ),
    );
  }

  testWidgets('a TV with no speech recognizer has no microphone key', (
    tester,
  ) async {
    onAndroidTv();
    answer(_platform, (call) async => false);
    await setUpTvKeyboard();

    await pumpKeyboard(tester);

    expect(CustomKeyboard.voice, isNull);
    expect(find.byIcon(Icons.mic_none_rounded), findsNothing);
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('a TV with a recognizer has the microphone key, which says why '
      'it could not listen', (tester) async {
    onAndroidTv();
    answer(_platform, (call) async => call.method == 'hasSpeechRecognizer');
    // Permission 7 is the microphone, and status 0 is denied.
    answer(
      _permissions,
      (call) async => call.method == 'requestPermissions' ? {7: 0} : 0,
    );
    await setUpTvKeyboard();
    await pumpKeyboard(tester);
    expect(find.byIcon(Icons.mic_none_rounded), findsOneWidget);
    final context = tester.element(find.byType(CustomKeyboard));
    final l10n = AppLocalizations.of(context);
    final errors = <String>[];
    Future<void> start() => CustomKeyboard.voice!.start(
      context: context,
      onText: (_) {},
      onError: errors.add,
    );

    await start();
    answer(_permissions, (call) async => 1);
    answer(_speech, (call) async => false);
    await start();

    expect(errors, [
      l10n.voiceSearchPermissionRequired,
      l10n.voiceNotWorkingUsePhone,
    ]);
    debugDefaultTargetPlatformOverride = null;
  });

  group('on a TV whose recognizer is there', () {
    const codec = StandardMethodCodec();
    late AppLocalizations l10n;
    late List<String> heard;
    late List<String> errors;

    Future<void> native(String method, Object argument) => binding
        .defaultBinaryMessenger
        .handlePlatformMessage(
          _speech.name,
          codec.encodeMethodCall(MethodCall(method, argument)),
          (_) {},
        );

    /// Answers like the Android plugin, which reports the end of listening
    /// itself and leaves the recognizer to answer or not.
    Future<void> startListening(WidgetTester tester) async {
      onAndroidTv();
      answer(_platform, (call) async => true);
      answer(_permissions, (call) async => 1);
      answer(_speech, (call) async {
        if (call.method == 'listen') await native('notifyStatus', 'listening');
        if (call.method == 'stop') {
          await native('notifyStatus', 'notListening');
          await native('notifyStatus', 'doneNoResult');
        }
        return true;
      });
      await setUpTvKeyboard();
      await pumpKeyboard(tester);
      final context = tester.element(find.byType(CustomKeyboard));
      l10n = AppLocalizations.of(context);
      heard = [];
      errors = [];
      await CustomKeyboard.voice!.start(
        context: context,
        onText: heard.add,
        onError: errors.add,
      );
      expect(CustomKeyboard.voice!.isListening, isTrue);
    }

    Future<void> wait(WidgetTester tester, int seconds) async {
      await tester.pump(Duration(seconds: seconds));
      await tester.pump();
    }

    Future<void> say(String words) => native(
      'textRecognition',
      '{"alternates":[{"recognizedWords":"$words","confidence":1}],'
          '"resultType":2}',
    );

    Future<void> failWith(WidgetTester tester, String code) async {
      await native('notifyError', '{"errorMsg":"$code","permanent":true}');
      await wait(tester, 40);
    }

    for (final code in [
      'error_client',
      'error_server',
      'error_server_disconnected',
      'error_language_not_supported',
      'error_language_unavailable',
      'error_permission',
      'error_unknown (14)',
    ]) {
      testWidgets('$code points to the phone', (tester) async {
        await startListening(tester);
        await failWith(tester, code);

        expect(errors, [l10n.voiceNotWorkingUsePhone]);
        debugDefaultTargetPlatformOverride = null;
      });
    }

    for (final (code, message) in [
      ('error_no_match', (AppLocalizations l) => l.voiceSearchNoMatch),
      (
        'error_speech_timeout',
        (AppLocalizations l) => l.voiceSearchNoSpeechDetected,
      ),
      ('error_network', (AppLocalizations l) => l.voiceSearchNeedsInternet),
      ('error_busy', (AppLocalizations l) => l.voiceSearchServiceBusy),
    ]) {
      testWidgets('$code keeps its own message', (tester) async {
        await startListening(tester);
        await failWith(tester, code);

        expect(errors, [message(l10n)]);
        debugDefaultTargetPlatformOverride = null;
      });
    }

    testWidgets('an error after it stopped at a pause is the only message', (
      tester,
    ) async {
      await startListening(tester);
      for (final code in ['error_client', 'error_speech_timeout']) {
        await wait(tester, 3);
        expect(CustomKeyboard.voice!.isListening, isFalse);
        await failWith(tester, code);
        final context = tester.element(find.byType(CustomKeyboard));
        await CustomKeyboard.voice!.start(
          context: context,
          onText: heard.add,
          onError: errors.add,
        );
      }
      await CustomKeyboard.voice!.stop();
      await wait(tester, 40);

      expect(errors, [
        l10n.voiceNotWorkingUsePhone,
        l10n.voiceSearchNoSpeechDetected,
      ]);
      debugDefaultTargetPlatformOverride = null;
    });

    testWidgets('a listen that throws points to the phone', (tester) async {
      await startListening(tester);
      await CustomKeyboard.voice!.stop();
      answer(_speech, (call) async => throw PlatformException(code: 'no'));
      final context = tester.element(find.byType(CustomKeyboard));
      await CustomKeyboard.voice!.start(
        context: context,
        onText: heard.add,
        onError: errors.add,
      );
      await wait(tester, 40);

      expect(errors, [l10n.voiceNotWorkingUsePhone]);
      debugDefaultTargetPlatformOverride = null;
    });

    testWidgets('a recognizer that never answers stops listening and says '
        'nothing was heard', (tester) async {
      await startListening(tester);
      await wait(tester, 3);
      expect(CustomKeyboard.voice!.isListening, isFalse);
      expect(errors, isEmpty);
      await wait(tester, 3);

      expect(errors, [l10n.voiceNothingHeardUsePhone]);
      debugDefaultTargetPlatformOverride = null;
    });

    testWidgets('words that come after it stopped count as heard', (
      tester,
    ) async {
      await startListening(tester);
      await wait(tester, 3);
      await say('dune');
      await wait(tester, 40);

      expect(heard, ['dune']);
      expect(errors, isEmpty);
      debugDefaultTargetPlatformOverride = null;
    });

    testWidgets('stopping it says nothing', (tester) async {
      await startListening(tester);
      await CustomKeyboard.voice!.stop();
      await wait(tester, 40);

      expect(errors, isEmpty);
      debugDefaultTargetPlatformOverride = null;
    });

    for (final during in [true, false]) {
      testWidgets('typing ${during ? 'while' : 'just after'} it listens keeps '
          'the silence quiet', (tester) async {
        await startListening(tester);
        await CustomKeyboard.voice!.stop();
        await tester.tap(find.byIcon(Icons.mic_none_rounded));
        await tester.pump();
        if (!during) await wait(tester, 3);
        await tester.tap(find.text('a'));
        await tester.pump();
        await wait(tester, 40);

        expect(CustomKeyboard.voice!.isListening, isFalse);
        expect(find.text(l10n.voiceNothingHeardUsePhone), findsNothing);
        debugDefaultTargetPlatformOverride = null;
      });
    }

    testWidgets('the silence shows in the keyboard', (tester) async {
      await startListening(tester);
      await CustomKeyboard.voice!.stop();
      await tester.tap(find.byIcon(Icons.mic_none_rounded));
      await tester.pump();
      await wait(tester, 3);
      await wait(tester, 3);

      expect(find.text(l10n.voiceNothingHeardUsePhone), findsOneWidget);
      debugDefaultTargetPlatformOverride = null;
    });
  });
}
