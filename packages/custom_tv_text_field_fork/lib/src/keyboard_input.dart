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

  /// False once the recognizer has failed, which leaves the key out of the
  /// keyboards opened after that.
  bool get isAvailable;

  /// [onText] gets everything heard so far each time. [onError] gets a message
  /// to show.
  Future<void> start({
    required BuildContext context,
    required ValueChanged<String> onText,
    required ValueChanged<String> onError,
  });

  Future<void> stop();
}

/// Typing from a phone. The app supplies it, and one keyboard uses it at a
/// time: a second one opening closes it for the first.
abstract class KeyboardPhone {
  /// Called when a keyboard that allows phone input opens, which can be while
  /// widgets are being built. [readText] gives the field's text now, and
  /// [onText] takes all of it each time the phone changes it.
  void open({
    required String Function() readText,
    required ValueChanged<String> onText,
    required VoidCallback onSubmit,
  });

  /// What the phone key shows, over the whole screen.
  Widget buildPage(BuildContext context);

  /// Called when that keyboard closes, however it closes.
  void close();
}
