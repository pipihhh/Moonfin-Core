import 'dart:async';

import 'package:custom_tv_text_field/custom_tv_text_field.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:jellyfin_preference/jellyfin_preference.dart';
import 'package:mocktail/mocktail.dart';
import 'package:moonfin/auth/models/user.dart';
import 'package:moonfin/auth/repositories/session_repository.dart';
import 'package:moonfin/auth/repositories/user_repository.dart';
import 'package:moonfin/data/models/aggregated_library.dart';
import 'package:moonfin/data/repositories/search_repository.dart';
import 'package:moonfin/data/repositories/seerr_repository.dart';
import 'package:moonfin/data/repositories/user_views_repository.dart';
import 'package:moonfin/data/services/media_server_client_factory.dart';
import 'package:moonfin/data/services/plugin_sync_service.dart';
import 'package:moonfin/data/services/recent_searches_store.dart';
import 'package:moonfin/data/services/seerr/seerr_api_models.dart';
import 'package:moonfin/data/services/server_messages_service.dart';
import 'package:moonfin/l10n/app_localizations.dart';
import 'package:moonfin/preference/seerr_preferences.dart';
import 'package:moonfin/preference/user_preferences.dart';
import 'package:moonfin/data/services/voice_search_controller.dart';
import 'package:moonfin/ui/screens/search/kids_shows_screen.dart';
import 'package:moonfin/ui/screens/search/search_screen.dart';
import 'package:moonfin/ui/util/tv_phone_input.dart';
import 'package:moonfin/ui/widgets/phone_input_page.dart';
import 'package:moonfin/ui/widgets/navigation_layout.dart';
import 'package:moonfin/util/platform_detection.dart';
import 'package:playback_core/playback_core.dart';
import 'package:server_core/server_core.dart';
import 'package:shared_preferences/shared_preferences.dart';

// The search screen renders inside the navigation chrome, so the whole
// chrome's dependency set has to be standing.
class _FakeUserRepository extends Fake implements UserRepository {
  @override
  User? get currentUser => null;

  @override
  Stream<User?> get currentUserStream => const Stream.empty();
}

