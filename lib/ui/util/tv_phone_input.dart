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
/// opens is served from launch until Moonfin is closed, always at the same
/// address, so scanning the code once is enough. The keyboard that is open gets
/// what's typed there.
class TvPhoneInput extends ChangeNotifier
    with WidgetsBindingObserver
    implements KeyboardPhone {
  TvPhoneInput({this.port = PhoneInputServer.defaultPort}) {
    WidgetsBinding.instance.addObserver(this);
    final state = WidgetsBinding.instance.lifecycleState;
    if (state != null) didChangeAppLifecycleState(state);
  }

  /// The secret part of the address. Anyone on the network who has it can control
  /// this TV, so it stays on this device and out of the synced settings.
  @visibleForTesting
  static const tokenKey = 'phone_input_token';

  /// The port that was free when [port] wasn't. Phones know the page by it.
  @visibleForTesting
  static const portKey = 'phone_input_port';

  static const _retryAfter = Duration(seconds: 5);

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

  PhoneInputServer? _server;

  /// Null while Android runs the app without a screen, for its media service.
  /// The page has nothing to control until there is one.
  AppLifecycleState? _state;
  bool _serving = false;
  Timer? _retry;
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

  /// A dialog of the system on top leaves the app in front.
  bool get _inFront =>
      _state == AppLifecycleState.resumed ||
      _state == AppLifecycleState.inactive;

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _state = state;
    if (state == AppLifecycleState.detached) {
      _stop();
    } else if (!_serving || state == AppLifecycleState.resumed) {
      if (!CustomTVTextField.usesSystemKeyboard()) unawaited(start());
    }
  }

  void _stop() {
    _serving = false;
    _retry?.cancel();
    unawaited(_server?.close());
  }

  String _token() {
    var token = _store.getString(tokenKey);
    if (token == null) {
      token = PhoneInputServer.newToken();
      unawaited(_store.setString(tokenKey, token));
    }
    return token;
  }

  /// Makes sure the page answers and [url] is right, and keeps trying until
  /// then.
  Future<void> start() async {
    _serving = true;
    final server = _server ??= PhoneInputServer(
      token: _token(),
      strings: _strings,
      onPhoneChanged: notifyListeners,
      onKey: _press,
      inFront: () => _inFront,
    );
    _attach();
    final wanted = _store.getInt(portKey) ?? port;
    String? url;
    try {
      await server.start(port: wanted);
      final open = server.port;
      if (open != null) {
        if (open != wanted) unawaited(_store.setInt(portKey, open));
        // The TV can be on another network than the last time.
        url = (await lanUrls(open, server.path)).firstOrNull;
      }
    } catch (_) {
      // The code's page is the only place that says so.
    }
    if (!_serving) return;
    _url = url;
    _failed = url == null;
    _retry?.cancel();
    if (_failed) _retry = Timer(_retryAfter, start);
    notifyListeners();
  }

  PhoneInputStrings _strings() => PhoneInputStrings(
    title: l10n.phoneInputTitle,
    idleTitle: l10n.phoneInputIdleTitle,
    idleHint: l10n.phoneInputIdleHint,
    awayTitle: l10n.phoneInputAwayTitle,
    awayHint: l10n.phoneInputAwayHint,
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
    _stop();
    super.dispose();
  }
}
