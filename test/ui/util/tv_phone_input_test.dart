import 'dart:convert';
import 'dart:io';

import 'package:custom_tv_text_field/custom_tv_text_field.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:jellyfin_preference/jellyfin_preference.dart';
import 'package:moonfin/auth/repositories/server_repository.dart';
import 'package:moonfin/auth/repositories/session_repository.dart';
import 'package:moonfin/auth/repositories/user_repository.dart';
import 'package:moonfin/auth/store/authentication_preferences.dart';
import 'package:moonfin/auth/store/authentication_store.dart';
import 'package:moonfin/auth/store/credential_store.dart';
import 'package:moonfin/data/services/media_server_client_factory.dart';
import 'package:moonfin/data/services/phone_input_server.dart';
import 'package:moonfin/data/services/plugin_sync_service.dart';
import 'package:moonfin/data/services/socket_handler.dart';
import 'package:moonfin/l10n/app_localizations.dart';
import 'package:moonfin/ui/navigation/app_router.dart';
import 'package:moonfin/ui/navigation/destinations.dart';
import 'package:moonfin/ui/screensaver/screensaver_controller.dart';
import 'package:moonfin/ui/util/tv_phone_input.dart';
import 'package:moonfin/util/lan_address.dart';
import 'package:playback_core/playback_core.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _RealHttp extends HttpOverrides {}

/// The keys never reach what the repository is built from.
class _FakeAuthStore extends Fake implements AuthenticationStore {}

class _FakeAuthPrefs extends Fake implements AuthenticationPreferences {}

class _FakeCredentialStore extends Fake implements CredentialStore {}

class _FakeClientFactory extends Fake implements MediaServerClientFactory {}

class _FakeSocketHandler extends Fake implements SocketHandler {}

class _FakeServerRepository extends Fake implements ServerRepository {}

class _FakeUserRepository extends Fake implements UserRepository {}

class _FakePluginSyncService extends Fake implements PluginSyncService {}

class _FakeManager extends Fake implements PlaybackManager {
  int stops = 0;

  bool broken = false;

  @override
  PlayerBackend? get backend => broken ? throw StateError('broken') : null;

  @override
  Future<void> stop({bool userInitiated = true}) async => stops++;
}

class _FakeScreensaver extends Fake implements ScreensaverController {
  int dismissals = 0;
  int interactions = 0;

  @override
  bool dismissIfVisible() {
    dismissals++;
    return true;
  }

  @override
  void notifyInteraction() => interactions++;
}

