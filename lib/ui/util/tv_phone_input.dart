import 'dart:async';

import 'package:custom_tv_text_field/custom_tv_text_field.dart';
import 'package:flutter/widgets.dart';
import 'package:get_it/get_it.dart';
import 'package:jellyfin_preference/jellyfin_preference.dart';

import '../../auth/repositories/session_repository.dart';
import '../../data/services/phone_input_server.dart';
import '../../l10n/app_localizations.dart';
import '../../util/lan_address.dart';
import '../widgets/phone_input_page.dart';

/// Typing on this TV and moving around it from a phone. The page the phone
/// opens is served for as long as Moonfin is on screen, always at the same
/// address, so scanning the code once is enough. The keyboard that is open gets
/// what's typed there.
class TvPhoneInput extends ChangeNotifier
    with WidgetsBindingObserver
    implements KeyboardPhone {
  TvPhoneInput({this.port = PhoneInputServer.defaultPort}) {
    WidgetsBinding.instance.addObserver(this);
    final state = WidgetsBinding.instance.lifecycleState;
    if (state == null || state == AppLifecycleState.resumed) _resume();
  }

  /// The secret part of the address. Anyone on the network who has it can control
  /// this TV, so it stays on this device and out of the synced settings.
  @visibleForTesting
  static const tokenKey = 'phone_input_token';

  /// The words on the phone's page. The app keeps them in its language.
  static AppLocalizations l10n = lookupAppLocalizations(const Locale('en'));

  /// Null where fields use the system's own keyboard.
  static TvPhoneInput? get current {
    final phone = CustomKeyboard.phone;
    return phone is TvPhoneInput && !CustomTVTextField.usesSystemKeyboard()
        ? phone
        : null;
  }

  final int port;

  /// Null until the code has been shown once, as no phone knows the address.
  PhoneInputServer? _server;
  ({
    String Function() readText,
    ValueChanged<String> onText,
    VoidCallback onSubmit,
  })?
  _field;
  Object? _attached;
  String? _url;
  bool _failed = false;

  /// The address for the code, null until it's known.
  String? get url => _url;

  /// Whether no phone can reach this TV.
  bool get failed => _failed;

  bool get phoneConnected => _server?.phoneConnected ?? false;

  PreferenceStore get _store => GetIt.instance<PreferenceStore>();

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    switch (state) {
      case AppLifecycleState.resumed:
        _resume();
      case AppLifecycleState.paused:
      case AppLifecycleState.detached:
        unawaited(_server?.close());
      case AppLifecycleState.inactive:
      case AppLifecycleState.hidden:
    }
  }

  void _resume() {
    if (CustomTVTextField.usesSystemKeyboard()) return;
    final token = _store.getString(tokenKey);
    if (token != null) unawaited(_start(token));
  }

  /// Gets [url] ready for the code. The first time makes the address up.
  Future<void> prepareCode() {
    var token = _store.getString(tokenKey);
    if (token == null) {
      token = PhoneInputServer.newToken();
      unawaited(_store.setString(tokenKey, token));
    }
    return _start(token);
  }

  Future<void> _start(String token) async {
    final server = _server ??= PhoneInputServer(
      token: token,
      strings: _strings,
      onPhoneChanged: notifyListeners,
      onKey: _press,
    );
    _attach();
    String? url;
    try {
      await server.start(port: port);
      // The TV can be on another network than the last time.
      final open = server.port;
      if (open != null) url = (await lanUrls(open, server.path)).firstOrNull;
    } catch (_) {
      // The code's page is the only place that says so.
    }
    _url = url;
    _failed = url == null;
    notifyListeners();
  }

  PhoneInputStrings _strings() => PhoneInputStrings(
    title: l10n.phoneInputTitle,
    idleTitle: l10n.phoneInputIdleTitle,
    idleHint: l10n.phoneInputIdleHint,
    placeholder: l10n.phoneInputPlaceholder,
    submitLabel: l10n.done,
    clearLabel: l10n.clear,
    connectedLabel: l10n.phoneInputConnectedToTv,
    lostMessage: l10n.phoneInputLost,
    upLabel: l10n.moveUp,
    downLabel: l10n.moveDown,
    leftLabel: l10n.scrollLeft,
    rightLabel: l10n.scrollRight,
    selectLabel: l10n.ok,
    backLabel: l10n.back,
    homeLabel: l10n.home,
  );

  void _press(PhoneKey key) => unawaited(
    GetIt.instance<SessionRepository>().pressPhoneKey(switch (key) {
      PhoneKey.up => 'moveup',
      PhoneKey.down => 'movedown',
      PhoneKey.left => 'moveleft',
      PhoneKey.right => 'moveright',
      PhoneKey.select => 'select',
      PhoneKey.back => 'back',
      PhoneKey.home => 'gohome',
    }),
  );

  void _attach() {
    final field = _field;
    if (field == null || _attached != null) return;
    _attached = _server?.attach(
      readText: field.readText,
      onText: (text) {
        GetIt.instance<SessionRepository>().notePhoneTyping();
        field.onText(text);
      },
      onSubmit: () {
        GetIt.instance<SessionRepository>().notePhoneTyping();
        field.onSubmit();
      },
    );
  }

  @override
  void open({
    required String Function() readText,
    required ValueChanged<String> onText,
    required VoidCallback onSubmit,
  }) {
    close();
    _field = (readText: readText, onText: onText, onSubmit: onSubmit);
    _attach();
  }

  @override
  void close() {
    _field = null;
    if (_attached case final attached?) _server?.detach(attached);
    _attached = null;
  }

  @override
  Widget buildPage(BuildContext context) => PhoneInputPage(phone: this);

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    unawaited(_server?.close());
    super.dispose();
  }
}