class _FakeUserViewsRepository extends ChangeNotifier
    implements UserViewsRepository {
  @override
  Future<List<AggregatedLibrary>> getUserViews() async => [];

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakePluginSyncService extends ChangeNotifier
    implements PluginSyncService {
  Map<String, dynamic>? smartAnswer;

  @override
  bool get seerrAvailable => false;


  @override

  bool get seerrEntryAvailable => false;

  @override
  bool get calendarAvailable => false;

  @override
  bool get smartSearchEnabled => smartAnswer != null;

  @override
  Future<Map<String, dynamic>?> fetchSmartSearch(
    MediaServerClient client,
    String query, {
    int limit = 20,
  }) async => smartAnswer;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeSeerrRepository extends Fake implements SeerrRepository {
  @override
  Future<void> ensureInitialized({bool force = false}) async {}

  @override
  bool get isAvailable => true;

  @override
  int get minSearchQueryLength => 1;

  @override
  Future<SeerrDiscoverPage> search(
    String query, {
    String? mediaType,
    int limit = 20,
    int offset = 0,
  }) async => const SeerrDiscoverPage();
}

class _FakeSessionRepository extends Fake implements SessionRepository {
  @override
  String? get activeUserId => null;
}

class _FakePlaybackManager extends Fake implements PlaybackManager {
  @override
  final PlayerState state = PlayerState();

  @override
  final QueueService queueService = QueueService();
}

class _FakeClientFactory extends Fake implements MediaServerClientFactory {}

class _FakeServerMessages extends ChangeNotifier
    implements ServerMessagesService {
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _MockClient extends Mock implements MediaServerClient {}

class _MockImageApi extends Mock implements ImageApi {}

/// Finds a movie and a folder straight away and holds the people search until
/// the test lets it answer.
class _FakeItemsApi extends Fake implements ItemsApi {
  // Made on the first search so it completes inside the test's fake clock.
  Completer<Map<String, dynamic>>? people;

  @override
  Future<Map<String, dynamic>> getPersons({
    required String searchTerm,
    int? limit,
    String? fields,
    String? enableImageTypes,
  }) => (people ??= Completer()).future;

  @override
  dynamic noSuchMethod(Invocation invocation) => Future.value(const {
    'Items': [
      {'Id': 'm1', 'Name': 'Movie One', 'Type': 'Movie'},
      {'Id': 'f1', 'Name': 'Folder One', 'Type': 'Folder'},
    ],
  });
}

void main() {
  late _FakeItemsApi itemsApi;
  late _FakePluginSyncService pluginSync;

  setUp(() async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final store = PreferenceStore();
    await store.init();
    itemsApi = _FakeItemsApi();
    pluginSync = _FakePluginSyncService();

    final client = _MockClient();
    when(() => client.itemsApi).thenReturn(itemsApi);
    when(() => client.imageApi).thenReturn(_MockImageApi());
    when(() => client.baseUrl).thenReturn('http://jf');
    when(() => client.serverType).thenReturn(ServerType.jellyfin);

    final getIt = GetIt.instance;
    getIt.registerSingleton<PreferenceStore>(store);
    getIt.registerSingleton<UserPreferences>(UserPreferences(store));
    getIt.registerSingleton<UserRepository>(_FakeUserRepository());
    getIt.registerSingleton<UserViewsRepository>(_FakeUserViewsRepository());
    getIt.registerSingleton<PluginSyncService>(pluginSync);
    getIt.registerSingleton<SeerrPreferences>(
      SeerrPreferences(store, _FakeSessionRepository()),
    );
    getIt.registerSingleton<PlaybackManager>(_FakePlaybackManager());
    getIt.registerSingleton<MediaServerClientFactory>(_FakeClientFactory());
    getIt.registerSingleton<ServerMessagesService>(_FakeServerMessages());
    getIt.registerSingleton<MediaServerClient>(client);
    getIt.registerSingleton<SearchRepository>(SearchRepository(client));
    getIt.registerSingleton<RecentSearchesStore>(RecentSearchesStore(store));
    PlatformDetection.setInterfaceLayout(InterfaceLayout.desktop);
  });

  tearDown(() async {
    PlatformDetection.setInterfaceLayout(InterfaceLayout.automatic);
    NavigationLayout.chromeFocusRoots.clear();
    await GetIt.instance.reset();
    VoiceSearchController.availability.reset();
    CustomKeyboard.resetInputs();
    CustomTVTextField.usesSystemKeyboard = () => false;
  });

  Future<void> searchWithPeoplePending(WidgetTester tester) async {
    tester.view.physicalSize = const Size(1920, 1080);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: const SearchScreen(initialQuery: 'one'),
      ),
    );
    await tester.pump(const Duration(seconds: 1));
    await tester.pumpAndSettle();
  }

  Future<void> peopleAnswer(WidgetTester tester) async {
    itemsApi.people!.complete({
      'Items': [
        {'Id': 'p1', 'Name': 'Person One'},
      ],
    });
    await tester.pumpAndSettle();
  }

  testWidgets('results show while people are still searching', (tester) async {
    await searchWithPeoplePending(tester);

    expect(find.text('Movie One'), findsOneWidget);
    expect(find.text('Person One'), findsNothing);

    await peopleAnswer(tester);

    expect(find.text('Person One'), findsOneWidget);
  });

  testWidgets('people arriving late keep the picked tab selected', (
    tester,
  ) async {
    await searchWithPeoplePending(tester);
    await tester.tap(find.text('Folders: 1'));
    await tester.pumpAndSettle();
    expect(find.text('Folder One'), findsOneWidget);

    await peopleAnswer(tester);

    expect(find.text('Folder One'), findsOneWidget);
    expect(find.text('Person One'), findsNothing);
  });

  testWidgets('people arriving late leave focus on the card that had it', (
    tester,
  ) async {
    await searchWithPeoplePending(tester);
    Focus.of(tester.element(find.text('Folder One').first)).requestFocus();
    await tester.pumpAndSettle();

    await peopleAnswer(tester);

    expect(find.text('Person One'), findsOneWidget);
    expect(
      FocusManager.instance.primaryFocus,
      Focus.of(tester.element(find.text('Folder One').first)),
    );
  });

  testWidgets('smart search rows sit above the results and take D-pad focus', (
    tester,
  ) async {
    PlatformDetection.setInterfaceLayout(InterfaceLayout.tv);
    GetIt.instance.registerSingletonAsync<SeerrRepository>(
      () async => _FakeSeerrRepository(),
    );
    pluginSync.smartAnswer = {
      'Ready': true,
      'Items': [
        {'Id': 's1', 'Name': 'Smart One', 'Type': 'Movie'},
      ],
      'Seerr': [
        {'id': 7, 'mediaType': 'movie', 'title': 'Seerr Smart'},
      ],
    };
    tester.view.physicalSize = const Size(1920, 1080);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: const SearchScreen(initialQuery: 'one two'),
      ),
    );
    // The TV field's cursor keeps blinking, so this never settles.
    Future<void> settle() => tester.pump(const Duration(seconds: 1));
    for (var i = 0; i < 3; i++) {
      await settle();
    }

    double top(String text) => tester.getTopLeft(find.text(text)).dy;
    expect(top('Smart Search'), lessThan(top('Smart Search on Seerr')));
    expect(top('Smart Search on Seerr'), lessThan(top('Movies')));

    FocusNode cardNode(String title) =>
        Focus.of(tester.element(find.text(title).first));
    cardNode('Smart One').requestFocus();
    await settle();

    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await settle();
    expect(FocusManager.instance.primaryFocus, cardNode('Seerr Smart'));

    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await settle();
    expect(FocusManager.instance.primaryFocus, cardNode('Movie One'));

    await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    await settle();
    expect(FocusManager.instance.primaryFocus, cardNode('Seerr Smart'));

    itemsApi.people!.complete({'Items': []});
    await settle();
  });

  testWidgets(
    'dragging results that fit on screen closes the keyboard only on mobile',
    (tester) async {
      PlatformDetection.setInterfaceLayout(InterfaceLayout.phone);
      tester.view.physicalSize = const Size(400, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: const SearchScreen(initialQuery: 'one'),
        ),
      );
      await tester.pump(const Duration(seconds: 1));
      itemsApi.people!.complete({'Items': []});
      await tester.pumpAndSettle();

      final mobile = PlatformDetection.isMobile;
      Future<void> dragResults(String card) async {
        await tester.tap(find.byType(TextField));
        await tester.pumpAndSettle();
        expect(tester.testTextInput.isVisible, isTrue);

        await tester.drag(
          find.text(card),
          const Offset(0, -100),
          kind: mobile ? PointerDeviceKind.touch : PointerDeviceKind.trackpad,
        );
        await tester.pumpAndSettle();
        expect(tester.testTextInput.isVisible, !mobile);
      }

      await dragResults('Movie One');
      await tester.tap(find.text('Folders: 1'));
      await tester.pumpAndSettle();
      await dragResults('Folder One');
    },
    variant: const TargetPlatformVariant({
      TargetPlatform.iOS,
      TargetPlatform.android,
      TargetPlatform.macOS,
    }),
  );

  // The mic is the trailing icon in the pill, so right reaches it and left
  // comes back.
  testWidgets('TV D-pad moves from the field to the mic and back', (
    tester,
  ) async {
    PlatformDetection.setInterfaceLayout(InterfaceLayout.tv);
    tester.view.physicalSize = const Size(1920, 1080);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: const SearchScreen(),
      ),
    );
    await tester.pump(const Duration(seconds: 1));
    bool micFocused() =>
        Focus.of(tester.element(find.byIcon(Icons.mic_none))).hasFocus;
    expect(micFocused(), isFalse);

    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pump();
    expect(micFocused(), isTrue);

    await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
    await tester.pump();
    expect(micFocused(), isFalse);
  });

  /// TV search with the mic in focus, and the recognizer answering whether
  /// it exists through [initialize]. Windows asks for no microphone permission.
  Future<FocusNode> focusTvMic(
    WidgetTester tester,
    Future<bool> Function() initialize,
  ) async {
    const speech = MethodChannel('plugin.csdcorp.com/speech_to_text');
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      speech,
      (call) async => call.method == 'initialize' ? initialize() : null,
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        speech,
        null,
      ),
    );
    PlatformDetection.setInterfaceLayout(InterfaceLayout.tv);
    tester.view.physicalSize = const Size(1920, 1080);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: const SearchScreen(),
      ),
    );
    await tester.pump(const Duration(seconds: 1));
    // Held on to, since the button shows a spinner while it starts.
    final mic = Focus.of(tester.element(find.byIcon(Icons.mic_none)));
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pump();
    expect(mic.hasPrimaryFocus, isTrue);
    return mic;
  }

  testWidgets('a computer in the TV layout keeps a failing mic to try again', (
    tester,
  ) async {
    final mic = await focusTvMic(tester, () async => false);

    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.byIcon(Icons.mic_none), findsOneWidget);
    expect(find.byType(SnackBar), findsOneWidget);
    expect(mic.hasPrimaryFocus, isTrue);
    // Lets the error's snackbar run out.
    await tester.pump(const Duration(seconds: 6));
    await tester.pump(const Duration(seconds: 1));
  }, variant: TargetPlatformVariant.only(TargetPlatform.windows));

  testWidgets('a voice search failing under another screen leaves it alone', (
    tester,
  ) async {
    final answer = Completer<bool>();
    final mic = await focusTvMic(tester, () => answer.future);

    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump();
    unawaited(
      tester
          .state<NavigatorState>(find.byType(Navigator))
          .push(MaterialPageRoute<void>(builder: (_) => const Scaffold())),
    );
    await tester.pump(const Duration(seconds: 1));
    final covering = FocusManager.instance.primaryFocus;

    answer.complete(false);
    await tester.pump(const Duration(milliseconds: 500));
    expect(mic.hasPrimaryFocus, isFalse);
    expect(FocusManager.instance.primaryFocus, covering);
    await tester.pump(const Duration(seconds: 6));
    await tester.pumpAndSettle();
  }, variant: TargetPlatformVariant.only(TargetPlatform.windows));

  const platform = MethodChannel('org.moonfin.androidtv/platform');
  const permissions = MethodChannel(
    'flutter.baseflow.com/permissions/methods',
  );
  const speech = MethodChannel('plugin.csdcorp.com/speech_to_text');

  void answer(
    WidgetTester tester,
    MethodChannel channel,
    Future<Object?> Function(MethodCall call) handler,
  ) {
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, handler);
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
  }

  Future<void> noRecognizer(WidgetTester tester) async {
    answer(tester, platform, (call) async => false);
    await VoiceSearchController.availability.check();
  }

  Future<void> pumpSearch(
    WidgetTester tester, {
    InterfaceLayout layout = InterfaceLayout.tv,
    bool startVoice = false,
  }) async {
    PlatformDetection.setInterfaceLayout(layout);
    tester.view.physicalSize = const Size(1920, 1080);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: SearchScreen(startVoice: startVoice),
      ),
    );
    for (var i = 0; i < 4; i++) {
      await tester.pump(const Duration(milliseconds: 300));
    }
  }

  Future<void> press(WidgetTester tester, LogicalKeyboardKey key) async {
    await tester.sendKeyEvent(key);
    for (var i = 0; i < 4; i++) {
      await tester.pump(const Duration(milliseconds: 300));
    }
  }

  final android = TargetPlatformVariant.only(TargetPlatform.android);
  final phoneButton = find.byIcon(Icons.qr_code_2_rounded);
  FocusNode fieldFocus(WidgetTester tester) =>
      Focus.of(tester.element(find.byType(CustomTVTextField)));

  for (final startVoice in [false, true]) {
    testWidgets(
      'without voice ${startVoice ? 'the voice route' : 'the phone button'} '
      'opens the code, and Back leads to the keys and the field',
      (tester) async {
        CustomKeyboard.phone = _FakePhoneInput();
        await noRecognizer(tester);
        await pumpSearch(tester, startVoice: startVoice);
        expect(find.byIcon(Icons.mic_none), findsNothing);
        if (!startVoice) {
          await press(tester, LogicalKeyboardKey.arrowRight);
          expect(Focus.of(tester.element(phoneButton)).hasFocus, isTrue);
          await press(tester, LogicalKeyboardKey.select);
        }
        expect(find.byType(PhoneInputPage), findsOneWidget);

        await press(tester, LogicalKeyboardKey.escape);
        expect(find.byType(PhoneInputPage), findsNothing);
        expect(find.byType(CustomKeyboard), findsOneWidget);

        await press(tester, LogicalKeyboardKey.escape);
        expect(find.byType(CustomKeyboard), findsNothing);
        expect(fieldFocus(tester).hasPrimaryFocus, isTrue);
      },
      variant: android,
    );
  }

  testWidgets('a connected phone gets the keyboard rather than the code', (
    tester,
  ) async {
    CustomKeyboard.phone = _FakePhoneInput()..connected = true;
    await noRecognizer(tester);
    await pumpSearch(tester);
    await tester.tap(phoneButton);
    await tester.pump(const Duration(milliseconds: 500));

    expect(find.byType(CustomKeyboard), findsOneWidget);
    expect(find.byType(PhoneInputPage), findsNothing);
  }, variant: android);

  testWidgets('without voice a phone hides the mic', (tester) async {
    CustomKeyboard.phone = _FakePhoneInput();
    CustomTVTextField.usesSystemKeyboard = () => true;
    await noRecognizer(tester);
    await pumpSearch(tester, layout: InterfaceLayout.phone, startVoice: true);

    expect(find.byIcon(Icons.mic_none), findsNothing);
    expect(phoneButton, findsNothing);
  }, variant: android);

  /// Answers like the Android plugin with a recognizer that says nothing
  /// unless told to.
  Future<List<String>> fakeRecognizer(WidgetTester tester) async {
    final calls = <String>[];
    Future<void> status(String status) =>
        tester.binding.defaultBinaryMessenger.handlePlatformMessage(
          speech.name,
          const StandardMethodCodec().encodeMethodCall(
            MethodCall('notifyStatus', status),
          ),
          (_) {},
        );
    answer(tester, permissions, (call) async => 1);
    answer(tester, speech, (call) async {
      calls.add(call.method);
      if (call.method == 'listen') await status('listening');
      if (call.method == 'stop') {
        await status('notListening');
        await status('doneNoResult');
      }
      return true;
    });
    return calls;
  }

  testWidgets('the voice route listens, says when it heard nothing and keeps '
      'the mic focused', (tester) async {
    CustomKeyboard.phone = _FakePhoneInput();
    final calls = await fakeRecognizer(tester);
    await pumpSearch(tester, startVoice: true);
    expect(calls, contains('listen'));
    final l10n = AppLocalizations.of(tester.element(find.byType(SearchScreen)));

    await tester.pump(const Duration(seconds: 3));
    await tester.pump(const Duration(seconds: 3));
    await tester.pump(const Duration(milliseconds: 500));

    expect(find.text(l10n.voiceSearchNoSpeechDetected), findsOneWidget);
    expect(Focus.of(tester.element(find.byIcon(Icons.mic_none))).hasFocus, true);
    await tester.pump(const Duration(seconds: 6));
    await tester.pump(const Duration(seconds: 1));
  }, variant: android);

  testWidgets('a recognizer that fails in use turns the mic into the phone '
      'button', (tester) async {
    CustomKeyboard.phone = _FakePhoneInput();
    await fakeRecognizer(tester);
    await pumpSearch(tester, startVoice: true);
    final mic = Focus.of(tester.element(find.byIcon(Icons.mic)));
    final l10n = AppLocalizations.of(tester.element(find.byType(SearchScreen)));

    await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
      speech.name,
      const StandardMethodCodec().encodeMethodCall(
        const MethodCall(
          'notifyError',
          '{"errorMsg":"error_client","permanent":true}',
        ),
      ),
      (_) {},
    );
    await tester.pump(const Duration(milliseconds: 500));

    expect(find.text(l10n.voiceNotWorkingUsePhone), findsOneWidget);
    expect(phoneButton, findsOneWidget);
    expect(mic.hasPrimaryFocus, isTrue);
    await tester.pump(const Duration(seconds: 6));
    await tester.pump(const Duration(seconds: 1));
  }, variant: android);

  testWidgets('Kids Mode offers the phone where voice cant be used', (
    tester,
  ) async {
    PlatformDetection.setInterfaceLayout(InterfaceLayout.tv);
    tester.view.physicalSize = const Size(1920, 1080);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    Future<void> pumpKids() async {
      await tester.pumpWidget(
        MaterialApp(
          key: UniqueKey(),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: const KidsShowsScreen(),
        ),
      );
      await tester.pump(const Duration(seconds: 1));
    }

    await pumpKids();
    expect(find.byIcon(Icons.mic), findsOneWidget);

    await noRecognizer(tester);
    await pumpKids();
    expect(find.byIcon(Icons.mic), findsNothing);
    expect(phoneButton, findsNothing);

    CustomKeyboard.phone = _FakePhoneInput();
    await pumpKids();
    expect(phoneButton, findsOneWidget);
    expect(find.text('Say it on a phone'), findsOneWidget);
    await tester.pump(const Duration(seconds: 6));
  }, variant: android);
}

class _FakePhoneInput extends TvPhoneInput {
  bool connected = false;

  @override
  bool get phoneConnected => connected;

  @override
  Future<void> prepareCode() async {}
}

