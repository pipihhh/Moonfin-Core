import 'dart:async';

import 'package:custom_tv_text_field/custom_tv_text_field.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:pinyin_ime/pinyin_ime.dart';

import '../../data/services/voice_search_controller.dart';
import '../../l10n/app_localizations.dart';
import '../../util/platform_detection.dart';
import '../widgets/phone_input_page.dart';
import 'voice_input_text.dart';

/// Gives the TV keyboard what this device can offer besides its keys: pinyin,
/// typing from a phone and speech. Each key stays hidden without its input.
Future<void> setUpTvKeyboard() async {
  // Apple TV's own keyboard already does Chinese, dictation and a nearby
  // iPhone. Anywhere that isn't a TV has a keyboard of its own too, and so
  // does a computer showing the TV layout.
  CustomTVTextField.usesSystemKeyboard = () =>
      !PlatformDetection.isTV ||
      PlatformDetection.isAppleTV ||
      PlatformDetection.isDesktop;
  if (PlatformDetection.isWeb) return;

  CustomKeyboard.phonePageBuilder =
      (context, {required text, required onText, required onSubmit}) =>
          PhoneInputPage(text: text, onText: onText, onSubmit: onSubmit);

  if (CustomTVTextField.usesSystemKeyboard()) return;
  if (await _hasSpeechRecognizer()) {
    CustomKeyboard.voice = _KeyboardVoiceInput();
  }
  final pinyin = await PinyinEngine.open();
  if (pinyin != null) CustomKeyboard.composer = _PinyinComposer(pinyin);
}

/// Many TVs sold in China ship without one, and the plugin only finds out
/// after asking for the microphone, so Android is asked first.
Future<bool> _hasSpeechRecognizer() async {
  if (!VoiceSearchController.isSupported) return false;
  if (!PlatformDetection.isAndroid) return true;
  try {
    return await const MethodChannel(
          'org.moonfin.androidtv/platform',
        ).invokeMethod<bool>('hasSpeechRecognizer') ??
        false;
  } catch (_) {
    return false;
  }
}

class _PinyinComposer implements TextComposer {
  _PinyinComposer(this._engine);

  final PinyinEngine _engine;

  @override
  bool get isComposing => _engine.isComposing;

  @override
  String get composing => _engine.composing;

  @override
  List<String> get candidates => _engine.candidates;

  @override
  bool type(String letter) => _engine.type(letter);

  @override
  void backspace() => _engine.backspace();

  @override
  String? choose(int index) => _engine.choose(index);

  @override
  void reset() => _engine.reset();
}

class _KeyboardVoiceInput extends VoiceSearchController
    implements KeyboardVoice {
  @override
  Future<void> start({
    required BuildContext context,
    required ValueChanged<String> onText,
    required ValueChanged<String> onError,
  }) async {
    final l10n = AppLocalizations.of(context);
    void fail() => onError(voiceErrorMessage(this, l10n));
    final result = await startListening(
      localeCode: voiceLocaleCode(context),
      onText: (text, {required isFinal}) => onText(text),
      onError: fail,
    );
    if (result != VoiceSearchStartResult.listeningStarted) fail();
  }

  @override
  Future<void> stop() => stopListening();
}
