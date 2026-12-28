import 'dart:async';

import 'package:flutter/services.dart';

import '../../platform_detection.dart';
import 'gamepad_key_synthesizer.dart';

/// Sole owner of the native gamepad channel on Android.
///
/// Tells the Activity whether a pad may drive the UI, and turns the stick
/// motion it reports into focus movement.
class AndroidGamepadChannel {
  AndroidGamepadChannel._();

  static const MethodChannel _channel = MethodChannel(
    'org.moonfin.androidtv/gamepad',
  );

  static AndroidStickNavigator? _navigator;
  static bool _installed = false;

  /// Start routing. Safe to call more than once.
  static void ensureInstalled() {
    if (_installed || !PlatformDetection.isAndroid) return;
    _installed = true;
    _channel.setMethodCallHandler(_dispatch);
    _navigator = AndroidStickNavigator();
  }

  /// Tell the native side whether a pad may drive the UI at all. Pad buttons
  /// reach Flutter as real key events on Android, so the gate has to sit in
  /// the Activity, ahead of anything Dart sees.
  static Future<void> setNavigationEnabled(bool enabled) async {
    if (!PlatformDetection.isAndroid) return;
    _navigator?.reset();
    await _channel.invokeMethod('setNavigationEnabled', {'enabled': enabled});
  }

  static Future<dynamic> _dispatch(MethodCall call) async {
    switch (call.method) {
      case 'onNavigate':
        final args = (call.arguments as Map).cast<String, dynamic>();
        _navigator?.handle(
          axis: args['axis'] as String? ?? '',
          direction: args['direction'] as String? ?? 'none',
        );
        return null;
      default:
        return null;
    }
  }
}

/// Turns Android left-stick motion into focus movement.
///
/// Pad buttons and the d-pad already arrive as real key events on Android, so
/// nothing else needs bridging. The analog stick is the one input that comes
/// through as a motion event, invisible to Flutter's key pipeline, so it gets
/// fed to the same synthesizer the desktop path uses.
class AndroidStickNavigator {
  final GamepadKeyRepeater _keys = GamepadKeyRepeater(GamepadKeySynthesizer());
  final Map<String, GamepadNavKey> _heldByAxis = <String, GamepadNavKey>{};

  void handle({required String axis, required String direction}) {
    // Let go of whatever this axis was holding first, so flicking straight
    // from left to right can't strand the left key down.
    final previous = _heldByAxis.remove(axis);
    if (previous != null) _keys.release(previous);

    if (direction == 'none') return;

    final key = switch (direction) {
      'up' => GamepadNavKey.up,
      'down' => GamepadNavKey.down,
      'left' => GamepadNavKey.left,
      'right' => GamepadNavKey.right,
      _ => null,
    };
    if (key == null) return;

    _heldByAxis[axis] = key;
    _keys.press(key);
  }

  /// Drops all held state, so a direction held while pad navigation is
  /// switched can't stay logically pressed.
  void reset() {
    _heldByAxis.clear();
    _keys.releaseAll();
  }
}