void main() {
  late PreferenceStore store;
  late int port;
  late _FakeManager manager;
  late SessionRepository session;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    store = PreferenceStore();
    await store.init();
    manager = _FakeManager();
    session = SessionRepository(
      _FakeAuthStore(),
      _FakeAuthPrefs(),
      _FakeCredentialStore(),
      _FakeClientFactory(),
      _FakeSocketHandler(),
      _FakeServerRepository(),
      _FakeUserRepository(),
      _FakePluginSyncService(),
    );
    GetIt.instance
      ..registerSingleton<PreferenceStore>(store)
      ..registerSingleton<PlaybackManager>(manager)
      ..registerSingleton<SessionRepository>(session);
  });

  tearDown(() async {
    CustomKeyboard.resetInputs();
    CustomTVTextField.usesSystemKeyboard = () => false;
    await GetIt.instance.reset();
  });

  Future<bool> isListening() async {
    try {
      (await Socket.connect('127.0.0.1', port)).destroy();
      return true;
    } on SocketException {
      return false;
    }
  }

  Future<void> until(Future<bool> Function() condition) async {
    for (var i = 0; i < 100 && !await condition(); i++) {
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }
    expect(await condition(), isTrue);
  }

  Future<void> aMoment() =>
      Future<void>.delayed(const Duration(milliseconds: 200));

  Future<(int, Map)> send(String path, [Map<String, Object?>? body]) async {
    // The test binding's own client answers everything with a 400.
    final client = _RealHttp().createHttpClient(null);
    final request = await client.open(
      body == null ? 'GET' : 'POST',
      '127.0.0.1',
      port,
      path,
    );
    if (body != null) request.add(utf8.encode(jsonEncode(body)));
    final response = await request.close();
    final answer = await utf8.decodeStream(response);
    client.close();
    return (response.statusCode, answer.isEmpty ? {} : jsonDecode(answer) as Map);
  }

  Future<Map> state() async => (await send('/secret/state')).$2;

  /// Runs [body] with real sockets, on a port nothing else uses.
  Future<void> withPhone(
    WidgetTester tester,
    Future<void> Function(TvPhoneInput phone) body, {
    String? token = 'secret',
  }) => tester.runAsync(() async {
    if (token != null) await store.setString(TvPhoneInput.tokenKey, token);
    final socket = await ServerSocket.bind(InternetAddress.anyIPv4, 0);
    port = socket.port;
    await socket.close();
    final phone = TvPhoneInput(port: port);
    CustomKeyboard.phone = phone;
    await body(phone);
    await tester.pumpWidget(const SizedBox());
    await aMoment();
    phone.dispose();
    await until(() async => !await isListening());
  });

  Widget keyboards(Map<KeyboardController, InputPurpose> shown) => MaterialApp(
    localizationsDelegates: AppLocalizations.localizationsDelegates,
    supportedLocales: AppLocalizations.supportedLocales,
    home: Column(
      children: [
        for (final MapEntry(key: controller, value: purpose) in shown.entries)
          Expanded(
            key: ObjectKey(controller),
            child: CustomKeyboard(
              keyboardController: controller,
              focusNode: FocusNode(),
              inputPurpose: purpose,
            ),
          ),
      ],
    ),
  );

  testWidgets('no port is open until the code is first shown', (tester) async {
    await withPhone(tester, token: null, (phone) async {
      final controller = KeyboardController()..show();
      await tester.pumpWidget(keyboards({controller: InputPurpose.text}));
      await aMoment();
      expect(await isListening(), isFalse);
      expect(store.getString(TvPhoneInput.tokenKey), isNull);

      await phone.prepareCode();
      final token = store.getString(TvPhoneInput.tokenKey)!;
      expect(token, matches(RegExp(r'^[0-9a-f]{32}$')));
      // The keyboard that was already open can be typed into.
      final (_, answer) = await send('/$token/state');
      expect(answer['session'], isNotNull);
      if ((await lanUrls(1, '/')).isNotEmpty) {
        expect(phone.url, endsWith(':$port/$token'));
        expect(phone.failed, isFalse);
      }
    });
  });

  testWidgets('a known phone is served from the start, with no keyboard', (
    tester,
  ) async {
    await withPhone(tester, (phone) async {
      await until(isListening);
      expect(await state(), {'session': null, 'text': ''});
      expect(phone.phoneConnected, isTrue);
    });
  });

  testWidgets('nothing is served where the system has the keyboard', (
    tester,
  ) async {
    CustomTVTextField.usesSystemKeyboard = () => true;
    await withPhone(tester, (phone) async {
      await aMoment();
      expect(await isListening(), isFalse);
      expect(TvPhoneInput.current, isNull);
    });
  });

  testWidgets('stops off screen and comes back at the same address', (
    tester,
  ) async {
    await withPhone(tester, (phone) async {
      await until(isListening);
      for (var i = 0; i < 2; i++) {
        phone.didChangeAppLifecycleState(AppLifecycleState.paused);
        await until(() async => !await isListening());
        phone.didChangeAppLifecycleState(AppLifecycleState.resumed);
        await until(isListening);
      }
      // Off and on again before the port is free.
      phone
        ..didChangeAppLifecycleState(AppLifecycleState.paused)
        ..didChangeAppLifecycleState(AppLifecycleState.resumed);
      await aMoment();
      expect((await send('/secret/state')).$1, 200);
      expect(store.getString(TvPhoneInput.tokenKey), 'secret');

      phone.didChangeAppLifecycleState(AppLifecycleState.resumed);
      phone.didChangeAppLifecycleState(AppLifecycleState.paused);
      await aMoment();
      expect(await isListening(), isFalse);
    });
  });

  testWidgets('types into the open keyboard, the newest if there are two', (
    tester,
  ) async {
    await withPhone(tester, (phone) async {
      await until(isListening);
      final first = KeyboardController()
        ..setText('du')
        ..show();
      final second = KeyboardController()
        ..setText('second')
        ..show();
      await tester.pumpWidget(keyboards({first: InputPurpose.search}));
      final before = await state();
      expect(before['text'], 'du');
      Map<String, Object?> typed(Map state, String text) => {
        'session': state['session'],
        'client': 'phone',
        'sequence': 1,
        'base': state['text'],
        'text': text,
        'submit': false,
      };
      expect((await send('/secret', typed(before, '沙丘'))).$1, 200);
      expect(first.text, '沙丘');

      await tester.pumpWidget(
        keyboards({first: InputPurpose.search, second: InputPurpose.text}),
      );
      await tester.pumpWidget(keyboards({second: InputPurpose.text}));
      expect((await state())['text'], 'second');
      expect((await send('/secret', typed(before, 'late'))).$1, 409);
      expect((first.text, second.text), ('沙丘', 'second'));

      second.hide(false);
      expect((await state())['session'], isNull);
      expect(await isListening(), isTrue);
    });
  });

  testWidgets('never reaches a password or the number pad', (tester) async {
    await withPhone(tester, (phone) async {
      await until(isListening);
      for (final purpose in [InputPurpose.password, InputPurpose.numeric]) {
        final controller = KeyboardController()
          ..setText('1234')
          ..show();
        await tester.pumpWidget(keyboards({controller: purpose}));
        expect(await state(), {'session': null, 'text': ''});
      }
    });
  });

  var sequence = 0;
  Future<void> press(String key) async {
    final (status, _) = await send('/secret/key', {
      'client': 'phone',
      'sequence': ++sequence,
      'key': key,
    });
    expect(status, 200, reason: key);
    await Future<void>.delayed(Duration.zero);
  }

  testWidgets('its keys act like a remote before anyone has signed in, but '
      'home stays put', (tester) async {
    await withPhone(tester, (phone) async {
      await until(isListening);
      final pressed = <LogicalKeyboardKey>[];
      await tester.pumpWidget(
        MaterialApp(
          home: Focus(
            autofocus: true,
            onKeyEvent: (_, event) {
              if (event is KeyDownEvent) pressed.add(event.logicalKey);
              return KeyEventResult.handled;
            },
            child: const SizedBox(),
          ),
        ),
      );
      await tester.pump();
      appRouter.go(Destinations.login);
      for (final key in PhoneKey.values) {
        await press(key.name);
      }
      expect(pressed, [
        LogicalKeyboardKey.arrowUp,
        LogicalKeyboardKey.arrowDown,
        LogicalKeyboardKey.arrowLeft,
        LogicalKeyboardKey.arrowRight,
        LogicalKeyboardKey.select,
        LogicalKeyboardKey.escape,
      ]);
      String path() => appRouter.routeInformationProvider.value.uri.path;
      expect(path(), Destinations.login);
      expect(manager.stops, 0);

      session.setActiveSessionForTest('server', 'user');
      await press('home');
      await aMoment();
      expect(path(), Destinations.home);
      expect(manager.stops, 1);
    });
  });

  testWidgets('its keys type a password on the TV without seeing it', (
    tester,
  ) async {
    await withPhone(tester, (phone) async {
      await until(isListening);
      final controller = KeyboardController()
        ..setText('hunter')
        ..show();
      await tester.pumpWidget(keyboards({controller: InputPurpose.password}));
      await tester.pump();
      // The keyboard opens on q, and w is beside it.
      await press('right');
      await press('select');
      expect(controller.text, 'hunterw');
      expect(await state(), {'session': null, 'text': ''});
    });
  });

  testWidgets('typing on the phone keeps the TV awake, an open page does not', (
    tester,
  ) async {
    final screensaver = _FakeScreensaver();
    GetIt.instance.registerSingleton<ScreensaverController>(screensaver);
    (int, int) woken() => (screensaver.dismissals, screensaver.interactions);
    await withPhone(tester, (phone) async {
      await until(isListening);
      final controller = KeyboardController()..show();
      await tester.pumpWidget(keyboards({controller: InputPurpose.search}));
      for (var i = 0; i < 3; i++) {
        await state();
      }
      expect(woken(), (0, 0));

      final session = (await state())['session'];
      Future<void> type({required bool submit}) => send('/secret', {
        'session': session,
        'client': 'phone',
        'sequence': submit ? 2 : 1,
        'base': submit ? '沙丘' : '',
        'text': '沙丘',
        'submit': submit,
      });
      await type(submit: false);
      expect(woken(), (1, 1));
      expect(controller.text, '沙丘');
      await type(submit: true);
      await aMoment();
      expect(woken(), (2, 2));
      expect(controller.isVisible, isFalse);
    });
  });

  testWidgets('a key the TV fails on is not an error of the app', (
    tester,
  ) async {
    await withPhone(tester, (phone) async {
      await until(isListening);
      manager.broken = true;
      await expectLater(session.pressPhoneKey('moveup'), completes);
      await press('up');
      await aMoment();
      expect(tester.takeException(), isNull);
    });
  });
}
