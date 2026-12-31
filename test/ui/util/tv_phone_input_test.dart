import 'dart:async';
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

Future<ServerSocket> _bindForReal(Object? address, int port) =>
    Zone.root.run(() => ServerSocket.bind(address, port));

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
    AppLifecycleState? launch = AppLifecycleState.resumed,
  }) => tester.runAsync(() async {
    if (token != null) await store.setString(TvPhoneInput.tokenKey, token);
    final socket = await ServerSocket.bind(InternetAddress.anyIPv4, 0);
    port = socket.port;
    await socket.close();
    final phone = TvPhoneInput(port: port);
    if (launch != null) phone.didChangeAppLifecycleState(launch);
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

  /// Holds [port], as another app or an earlier run of this one would.
  Future<ServerSocket> occupy() =>
      ServerSocket.bind(InternetAddress.anyIPv4, port);

  testWidgets('the first launch makes the address up and serves it', (
    tester,
  ) async {
    await withPhone(tester, token: null, (phone) async {
      await until(isListening);
      final token = store.getString(TvPhoneInput.tokenKey)!;
      expect(token, matches(RegExp(r'^[0-9a-f]{32}$')));
      expect((await send('/$token/state')).$1, 200);

      await phone.start();
      expect(store.getString(TvPhoneInput.tokenKey), token);
      expect(store.getInt(TvPhoneInput.portKey), isNull);
      if ((await lanUrls(1, '/')).isNotEmpty) {
        expect(phone.url, endsWith(':$port/$token'));
        expect(phone.failed, isFalse);
      }
    });
  });

  testWidgets('waits for a screen, and a dialog on top of it is enough', (
    tester,
  ) async {
    await withPhone(tester, launch: null, (phone) async {
      await aMoment();
      expect(await isListening(), isFalse);

      phone.didChangeAppLifecycleState(AppLifecycleState.inactive);
      await until(isListening);
      expect((await state())['inFront'], isTrue);
    });
  });

  testWidgets('a known phone is served from the start, with no keyboard', (
    tester,
  ) async {
    await withPhone(tester, (phone) async {
      await until(isListening);
      expect(await state(), {'inFront': true, 'session': null, 'text': ''});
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

  testWidgets('goes on off screen, but takes nothing until it is back', (
    tester,
  ) async {
    await withPhone(tester, (phone) async {
      await until(isListening);
      final controller = KeyboardController()
        ..setText('du')
        ..show();
      await tester.pumpWidget(keyboards({controller: InputPurpose.search}));
      final before = await state();
      Future<(int, Map)> type(int sequence) => send('/secret', {
        'session': before['session'],
        'client': 'phone',
        'sequence': sequence,
        'base': 'du',
        'text': 'dune',
        'submit': true,
      });
      const away = {'inFront': false, 'session': null, 'text': ''};
      for (final gone in [AppLifecycleState.hidden, AppLifecycleState.paused]) {
        phone.didChangeAppLifecycleState(gone);
        expect(await state(), away);
        final (typed, answer) = await type(1);
        expect(typed, 409);
        expect(answer, {...away, 'taken': null});
        final key = {'client': 'phone', 'sequence': 1, 'key': 'right'};
        final (pressed, now) = await send('/secret/key', key);
        expect(pressed, 409);
        expect(now, away);
      }
      await aMoment();
      expect(controller.text, 'du');
      expect(controller.isVisible, isTrue);

      // Not resumed, as when something else has the window's focus.
      phone.didChangeAppLifecycleState(AppLifecycleState.inactive);
      expect(await state(), before);
      expect((await type(2)).$1, 200);
      expect(controller.text, 'dune');
    });
  });

  testWidgets('closes with the app, and comes back at the same address', (
    tester,
  ) async {
    await withPhone(tester, (phone) async {
      await until(isListening);
      phone.didChangeAppLifecycleState(AppLifecycleState.detached);
      await until(() async => !await isListening());
      phone.didChangeAppLifecycleState(AppLifecycleState.resumed);
      await until(isListening);
      // Off and on again before the port is free.
      phone
        ..didChangeAppLifecycleState(AppLifecycleState.detached)
        ..didChangeAppLifecycleState(AppLifecycleState.resumed);
      await aMoment();
      expect((await send('/secret/state')).$1, 200);
      expect(store.getString(TvPhoneInput.tokenKey), 'secret');

      phone.didChangeAppLifecycleState(AppLifecycleState.resumed);
      phone.didChangeAppLifecycleState(AppLifecycleState.detached);
      await aMoment();
      expect(await isListening(), isFalse);
    });
  });

  testWidgets('waits for its port, so the address stays', (tester) async {
    await withPhone(tester, launch: null, (phone) async {
      final other = await occupy();
      phone.didChangeAppLifecycleState(AppLifecycleState.resumed);
      await aMoment();
      await other.close();
      await until(() async => await isListening());
      expect((await send('/secret/state')).$1, 200);
      expect(store.getInt(TvPhoneInput.portKey), isNull);
    });
  });

  testWidgets('keeps the port it had to move to', (tester) async {
    await withPhone(tester, launch: null, (phone) async {
      final other = await occupy();
      phone.didChangeAppLifecycleState(AppLifecycleState.resumed);
      await phone.start();
      final moved = store.getInt(TvPhoneInput.portKey)!;
      expect(moved, greaterThan(port));
      await other.close();

      // The next launch.
      phone.didChangeAppLifecycleState(AppLifecycleState.detached);
      final next = TvPhoneInput(port: port);
      addTearDown(next.dispose);
      await next.start();
      expect(await isListening(), isFalse);
      port = moved;
      expect((await send('/secret/state')).$1, 200);
      next.didChangeAppLifecycleState(AppLifecycleState.detached);
    });
  });

  testWidgets('a start that failed is tried again by itself', (tester) async {
    var broken = true;
    await IOOverrides.runZoned(
      () => withPhone(tester, launch: null, (phone) async {
        phone.didChangeAppLifecycleState(AppLifecycleState.resumed);
        await phone.start();
        expect(phone.failed, isTrue);
        expect(await isListening(), isFalse);
        broken = false;
        await Future<void>.delayed(const Duration(seconds: 6));
        expect((await send('/secret/state')).$1, 200);
      }),
      serverSocketBind:
          (address, at, {backlog = 0, v6Only = false, shared = false}) {
            // Only the page's own server listens on a port it names.
            if (broken && at != 0) throw const SocketException('no network');
            return _bindForReal(address, at);
          },
    );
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
        expect(await state(), {'inFront': true, 'session': null, 'text': ''});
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
      expect(await state(), {'inFront': true, 'session': null, 'text': ''});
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
