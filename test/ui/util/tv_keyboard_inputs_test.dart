import 'package:custom_tv_text_field/custom_tv_text_field.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moonfin/l10n/app_localizations.dart';
import 'package:moonfin/ui/util/tv_keyboard_inputs.dart';
import 'package:moonfin/util/platform_detection.dart';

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

  tearDown(() {
    debugDefaultTargetPlatformOverride = null;
    PlatformDetection.setInterfaceLayout(InterfaceLayout.automatic);
    CustomTVTextField.usesSystemKeyboard = () => false;
    CustomKeyboard.resetInputs();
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
    expect(CustomKeyboard.phonePageBuilder, isNotNull);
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
      l10n.speechRecognitionUnavailable,
    ]);
    debugDefaultTargetPlatformOverride = null;
  });
}
