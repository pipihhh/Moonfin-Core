import 'package:flutter/widgets.dart';

/// Turns typed letters into other text, such as pinyin into Chinese. The app
/// supplies it, and the keyboard shows [candidates] above its keys.
abstract class TextComposer {
  bool get isComposing;

  /// What the field shows in place of the text still being composed.
  String get composing;

  List<String> get candidates;

  /// False when [letter] isn't one it composes with, so it's typed as it is.
  bool type(String letter);

  void backspace();

  /// The finished text once nothing is left to compose, null while there is.
  String? choose(int index);

  void reset();
}

/// Speech for the keyboard's microphone key. The app supplies it on devices
/// with a recognizer.
abstract class KeyboardVoice implements Listenable {
  bool get isListening;

  /// [onText] gets everything heard so far each time. [onError] gets a message
  /// to show.
  Future<void> start({
    required BuildContext context,
    required ValueChanged<String> onText,
    required ValueChanged<String> onError,
  });

  Future<void> stop();
}

/// Builds what the phone key opens: a page the phone reaches, which sends back
/// all of the field's text each time through [onText].
typedef KeyboardPhonePageBuilder =
    Widget Function(
      BuildContext context, {
      required String text,
      required ValueChanged<String> onText,
      required VoidCallback onSubmit,
    });
