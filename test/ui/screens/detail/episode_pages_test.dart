import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:go_router/go_router.dart';
import 'package:mocktail/mocktail.dart';
import 'package:moonfin/auth/repositories/session_repository.dart';
import 'package:moonfin/data/models/aggregated_item.dart';
import 'package:moonfin/data/repositories/mdblist_repository.dart';
import 'package:moonfin/data/repositories/offline_repository.dart';
import 'package:moonfin/data/repositories/tmdb_repository.dart';
import 'package:moonfin/data/services/background_service.dart';
import 'package:moonfin/data/services/blocked_content_gate.dart';
import 'package:moonfin/data/services/media_server_client_factory.dart';
import 'package:moonfin/data/services/plugin_sync_service.dart';
import 'package:moonfin/data/services/row_data_source.dart';
import 'package:moonfin/data/services/theme_music_service.dart';
import 'package:moonfin/data/viewmodels/item_detail_view_model.dart';
import 'package:moonfin/di/modules/playback_module.dart';
import 'package:moonfin/l10n/app_localizations.dart';
import 'package:moonfin/preference/preference_constants.dart'
    show DetailScreenStyle;
import 'package:moonfin/preference/user_preferences.dart';
import 'package:moonfin/ui/navigation/destinations.dart';
import 'package:moonfin/ui/navigation/focus_route_observer.dart';
import 'package:moonfin/ui/navigation/route_lifecycle_observer.dart';
import 'package:moonfin/ui/screens/detail/frost/frost_detail_content.dart';
import 'package:moonfin/ui/screens/detail/item_detail_screen.dart';
import 'package:moonfin/ui/screens/detail/open_season_page.dart';
import 'package:moonfin/ui/screens/detail/modern/widgets/up_next_card.dart';
import 'package:moonfin/ui/theme/app_theme.dart';
import 'package:moonfin/ui/widgets/focus/hub_focus_memory.dart';
import 'package:moonfin/util/platform_detection.dart';
import 'package:moonfin_design/moonfin_design.dart';
import 'package:playback_core/playback_core.dart';
import 'package:server_core/server_core.dart';

import '../../../util/fake_player_backend.dart';
import '../../widgets/bottom_nav/bottom_nav_fakes.dart';

class _Client extends Mock implements MediaServerClient {}

class _UserLibraryApi extends Mock implements UserLibraryApi {}

class _OfflineRepository extends Mock implements OfflineRepository {}

class _ClientFactory extends Mock implements MediaServerClientFactory {}

class _PluginSync extends Mock implements PluginSyncService {}

class _Session extends Fake implements SessionRepository {
  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

/// Lists what it was asked for and holds the answers until told to go on.
class _PlaybackApi extends Fake implements PlaybackApi {
  final asked = <String?>[];
  late final answer = Completer<void>();

  /// Holds back every answer while it isn't completed.
  Completer<void>? held;

  /// The versions the server refuses to say anything about.
  final refused = <String?>{};

  /// The streams of each version, for the ones that aren't all alike.
  final streams = <String?, List<Map<String, dynamic>>>{};

  @override
  Future<Map<String, dynamic>> getPlaybackInfo(
    String itemId, {
    Map<String, dynamic>? requestBody,
    String? userId,
    int? startTimeTicks,
    bool waitForMediaProbe = false,
  }) async {
    final id = requestBody?['MediaSourceId'] as String?;
    asked.add(id);
    await answer.future;
    await held?.future;
    if (refused.contains(id)) throw StateError('429');
    return {
      'MediaSources': [
        {
          'Id': id,
          'MediaStreams':
              streams[id] ??
              const [
                {
                  'Type': 'Audio',
                  'Index': 1,
                  'Language': 'eng',
                  'DisplayTitle': 'English AC3',
                },
                {
                  'Type': 'Subtitle',
                  'Index': 2,
                  'Language': 'chi',
                  'DisplayTitle': 'Chinese ASS',
                },
              ],
        },
      ],
    };
  }
}

/// Plays the version asked for, else the item's first.
class _Resolver extends MediaStreamResolver {
  _Resolver(this.streams);

  final Map<String?, List<Map<String, dynamic>>> streams;
  final asked = <(String, String?, int?, Duration)>[];

  @override
  Future<StreamResolutionResult> resolve(
    dynamic mediaItem, {
    Map<String, dynamic>? deviceProfile,
    int? maxStreamingBitrate,
    int? audioStreamIndex,
    int? subtitleStreamIndex,
    int? startTimeTicks,
    String? mediaSourceId,
    bool pinMediaSource = false,
    bool enableDirectPlay = true,
    bool enableDirectStream = true,
    bool enableTranscoding = true,
  }) async {
    final item = mediaItem as AggregatedItem;
    asked.add((
      item.id,
      mediaSourceId,
      subtitleStreamIndex,
      Duration(microseconds: (startTimeTicks ?? 0) ~/ 10),
    ));
    final id =
        mediaSourceId ?? item.mediaSources.firstOrNull?['Id'] as String? ?? '';
    return StreamResolutionResult(
      streamUrl: 'http://server.test/$id',
      mediaSourceId: id,
      playSessionId: 'session-${asked.length}',
      playMethod: StreamPlayMethod.directPlay,
      mediaStreams: streams[id] ?? const [],
    );
  }
}

class _ImageApi extends Fake implements ImageApi {
  @override
  dynamic noSuchMethod(Invocation invocation) => 'http://test-server/image';
}

class _BackgroundService extends Fake implements BackgroundService {
  @override
  Stream<String?> get backgroundStream => const Stream.empty();

  @override
  List<String> backdropUrlsFor(AggregatedItem item) => const [];

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

class _ThemeMusic extends Fake implements ThemeMusicService {
  @override
  Future<void> playForItem(AggregatedItem item) async {}

  @override
  Future<void> fadeOutAndStop() async {}

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

/// Takes what Play hands over and leaves the rest of playback out.
class _Playback extends Fake implements PlaybackManager {
  final started = <Map<Symbol, dynamic>>[];
  final queues = <List<AggregatedItem>>[];

  @override
  AggregatedItem? lastPlayedItem;

  @override
  final PlayerState state = PlayerState();

  @override
  final QueueService queueService = QueueService();

  @override
  PlaybackBringupState get bringupState => const PlaybackBringupState.idle();

  @override
  bool get playbackDeferredToExternalPlayer => false;

  @override
  dynamic noSuchMethod(Invocation invocation) {
    if (invocation.memberName == #playItems) {
      queues.add(
        (invocation.positionalArguments.first as List).cast<AggregatedItem>(),
      );
      started.add(invocation.namedArguments);
      return Future<void>.value();
    }
    return null;
  }
}

const _user = {'Played': false, 'PlaybackPositionTicks': 0};

Map<String, dynamic> _show() => {
  'Id': 'show',
  'Name': 'A Show',
  'Type': 'Series',
  'RecursiveItemCount': 6,
  'UserData': {'Played': false, 'UnplayedItemCount': 6},
};

Map<String, dynamic> _season(int number) => {
  'Id': 's$number',
  'Name': 'Season $number',
  'Type': 'Season',
  'IndexNumber': number,
  'SeriesId': 'show',
  'SeriesName': 'A Show',
  'ChildCount': 3,
  'UserData': {'Played': false, 'UnplayedItemCount': 3},
};

Map<String, dynamic> _ep(
  int season,
  int number, {
  String? id,
  String seriesId = 'show',
  String? seasonId,
  Map<String, dynamic> user = _user,
}) => {
  'Id': id ?? 's${season}e$number',
  'Name': 'Part $season.$number',
  'Type': 'Episode',
  'MediaType': 'Video',
  'IndexNumber': number,
  'ParentIndexNumber': season,
  'SeriesId': seriesId,
  'SeriesName': 'A Show',
  'SeasonId': seasonId ?? 's$season',
  'UserData': user,
};

class _ItemsApi extends Mock implements ItemsApi, SeriesTrackPreferencesApi {
  late Map<String, Map<String, dynamic>> items;

  /// What each season id answers with.
  late Map<String, List<Map<String, dynamic>>> seasons;
  List<Map<String, dynamic>> nextUp = const [];

  /// The items asked for one by one.
  final asked = <String>[];

  /// The fields of every list of episodes asked for.
  final lists = <String?>[];

  /// Whether the server turns down every list of episodes.
  bool refusesLists = false;

  /// Holds back every list of episodes while it isn't completed.
  Completer<void>? listHeld;

  /// The series ids track choices were read and saved under.
  final choicesOf = <String>[];

  /// What a box set holds.
  List<Map<String, dynamic>> boxSet = const [];

  static Map<String, dynamic> _listed(
    Map<String, dynamic> item,
    String? fields,
  ) => {
    for (final MapEntry(:key, :value) in item.entries)
      if (key != 'MediaSources' || (fields?.split(',').contains(key) ?? false))
        key: value,
  };

  @override
  dynamic noSuchMethod(Invocation invocation) {
    if (invocation.memberName != #getItems) {
      return super.noSuchMethod(invocation);
    }
    final fields = invocation.namedArguments[#fields] as String?;
    return Future.value(<String, dynamic>{
      'Items': [for (final item in boxSet) _listed(item, fields)],
    });
  }

  @override
  Future<SeriesTrackChoice?> getSeriesAudioChoice(String seriesId) async {
    choicesOf.add(seriesId);
    return null;
  }

  @override
  Future<SeriesTrackChoice?> getSeriesSubtitleChoice(String seriesId) async {
    choicesOf.add(seriesId);
    return null;
  }

  @override
  Future<void> setSeriesAudioChoice(
    String seriesId, {
    required String itemId,
    required int streamIndex,
  }) async => choicesOf.add(seriesId);

  @override
  Future<void> setSeriesSubtitleChoice(
    String seriesId, {
    required String itemId,
    required int streamIndex,
  }) async => choicesOf.add(seriesId);

  static Map<String, dynamic> _full(Map<String, dynamic> item) => {
    ...item,
    if (item['Type'] == 'Episode' && item['MediaSources'] == null)
      'MediaSources': [
        {'Id': 'mediasource_${item['Id']}', 'MediaStreams': const []},
      ],
  };

  @override
  Future<Map<String, dynamic>> getItem(
    String itemId, {
    String? fields,
    String? mediaSourceId,
  }) async {
    asked.add(itemId);
    return _full(items[itemId]!);
  }

  @override
  Future<List<Map<String, dynamic>>> getSpecialFeatures(String itemId) async =>
      const [];

  @override
  Future<List<Map<String, dynamic>>> getIntros(String itemId) async => const [];

  @override
  Future<Map<String, dynamic>> getSeasons(
    String seriesId, {
    String? fields,
  }) async => {
    'Items': [
      for (final item in items.values)
        if (item['Type'] == 'Season') item,
    ],
  };

  @override
  Future<Map<String, dynamic>> getEpisodes(
    String seriesId, {
    String? seasonId,
    String? fields,
  }) async {
    lists.add(fields);
    if (refusesLists) throw StateError('429');
    await listHeld?.future;
    return {
      'Items': [
        for (final item
            in seasonId == null
                ? [for (final list in seasons.values.toSet()) ...list]
                : seasons[seasonId] ?? const <Map<String, dynamic>>[])
          _listed(item, fields),
      ],
    };
  }
}

void main() {
  late _ItemsApi api;
  late _Playback playback;
  late _PlaybackApi playbackApi;
  late UserPreferences prefs;
  late GoRouter router;
  late _Client client;

  void serve(List<Map<String, dynamic>> episodes) {
    api.items = {
      'show': _show(),
      for (final n in {for (final e in episodes) e['ParentIndexNumber'] as int})
        's$n': _season(n),
      for (final e in episodes) e['Id'] as String: e,
    };
    api.seasons = {
      for (final n in {for (final e in episodes) e['ParentIndexNumber'] as int})
        's$n': [
          for (final e in episodes)
            if (e['ParentIndexNumber'] == n) e,
        ],
    };
  }

  setUp(() async {
    prefs = (await setUpBottomNav()).prefs;
    HubFocusMemory.clearAll();
    PlatformDetection.setInterfaceLayout(InterfaceLayout.tv);
    await prefs.set(UserPreferences.detailScreenStyle, DetailScreenStyle.frost);
    await prefs.set(UserPreferences.cinemaModeEnabled, false);
    client = _Client();
    api = _ItemsApi();
    serve([
      for (final s in [1, 2])
        for (var e = 1; e <= 3; e++) _ep(s, e),
    ]);
    when(
      () => api.getNextUp(
        seriesId: any(named: 'seriesId'),
        limit: any(named: 'limit'),
        fields: any(named: 'fields'),
      ),
    ).thenAnswer((_) async => {'Items': api.nextUp});
    final userLibrary = _UserLibraryApi();
    when(() => userLibrary.supportsNumericUserRatings).thenReturn(false);
    playbackApi = _PlaybackApi();
    when(() => client.playbackApi).thenReturn(playbackApi);
    when(() => client.itemsApi).thenReturn(api);
    when(() => client.userLibraryApi).thenReturn(userLibrary);
    when(() => client.imageApi).thenReturn(_ImageApi());
    when(() => client.baseUrl).thenReturn('srv1');
    when(() => client.serverType).thenReturn(ServerType.emby);
    final offline = _OfflineRepository();
    when(() => offline.getItem(any())).thenAnswer((_) async => null);
    when(() => offline.getSeriesEpisodes(any()))
        .thenAnswer((_) async => const []);
    when(() => offline.getSeasonEpisodes(any()))
        .thenAnswer((_) async => const []);
    playback = _Playback();
    final factory = _ClientFactory();
    when(() => factory.clientForServerOrActive(any())).thenReturn(client);
    when(() => factory.getClientIfExists(any())).thenReturn(client);
    final plugin = _PluginSync();
    when(() => plugin.seerrAvailable).thenReturn(false);
    when(() => plugin.seerrEntryAvailable).thenReturn(false);
    when(() => plugin.pluginAvailable).thenReturn(false);
    when(() => plugin.calendarAvailable).thenReturn(false);
    final tmdb = TmdbRepository(client);
    GetIt.instance
      ..unregister<PlaybackManager>()
      ..registerSingleton<PlaybackManager>(playback)
      ..unregister<MediaServerClientFactory>()
      ..registerSingleton<MediaServerClientFactory>(factory)
      ..unregister<PluginSyncService>()
      ..registerSingleton<PluginSyncService>(plugin)
      ..registerSingleton<MediaServerClient>(client)
      ..registerSingleton<SessionRepository>(_Session())
      ..registerSingleton<TmdbRepository>(tmdb)
      ..registerSingleton<MdbListRepository>(MdbListRepository(client, tmdb))
      ..registerSingleton<RowDataSource>(RowDataSource(client))
      ..registerSingleton<OfflineRepository>(offline)
      ..registerSingleton<BackgroundService>(_BackgroundService())
      ..registerSingleton<ThemeMusicService>(_ThemeMusic())
      ..registerSingleton<BlockedContentGate>(
        BlockedContentGate(client, prefs),
      );
  });

  tearDown(tearDownBottomNav);

  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 24; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  /// Home, then the pages of [ids] opened one over the other.
  Future<void> open(WidgetTester tester, List<String> ids) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1920, 1080);
    addTearDown(tester.view.reset);
    router = GoRouter(
      observers: [FocusRouteObserver(), routeLifecycleObserver],
      routes: [
        GoRoute(
          path: '/',
          builder: (_, _) => Scaffold(
            body: TextButton(
              autofocus: true,
              onPressed: () {},
              child: const Text('home'),
            ),
          ),
        ),
        // As the app's own router builds it.
        GoRoute(
          path: Destinations.itemDetail,
          pageBuilder: (_, state) {
            final id = state.pathParameters['itemId']!;
            final query = state.uri.queryParameters;
            return MaterialPage<void>(
              key: state.pageKey,
              child: ItemDetailScreen(
                key: ValueKey(
                  '$id|${query['serverId'] ?? ''}|'
                  '${query['seasonContext'] ?? ''}',
                ),
                itemId: id,
                serverId: query['serverId'],
                autoPlay: query['autoPlay'] == 'true',
                contextSeasonId: query['seasonContext'],
              ),
            );
          },
        ),
        GoRoute(
          path: Destinations.videoPlayer,
          builder: (_, _) => const Scaffold(body: Text('video player')),
        ),
      ],
    );
    addTearDown(router.dispose);
    await tester.pumpWidget(
      MaterialApp.router(
        theme: AppTheme.buildTheme(ThemeRegistry.active),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        routerConfig: router,
      ),
    );
    for (final id in ids) {
      unawaited(router.push(Destinations.item(id, serverId: 'srv1')));
      await settle(tester);
    }
  }

  Future<void> unmount(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 5));
  }

  /// The item ids of the pages in the stack, home left out.
  List<String> stack() => [
    for (final match in router.routerDelegate.currentConfiguration.matches)
      if (match is ImperativeRouteMatch) match.matches.uri.pathSegments.last,
  ];

  Future<void> key(WidgetTester tester, LogicalKeyboardKey key) async {
    await tester.sendKeyEvent(key);
    await settle(tester);
  }

  bool focusOnPlay() =>
      FocusManager.instance.primaryFocus?.debugLabel == 'detailInitialContent';

  /// Presses Play on the page on top and leaves the player once playback has
  /// moved on to [last].
  Future<void> playUntil(WidgetTester tester, Map<String, dynamic> last) async {
    expect(focusOnPlay(), isTrue);
    await key(tester, LogicalKeyboardKey.select);
    expect(find.text('video player'), findsOneWidget);
    playback.lastPlayedItem = AggregatedItem(
      id: last['Id'] as String,
      serverId: 'srv1',
      rawData: last,
    );
    router.pop();
    await settle(tester);
  }

  /// Presses Back until home, giving the stack after each press and checking
  /// that focus has somewhere to go on every page.
  Future<List<List<String>>> backOut(WidgetTester tester) async {
    final seen = <List<String>>[];
    while (stack().isNotEmpty) {
      router.pop();
      await settle(tester);
      final focus = FocusManager.instance.primaryFocus;
      expect(
        focus is FocusScopeNode || focus == null,
        isFalse,
        reason: 'focus is lost on ${stack()}',
      );
      seen.add(stack());
    }
    expect(find.text('home'), findsOneWidget);
    return seen;
  }

  /// The tab whose season picker needs every episode of the show.
  Future<void> openAllEpisodes(WidgetTester tester) async {
    await tester.tap(find.text('Episodes').last);
    await settle(tester);
  }

  /// The queue's ids, the one it starts on and from where.
  List<Object> playedNow() {
    final queue = playback.queues.single;
    final args = playback.started.single;
    return [
      [for (final e in queue) e.id],
      queue[args[#startIndex] as int].id,
      args[#startPosition] as Duration,
    ];
  }

  group('A1 an episode plays itself', () {
    // The shape one server answers with: the episode Continue Watching names
    // is listed under another id, in a season and a show of other ids.
    const user = {'Played': false, 'PlaybackPositionTicks': 6000000000};
    final opened = _ep(
      6,
      2,
      id: 'mine',
      seriesId: 'show-b',
      seasonId: 's6-b',
      user: user,
    );

    testWidgets('when the season lists it under another id', (tester) async {
      serve([for (var e = 1; e <= 4; e++) _ep(6, e)]);
      api.items['mine'] = {
        ...opened,
        'MediaSources': [
          for (final id in ['mine', 's6e2'])
            {
              'Id': 'mediasource_$id',
              'Container': 'strm',
              'MediaStreams': const [],
            },
        ],
      };
      api.seasons['s6-b'] = api.seasons['s6']!;
      await open(tester, ['mine']);
      await playUntil(tester, api.items['mine']!);

      expect(playedNow(), [
        ['s6e1', 'mine', 's6e3', 's6e4'],
        'mine',
        const Duration(minutes: 10),
      ]);
      expect(
        playback.started.single[#mediaSourceId],
        'mediasource_mine',
        reason: 'its own id decides the version',
      );
      expect(stack(), ['mine']);
      await unmount(tester);
    });

    testWidgets('when the season lacks it', (tester) async {
      serve([
        for (final e in [1, 3]) _ep(6, e),
      ]);
      api.items['mine'] = opened;
      api.seasons['s6-b'] = api.seasons['s6']!;
      await open(tester, ['mine']);
      await playUntil(tester, opened);
      expect(playedNow(), [
        ['s6e1', 'mine', 's6e3'],
        'mine',
        const Duration(minutes: 10),
      ]);
      await unmount(tester);
    });

    testWidgets('alone when the list is of another season', (tester) async {
      serve([
        for (final e in [1, 2]) _ep(1, e),
      ]);
      api.items['mine'] = opened;
      api.seasons['s6-b'] = api.seasons['s1']!;
      await open(tester, ['mine']);
      await playUntil(tester, opened);
      expect(playedNow(), [
        ['mine'],
        'mine',
        const Duration(minutes: 10),
      ]);
      await unmount(tester);
    });
  });

  group('A2 the episode part way through comes first', () {
    const partWay = {'Played': false, 'PlaybackPositionTicks': 6000000000};
    final show = [_ep(1, 1), _ep(1, 2), _ep(1, 3, user: partWay)];

    testWidgets('on a show with nothing finished', (tester) async {
      serve(show);
      await open(tester, ['show']);
      await playUntil(tester, show.last);
      expect(playedNow(), [
        ['s1e1', 's1e2', 's1e3'],
        's1e3',
        const Duration(minutes: 10),
      ]);
      await unmount(tester);
    });

    testWidgets('on a season, before the first not watched', (tester) async {
      serve(show);
      await open(tester, ['s1']);
      await playUntil(tester, show.last);
      expect(playedNow(), [
        ['s1e1', 's1e2', 's1e3'],
        's1e3',
        const Duration(minutes: 10),
      ]);
      await unmount(tester);
    });

    testWidgets('and a show never watched starts at its first', (tester) async {
      await open(tester, ['show']);
      await playUntil(tester, _ep(1, 1));
      expect(playedNow(), [
        ['s1e1', 's1e2', 's1e3'],
        's1e1',
        Duration.zero,
      ]);
      await unmount(tester);
    });
  });

  group('B2 the pages after playback', () {
    for (final (from, name) in [
      (<String>[], 'home'),
      (['show'], "the show's page"),
      (['s1'], "the season's page"),
      (['show', 's1'], "the show's and the season's pages"),
    ]) {
      testWidgets('within a season, entered from $name', (tester) async {
        await open(tester, [...from, 's1e1']);
        await playUntil(tester, _ep(1, 3));
        expect(stack(), [...from, 's1e3']);
        expect(focusOnPlay(), isTrue);
        expect(await backOut(tester), [
          for (var n = from.length; n >= 0; n--) from.take(n).toList(),
        ]);
        await unmount(tester);
      });

      testWidgets('into the next season, entered from $name', (tester) async {
        await open(tester, [...from, 's1e3']);
        await playUntil(tester, _ep(2, 1));
        final under = [for (final id in from) id == 's1' ? 's2' : id];
        expect(stack(), [...under, 's2e1']);
        expect(focusOnPlay(), isTrue);
        expect(await backOut(tester), [
          for (var n = under.length; n >= 0; n--) under.take(n).toList(),
        ]);
        await unmount(tester);
      });
    }

    testWidgets("a season's page follows playback started on it", (
      tester,
    ) async {
      await open(tester, ['show', 's1']);
      await playUntil(tester, _ep(2, 2));
      expect(stack(), ['show', 's2']);
      expect(await backOut(tester), [
        ['show'],
        <String>[],
      ]);
      await unmount(tester);
    });

    testWidgets('a season under two ids is one season', (tester) async {
      await open(tester, ['s1', 's1e1']);
      await playUntil(
        tester,
        api.items['twin'] = _ep(
          1,
          2,
          id: 'twin',
          seriesId: 'show-b',
          seasonId: 's1-b',
        ),
      );
      expect(stack(), ['s1', 'twin']);
      await unmount(tester);
    });

    testWidgets("a special keeps the season it's listed in", (tester) async {
      final special = _ep(0, 1);
      api.items['s0e1'] = special;
      api.seasons['s1'] = [_ep(1, 1), special, _ep(1, 2)];
      await open(tester, ['s1', 's1e1']);
      await playUntil(tester, special);
      expect(stack(), ['s1', 's0e1']);
      expect(await backOut(tester), [
        ['s1'],
        <String>[],
      ]);
      await unmount(tester);
    });
  });

  group('B1 in Frost', () {
    /// Up to the tabs, then onto Episodes and into its list.
    Future<void> openEpisodeCard(WidgetTester tester, String name) async {
      await tester.tap(find.text('Episodes').last);
      await settle(tester);
      await tester.tap(find.text(name).last);
      await settle(tester);
    }

    testWidgets('an episode opened from an episode takes its place', (
      tester,
    ) async {
      await open(tester, ['s1', 's1e1']);
      await openEpisodeCard(tester, 'Part 1.2');
      expect(stack(), ['s1', 's1e2']);
      expect(await backOut(tester), [
        ['s1'],
        <String>[],
      ]);
      await unmount(tester);
    });

    testWidgets("an episode opened from a season's page goes over it", (
      tester,
    ) async {
      await open(tester, ['s1']);
      await openEpisodeCard(tester, 'Part 1.2');
      expect(stack(), ['s1', 's1e2']);
      await unmount(tester);
    });

    testWidgets('the entry for this very episode plays it', (tester) async {
      api.items['mine'] = _ep(1, 2, id: 'mine', seasonId: 's1-b');
      api.seasons['s1-b'] = api.seasons['s1']!;
      await open(tester, ['mine']);
      await openEpisodeCard(tester, 'Part 1.2');
      expect(find.text('video player'), findsOneWidget);
      expect(playedNow()[1], 'mine');
      await unmount(tester);
    });
  });

  // The styles that list a season's episodes on an episode's page. Nouveau
  // lists none there, Kids plays them in place, and Marquee turns an episode's
  // page into its show's.
  group('B1 every style', () {
    for (final style in const [
      DetailScreenStyle.classic,
      DetailScreenStyle.modern,
      DetailScreenStyle.spotlight,
      DetailScreenStyle.minimalist,
      DetailScreenStyle.stage,
      DetailScreenStyle.premiere,
    ]) {
      testWidgets('${style.name} replaces an episode by the next one opened', (
        tester,
      ) async {
        await prefs.set(UserPreferences.detailScreenStyle, style);
        await open(tester, ['s1', 's1e1']);
        final name = find.textContaining('Part 1.2');
        if (name.evaluate().isEmpty) {
          for (final tab in ['Episodes', 'More Episodes']) {
            if (find.text(tab).evaluate().isEmpty) continue;
            await tester.tap(find.text(tab).last, warnIfMissed: false);
            await settle(tester);
          }
        }
        await tester.ensureVisible(name.last);
        await settle(tester);
        await tester.tap(name.last);
        await settle(tester);
        expect(stack(), ['s1', 's1e2']);
        expect(await backOut(tester), [
          ['s1'],
          <String>[],
        ]);
        await unmount(tester);
      });
    }

    /// What the season picker of a style calls.
    void pickSeason(WidgetTester tester, int number) {
      final page = find.byType(FrostDetailContent).last;
      openSeasonPage(
        tester.element(page),
        tester.widget<FrostDetailContent>(page).viewModel,
        number,
      );
    }

    testWidgets(
      "a season opened from an episode takes the show's pages' place",
      (tester) async {
        await open(tester, ['show', 's1', 's1e1']);
        await openAllEpisodes(tester);
        pickSeason(tester, 2);
        await settle(tester);
        expect(stack(), ['show', 's2']);
        expect(focusOnPlay(), isTrue);
        await unmount(tester);
      },
    );

    testWidgets('the season an episode was opened from comes back up', (
      tester,
    ) async {
      await open(tester, ['show', 's1', 's1e1']);
      await openAllEpisodes(tester);
      pickSeason(tester, 1);
      await settle(tester);
      expect(stack(), ['show', 's1']);
      await unmount(tester);
    });

    testWidgets("a season opened from the show goes over the show's page", (
      tester,
    ) async {
      await open(tester, ['show']);
      pickSeason(tester, 2);
      await settle(tester);
      expect(stack(), ['show', 's2']);
      await unmount(tester);
    });
  });

  testWidgets(
    'a library listing both files of an episode opens the other one',
    (tester) async {
      final other = _ep(1, 2, id: 'other');
      api.items['other'] = {...other, 'Name': 'The other file'};
      api.seasons['s1'] = [
        ...api.seasons['s1']!.take(2),
        api.items['other']!,
        api.seasons['s1']!.last,
      ];
      await open(tester, ['s1e2']);
      await openAllEpisodes(tester);
      await tester.tap(find.text('The other file').last);
      await settle(tester);
      expect(stack(), ['other']);
      expect(playback.started, isEmpty);
      await unmount(tester);
    },
  );

  // Two copies of a show, one a version each, as one server answers: every
  // episode lists both versions, the opened copy's own first, and the season's
  // list has the other copy's.
  group('the version and tracks of an episode left part way', () {
    const picked = '中上英下-YY_ASS';
    List<Map<String, dynamic>> tracks(List<(String, String, String)> list) => [
      {'Type': 'Video', 'Index': 0, 'Codec': 'h264'},
      for (final (i, (type, language, title)) in list.indexed)
        {
          'Type': type,
          'Index': i + 1,
          'Language': language,
          'Title': title,
          'DisplayTitle': title,
          'Codec': type == 'Audio' ? 'ac3' : 'ass',
        },
    ];
    final small = tracks([
      ('Audio', 'eng', 'AC3 5.1'),
      ('Subtitle', 'chi', '中上英下-R3_ASS'),
      ('Subtitle', 'chi', picked),
    ]);
    final large = tracks([
      ('Audio', 'eng', 'TrueHD 5.1'),
      ('Subtitle', 'eng', 'English'),
      ('Subtitle', 'ger', 'German'),
    ]);

    late PlaybackManager manager;
    late _Resolver resolver;
    late FakePlayerBackend backend;

    Map<String, dynamic> episode(
      String copy,
      int number, {
      Map<String, dynamic> user = _user,
    }) => {
      ..._ep(
        6,
        number,
        id: '$copy$number',
        seriesId: 'show-$copy',
        seasonId: 's6-$copy',
        user: user,
      ),
      'MediaSources': [
        for (final of in {copy, 'small', 'large'})
          {
            'Id': 'mediasource_$of$number',
            'Name': of == 'small'
                ? 'Harbor.2006.S06E0$number.BluRay.1080p.x265.10bit'
                : 'Harbor.2006.S06E0$number.Remux.1080p.H.264.TrueHD 5.1-GRP',
            'Container': 'strm',
            'MediaStreams': const [],
          },
      ],
    };

    void serveBoth({Map<String, dynamic> third = _user}) {
      final listed = [
        for (var n = 1; n <= 4; n++)
          episode('large', n, user: n == 3 ? third : _user),
      ];
      api
        ..items = {
          'show': _show(),
          's6-large': {..._season(6), 'Id': 's6-large'},
          for (final e in listed) e['Id'] as String: e,
          for (var n = 1; n <= 4; n++)
            'small$n': episode('small', n, user: n == 3 ? third : _user),
        }
        ..seasons = {'s6-large': listed, 's6-small': listed}
        ..asked.clear();
    }

    /// As the app has it after a start.
    void startApp() {
      if (!playbackApi.answer.isCompleted) playbackApi.answer.complete();
      backend = FakePlayerBackend();
      resolver = _Resolver(playbackApi.streams);
      manager = PlaybackManager()
        ..setBackend(backend)
        ..setResolver(resolver);
      wireTrackSelectors(manager, prefs);
      wireTrackMemory(
        manager,
        prefs,
        clientFor: (_) => GetIt.instance<MediaServerClient>(),
        isDownloaded: (_) async => false,
      );
      GetIt.instance
        ..unregister<PlaybackManager>()
        ..registerSingleton<PlaybackManager>(manager);
    }

    List<String> rows(WidgetTester tester) {
      final buttons = find.byType(DetailActionButtons).last;
      return [
        for (final choice
            in tester
                .state<DetailActionButtonsState>(buttons)
                .trackChoices(AppLocalizations.of(tester.element(buttons))))
          choice.current,
      ];
    }

    setUp(() {
      for (var n = 1; n <= 4; n++) {
        playbackApi.streams
          ..['mediasource_small$n'] = small
          ..['mediasource_large$n'] = large;
      }
      serveBoth();
    });

    Future<void> closeApp(WidgetTester tester) async {
      await tester.runAsync(manager.stop);
      await unmount(tester);
      manager.dispose();
    }

    testWidgets('come back when it is opened again, and go on from there', (
      tester,
    ) async {
      startApp();
      await open(tester, ['small2']);
      await key(tester, LogicalKeyboardKey.select);
      expect(find.text('video player'), findsOneWidget);
      await manager.changeSubtitleTrack(3);
      api.asked.clear();

      // Episode 2 runs out.
      manager.clock = () => DateTime.now().add(const Duration(minutes: 45));
      manager.state.setPosition(backend.duration);
      backend.completed.add(true);
      await settle(tester);
      expect(resolver.asked.last.$1, 'large3');
      expect(resolver.asked.last.$2, 'mediasource_small3');
      expect(manager.subtitleStreamIndex, 3);
      expect(api.asked, isEmpty, reason: 'Play already asked about the next one');

      await tester.runAsync(manager.stop);
      await unmount(tester);
      manager.dispose();

      const left = {'Played': false, 'PlaybackPositionTicks': 6000000000};
      serveBoth(third: left);
      startApp();
      await open(tester, ['large3']);
      expect(rows(tester), containsAll([picked, contains('x265')]));
      expect(rows(tester), isNot(contains('German')));

      await key(tester, LogicalKeyboardKey.select);
      expect(resolver.asked, [
        ('large3', 'mediasource_small3', 3, const Duration(minutes: 10)),
      ]);
      expect(manager.subtitleStreamIndex, 3);

      resolver.asked.clear();
      await manager.nextInQueue();
      expect(resolver.asked.single.$1, 'large4');
      expect(resolver.asked.single.$2, 'mediasource_small4');
      expect(manager.subtitleStreamIndex, 3);
      await tester.runAsync(manager.stop);
      await unmount(tester);
      manager.dispose();
    });

    testWidgets('the most similar subtitle goes on when none has its title', (
      tester,
    ) async {
      playbackApi.streams['mediasource_small3'] = tracks([
        ('Audio', 'eng', 'AC3 5.1'),
        ('Subtitle', 'eng', 'English'),
        ('Subtitle', 'chi', '繁體'),
        ('Subtitle', 'chi', '中上英下-NEW_ASS'),
      ]);
      startApp();
      await open(tester, ['small2']);
      await key(tester, LogicalKeyboardKey.select);
      await manager.changeSubtitleTrack(3);
      await manager.nextInQueue();
      expect(manager.subtitleStreamIndex, 4);
      await manager.nextInQueue();
      expect(manager.subtitleStreamIndex, 3);
      await closeApp(tester);
    });

    testWidgets('each move asks about the episode about to play alone', (
      tester,
    ) async {
      startApp();
      await open(tester, ['small1']);
      await key(tester, LogicalKeyboardKey.select);
      api.asked.clear();
      resolver.asked.clear();
      for (var i = 0; i < 3; i++) {
        await manager.nextInQueue();
      }
      expect(
        [for (final ask in resolver.asked) (ask.$1, ask.$2)],
        [
          for (final n in [2, 3, 4]) ('large$n', 'mediasource_small$n'),
        ],
      );
      expect(api.asked, ['large3', 'large4']);
      await tester.runAsync(manager.stop);
      await unmount(tester);
      manager.dispose();
    });

    testWidgets("play from the show's and the season's page too", (
      tester,
    ) async {
      const left = {'Played': false, 'PlaybackPositionTicks': 6000000000};
      serveBoth(third: left);
      await prefs.setItemVersion('large3', 'mediasource_small3');
      await prefs.setItemSubtitleStreamIndex('large3', 3);
      for (final page in ['show', 's6-large']) {
        startApp();
        await open(tester, [page]);
        await key(tester, LogicalKeyboardKey.select);
        expect(resolver.asked, [
          ('large3', 'mediasource_small3', 3, const Duration(minutes: 10)),
        ], reason: page);
        await tester.runAsync(manager.stop);
        await unmount(tester);
        manager.dispose();
      }
    });

    /// Watches episode 2 on x265 with the second Chinese subtitle, then closes
    /// the app and starts it again.
    Future<void> watchSecond(WidgetTester tester) async {
      startApp();
      await open(tester, ['small2']);
      await key(tester, LogicalKeyboardKey.select);
      await manager.changeSubtitleTrack(3);
      await closeApp(tester);
      startApp();
      api
        ..asked.clear()
        ..lists.clear();
    }

    testWidgets('an episode never seen starts on the version of its show', (
      tester,
    ) async {
      await watchSecond(tester);
      await open(tester, ['large3']);
      expect(rows(tester), containsAll([picked, contains('x265')]));
      await key(tester, LogicalKeyboardKey.select);
      expect(resolver.asked.single.$1, 'large3');
      expect(resolver.asked.single.$2, 'mediasource_small3');
      expect(manager.subtitleStreamIndex, 3);
      await closeApp(tester);
    });

    testWidgets("it does from Home's direct play", (tester) async {
      await watchSecond(tester);
      await open(tester, []);
      unawaited(
        router.push(
          Destinations.item('large3', serverId: 'srv1', autoPlay: true),
        ),
      );
      await settle(tester);
      expect(resolver.asked.single.$2, 'mediasource_small3');
      expect(manager.subtitleStreamIndex, 3);
      await closeApp(tester);
    });

    testWidgets('it does when started without its page or versions', (
      tester,
    ) async {
      await watchSecond(tester);
      final light = {...episode('large', 3)}..remove('MediaSources');
      await manager.playItems([
        AggregatedItem(id: 'large3', serverId: 'srv1', rawData: light),
      ]);
      expect(resolver.asked.single.$2, 'mediasource_small3');
      expect(manager.subtitleStreamIndex, 3);
      expect(api.asked, ['large3']);
      await closeApp(tester);
    });

    testWidgets('a version picked by hand is what follows', (tester) async {
      await watchSecond(tester);
      await open(tester, ['large3']);
      tester
          .widget<FrostDetailContent>(find.byType(FrostDetailContent).last)
          .viewModel
          .pickVersion('mediasource_large3');
      await settle(tester);
      await key(tester, LogicalKeyboardKey.select);
      expect(resolver.asked.single.$2, 'mediasource_large3');
      await closeApp(tester);
      startApp();
      await open(tester, ['small4']);
      expect(rows(tester), contains(contains('Remux')));
      await key(tester, LogicalKeyboardKey.select);
      expect(resolver.asked.single.$2, 'mediasource_large4');
      await closeApp(tester);
    });

    testWidgets('an episode with nothing alike leaves the version of the show', (
      tester,
    ) async {
      final third = episode('large', 3);
      third['MediaSources'] = [
        for (final kind in ['2160p.HDR', '720p'])
          {
            'Id': 'other_$kind',
            'Name': 'Harbor.2006.S06E03.$kind.H.264',
            'MediaStreams': const [],
          },
      ];
      api.items['large3'] = third;
      api.seasons['s6-large']![2] = third;
      await watchSecond(tester);
      await open(tester, ['large3']);
      await key(tester, LogicalKeyboardKey.select);
      expect(resolver.asked.single.$2, 'other_2160p.HDR');
      await closeApp(tester);
      startApp();
      await open(tester, ['large4']);
      await key(tester, LogicalKeyboardKey.select);
      expect(resolver.asked.single.$2, 'mediasource_small4');
      await closeApp(tester);
    });

    testWidgets('a box set plays what is saved for the episode', (
      tester,
    ) async {
      api.items['box'] = {
        'Id': 'box',
        'Name': 'A Box',
        'Type': 'BoxSet',
        'UserData': _user,
      };
      api.boxSet = [episode('large', 3), episode('large', 4)];
      await prefs.setItemVersion('large3', 'mediasource_small3');
      await prefs.setItemSubtitleStreamIndex('large3', 3);
      startApp();
      await open(tester, ['box']);
      api.asked.clear();
      await key(tester, LogicalKeyboardKey.select);
      expect(resolver.asked.single.$1, 'large3');
      expect(resolver.asked.single.$2, 'mediasource_small3');
      expect(manager.subtitleStreamIndex, 3);
      expect(prefs.getItemVersion('large3'), 'mediasource_small3');
      expect(prefs.getItemSubtitleStreamIndex('large3'), 3);
      expect(api.asked, ['large3']);
      await manager.nextInQueue();
      expect(resolver.asked.last.$2, 'mediasource_small4');
      expect(api.asked, ['large3', 'large4']);
      await closeApp(tester);
    });

    testWidgets('Shuffle starts on what is saved, and asks one at a time', (
      tester,
    ) async {
      for (var n = 1; n <= 4; n++) {
        await prefs.setItemVersion('large$n', 'mediasource_small$n');
        await prefs.setItemSubtitleStreamIndex('large$n', 3);
      }
      startApp();
      await open(tester, ['s6-large']);
      final buttons = find.byType(DetailActionButtons).last;
      final state = tester.state<DetailActionButtonsState>(buttons);
      state.shuffleItem(state.context, state.widget.viewModel.item!);
      await settle(tester);
      expect(resolver.asked.single.$2, startsWith('mediasource_small'));
      expect(manager.subtitleStreamIndex, 3);
      api.asked.clear();
      await manager.nextInQueue();
      expect(resolver.asked.last.$2, startsWith('mediasource_small'));
      expect(api.asked, [resolver.asked.last.$1]);
      await closeApp(tester);
    });

    testWidgets("Modern's Up Next card plays what is saved too", (
      tester,
    ) async {
      await prefs.set(
        UserPreferences.detailScreenStyle,
        DetailScreenStyle.modern,
      );
      serveBoth(
        third: const {
          'Played': false,
          'PlaybackPositionTicks': 6000000000,
          'PlayedPercentage': 20.0,
        },
      );
      await prefs.setItemVersion('large3', 'mediasource_small3');
      await prefs.setItemSubtitleStreamIndex('large3', 3);
      startApp();
      await open(tester, ['s6-large']);
      api.asked.clear();
      tester.widget<UpNextCard>(find.byType(UpNextCard).first).onTap();
      await settle(tester);
      expect(resolver.asked.single.$1, 'large3');
      expect(resolver.asked.single.$2, 'mediasource_small3');
      expect(manager.subtitleStreamIndex, 3);
      await manager.nextInQueue();
      expect(resolver.asked.last.$2, 'mediasource_small4');
      await closeApp(tester);
    });

    /// A season of [count] episodes, each with both versions.
    void serveLong(int count) {
      final listed = [
        for (var n = 1; n <= count; n++) episode('large', n),
      ];
      api
        ..items = {
          'show': _show(),
          's6-large': {..._season(6), 'Id': 's6-large'},
          for (final e in listed) e['Id'] as String: e,
        }
        ..seasons = {'s6-large': listed};
    }

    testWidgets('a season of 500 is never asked for to play an episode', (
      tester,
    ) async {
      serveLong(500);
      for (final (page, items) in [
        ('large1', ['large2']),
        ('s6-large', ['large1', 'large2']),
      ]) {
        startApp();
        api.lists.clear();
        await open(tester, [page]);
        final opened = [...api.lists];
        api
          ..asked.clear()
          ..lists.clear();
        await key(tester, LogicalKeyboardKey.select);
        expect(api.lists, isEmpty, reason: page);
        expect(manager.queueService.items, hasLength(500));
        expect(api.asked.toSet(), items.toSet(), reason: page);
        api.asked.clear();
        for (var i = 0; i < 3; i++) {
          await manager.nextInQueue();
        }
        expect(api.lists, isEmpty, reason: page);
        expect(api.asked, ['large3', 'large4'], reason: page);
        expect(opened.where((f) => f!.contains('Media')), isEmpty);
        await closeApp(tester);
        await prefs.setItemVersion('large1', null);
      }
    });

    testWidgets("Play from the show's page asks for a light list", (
      tester,
    ) async {
      startApp();
      await open(tester, ['show']);
      api.lists.clear();
      await key(tester, LogicalKeyboardKey.select);
      expect(resolver.asked.single.$1, 'large1');
      expect(manager.queueService.items, hasLength(4));
      expect(api.lists, everyElement('Overview,RunTimeTicks,UserData'));
      await closeApp(tester);
    });

    List<String> queued() => [
      for (final item in manager.queueService.items) (item as AggregatedItem).id,
    ];

    /// Starts episode 2 from the show's page while no list comes.
    Future<Completer<void>> startAlone(WidgetTester tester) async {
      api.nextUp = [episode('large', 2)];
      (api.items['show']!['UserData'] as Map)['UnplayedItemCount'] = 5;
      // With wired rollover, as the app has it.
      startApp();
      manager.setNextSeasonItemsProvider(nextSeasonItemsProvider);
      final held = api.listHeld = Completer<void>();
      await open(tester, ['show']);
      await key(tester, LogicalKeyboardKey.select);
      await tester.pump(const Duration(seconds: 3));
      await tester.pump();
      expect(resolver.asked.map((ask) => ask.$1), ['large2']);
      expect(queued(), ['large2']);
      return held;
    }

    testWidgets('a season that comes late goes around the episode playing', (
      tester,
    ) async {
      final held = await startAlone(tester);
      held.complete();
      await settle(tester);
      expect(queued(), ['large1', 'large2', 'large3', 'large4']);
      expect(manager.queueService.currentIndex, 1);
      expect(resolver.asked, hasLength(1));
      await closeApp(tester);
    });

    testWidgets('but not around something else started meanwhile', (
      tester,
    ) async {
      final held = await startAlone(tester);
      final other = AggregatedItem(
        id: 'movie',
        serverId: 'srv1',
        rawData: const {'Id': 'movie', 'Type': 'Movie'},
      );
      await manager.playItems([other]);
      held.complete();
      await settle(tester);
      expect(queued(), ['movie']);
      await closeApp(tester);
    });

    testWidgets('one that never comes is asked for again at the end', (
      tester,
    ) async {
      await startAlone(tester);
      // The first requests stay unanswered.
      api.listHeld = null;
      manager.clock = () => DateTime.now().add(const Duration(minutes: 45));
      manager.state.setPosition(backend.duration);
      backend.completed.add(true);
      await settle(tester);
      expect(resolver.asked.last.$1, 'large3');
      expect(queued(), ['large2', 'large3', 'large4']);
      await closeApp(tester);
    });

    testWidgets("a refused season is asked for again at the end", (
      tester,
    ) async {
      api.nextUp = [episode('large', 2)];
      startApp();
      manager.setNextSeasonItemsProvider(nextSeasonItemsProvider);
      // Part watched, so Next Up says what plays.
      api.items['show'] = {
        ..._show(),
        'UserData': {
          'Played': false,
          'UnplayedItemCount': 3,
          'PlayedPercentage': 50.0,
        },
      };
      await open(tester, ['show']);
      api.refusesLists = true;
      await key(tester, LogicalKeyboardKey.select);
      expect(queued(), ['large2']);
      api.refusesLists = false;
      manager.clock = () => DateTime.now().add(const Duration(minutes: 45));
      manager.state.setPosition(backend.duration);
      backend.completed.add(true);
      await settle(tester);
      expect(resolver.asked.last.$1, 'large3');
      await closeApp(tester);
    });

    testWidgets("specials shown in the season stay when the show's page plays", (
      tester,
    ) async {
      final special = {
        ...episode('large', 9),
        'Id': 'special',
        'ParentIndexNumber': 0,
        'SeasonId': 's0',
      };
      final season = api.seasons['s6-large']!;
      api.items['special'] = special;
      api.seasons = {
        's6-large': [...season.take(2), special, ...season.skip(2)],
        's0': [special],
      };
      startApp();
      await open(tester, ['show']);
      await key(tester, LogicalKeyboardKey.select);
      expect(resolver.asked.single.$1, 'large1');
      expect(queued(), ['large1', 'large2', 'special', 'large3', 'large4']);
      await closeApp(tester);
    });

    testWidgets("Play from the show's page asks for one list at most", (
      tester,
    ) async {
      startApp();
      await open(tester, ['show']);
      api.lists.clear();
      await key(tester, LogicalKeyboardKey.select);
      expect(queued(), hasLength(4));
      expect(api.lists, hasLength(lessThan(2)));
      await closeApp(tester);
    });

    /// Episode 3 with three versions the names can't tell apart, of which only
    /// the second has the subtitle that was picked.
    void serveLevel() {
      final other = tracks([
        ('Audio', 'eng', 'AC3 5.1'),
        ('Subtitle', 'chi', '繁體'),
      ]);
      for (final id in ['mediasource_large3', 'one', 'three']) {
        playbackApi.streams[id] = other;
      }
      playbackApi.streams['two'] = small;
      final third = episode('large', 3);
      third['MediaSources'] = [
        for (final (id, group) in [('one', 'AA'), ('two', 'BB'), ('three', 'CC')])
          {
            'Id': id,
            'Name': 'Harbor.2006.S06E03.BluRay.1080p.x265.10bit-$group',
            'Container': 'strm',
            'MediaStreams': const [],
          },
      ];
      api.items['large3'] = third;
      api.seasons['s6-large']![2] = third;
      playbackApi.asked.clear();
    }

    ItemDetailViewModel page(WidgetTester tester) => tester
        .widget<FrostDetailContent>(find.byType(FrostDetailContent).last)
        .viewModel;

    testWidgets('level versions are settled by the subtitle on the page', (
      tester,
    ) async {
      await watchSecond(tester);
      serveLevel();
      await open(tester, ['large3']);
      expect(page(tester).shownVersionId, 'two');
      expect(rows(tester), contains(picked));
      expect(playbackApi.asked, ['one', 'two']);
      await page(tester).load();
      await settle(tester);
      expect(page(tester).shownVersionId, 'two');
      await key(tester, LogicalKeyboardKey.select);
      expect(resolver.asked.single.$2, 'two');
      expect(manager.subtitleStreamIndex, 3);
      expect(playbackApi.asked, ['one', 'two']);
      await closeApp(tester);
    });

    for (final style in [DetailScreenStyle.frost, DetailScreenStyle.stage]) {
      testWidgets('${style.name} names the version settled on at once', (
        tester,
      ) async {
        await watchSecond(tester);
        serveLevel();
        await prefs.set(UserPreferences.detailScreenStyle, style);
        final held = playbackApi.held = Completer<void>();
        await open(tester, ['large3']);
        expect(find.textContaining('10bit-AA'), findsOneWidget);
        held.complete();
        // Only what the settling itself redraws.
        await tester.pump();
        await tester.pump();
        expect(find.textContaining('10bit-BB'), findsOneWidget);
        expect(find.textContaining(picked), findsOneWidget);
        await closeApp(tester);
      });
    }

    testWidgets('a Play ends the asking', (tester) async {
      await watchSecond(tester);
      serveLevel();
      final held = playbackApi.held = Completer<void>();
      await open(tester, ['large3']);
      await key(tester, LogicalKeyboardKey.select);
      held.complete();
      await settle(tester);
      expect(playbackApi.asked, ['one']);
      await closeApp(tester);
    });

    testWidgets('and by the player alike, with the one after unaffected', (
      tester,
    ) async {
      serveLevel();
      startApp();
      await open(tester, ['small2']);
      await key(tester, LogicalKeyboardKey.select);
      await manager.changeSubtitleTrack(3);
      playbackApi.asked.clear();
      await manager.nextInQueue();
      expect(resolver.asked.last.$2, 'two');
      expect(playbackApi.asked, ['one', 'two']);
      await manager.nextInQueue();
      expect(resolver.asked.last.$2, 'mediasource_small4');
      expect(playbackApi.asked, ['one', 'two'], reason: 'no tie, no request');
      await closeApp(tester);
    });

    testWidgets('a server that refuses is not asked again', (tester) async {
      await watchSecond(tester);
      serveLevel();
      playbackApi.refused.add('one');
      await open(tester, ['large3']);
      expect(page(tester).shownVersionId, 'one');
      expect(playbackApi.asked, ['one']);
      await closeApp(tester);

      startApp();
      playbackApi.asked.clear();
      await manager.playItems([
        AggregatedItem(
          id: 'large3',
          serverId: 'srv1',
          rawData: {...api.items['large3']!},
        ),
      ]);
      expect(resolver.asked.single.$2, 'one');
      expect(playbackApi.asked, ['one']);
      await closeApp(tester);
    });

    for (final pick in [true, false]) {
      testWidgets('a ${pick ? 'pick' : 'Play'} during it keeps its version', (
        tester,
      ) async {
        await watchSecond(tester);
        serveLevel();
        final held = playbackApi.held = Completer<void>();
        await open(tester, ['large3']);
        expect(rows(tester), contains('Loading…'));
        final shown = page(tester);
        if (pick) {
          shown.pickVersion('three');
        } else {
          await key(tester, LogicalKeyboardKey.select);
          expect(resolver.asked.single.$2, 'one');
        }
        held.complete();
        await settle(tester);
        expect(shown.shownVersionId, pick ? 'three' : 'one');
        await closeApp(tester);
      });
    }

    testWidgets("Home's direct play waits for the version", (tester) async {
      await watchSecond(tester);
      serveLevel();
      final held = playbackApi.held = Completer<void>();
      await open(tester, []);
      unawaited(
        router.push(
          Destinations.item('large3', serverId: 'srv1', autoPlay: true),
        ),
      );
      await settle(tester);
      expect(resolver.asked, isEmpty);
      held.complete();
      await settle(tester);
      expect(resolver.asked.single.$2, 'two');
      await closeApp(tester);
    });

    testWidgets('with no episode known Play waits for the list', (tester) async {
      startApp();
      await open(tester, ['show']);
      final held = api.listHeld = Completer<void>();
      await key(tester, LogicalKeyboardKey.select);
      await tester.pump(const Duration(seconds: 8));
      await settle(tester);
      expect(resolver.asked, isEmpty);
      held.complete();
      await settle(tester);
      expect(resolver.asked.single.$1, 'large1');
      expect(manager.queueService.items, hasLength(4));
      await closeApp(tester);
    });

    testWidgets('a list that never comes holds Play for five seconds at most', (
      tester,
    ) async {
      api.nextUp = [episode('large', 1)];
      startApp();
      await open(tester, ['show']);
      final held = api.listHeld = Completer<void>();
      await key(tester, LogicalKeyboardKey.select);
      expect(resolver.asked, isEmpty);
      await tester.pump(const Duration(seconds: 3));
      await tester.pump();
      expect(resolver.asked.map((ask) => ask.$1), ['large1']);
      expect(manager.queueService.items, hasLength(1));

      held.complete();
      await settle(tester);
      expect(resolver.asked, hasLength(1));
      expect(queued(), ['large1', 'large2', 'large3', 'large4']);
      expect(manager.queueService.currentIndex, 0);
      await closeApp(tester);
    });

    testWidgets("Silo is asked and told under the show's own id", (
      tester,
    ) async {
      when(() => client.serverType).thenReturn(ServerType.silo);
      await prefs.setShowMemoryId('srv1', 'A Show', 'show-small');
      startApp();
      await open(tester, ['large3']);
      await key(tester, LogicalKeyboardKey.select);
      await manager.changeSubtitleTrack(3);
      await settle(tester);
      expect(api.choicesOf, hasLength(3));
      expect(api.choicesOf.toSet(), {'show-large'});
      await closeApp(tester);
    });

    testWidgets('a number saved without a version is not used', (tester) async {
      await prefs.setItemSubtitleStreamIndex('large3', 3);
      startApp();
      await open(tester, ['large3']);
      expect(rows(tester), isNot(contains('German')));
      await unmount(tester);
      manager.dispose();
    });
  });

  testWidgets('D the track rows of a version with no streams yet', (
    tester,
  ) async {
    api.items['s1e1'] = {
      ..._ep(1, 1),
      'MediaSources': [
        for (final id in ['s1e1', 'twin'])
          {
            'Id': 'mediasource_$id',
            'Name': 'Version $id',
            'Container': 'strm',
            'MediaStreams': const [],
          },
      ],
    };
    await open(tester, ['s1e1']);
    expect(playbackApi.asked, ['mediasource_s1e1']);
    expect(find.text('Loading…'), findsNWidgets(2));
    expect(focusOnPlay(), isTrue);

    playbackApi.answer.complete();
    await settle(tester);
    expect(find.text('Loading…'), findsNothing);
    expect(find.text('English AC3'), findsOneWidget);
    expect(focusOnPlay(), isTrue);

    // The one audio track is a stop on the way through the rows, and Select
    // on it opens nothing.
    String? row() => FocusManager.instance.primaryFocus?.debugLabel;
    final rows = <String?>[];
    await tester.tap(find.text('English AC3'));
    await settle(tester);
    expect(find.byType(Dialog), findsNothing);
    final audio = Focus.of(tester.element(find.text('English AC3')));
    audio.requestFocus();
    await settle(tester);
    await key(tester, LogicalKeyboardKey.select);
    expect(find.byType(Dialog), findsNothing);
    expect(audio.hasPrimaryFocus, isTrue);
    for (var i = 0; i < 2; i++) {
      await key(tester, LogicalKeyboardKey.arrowDown);
      rows.add(row());
    }
    expect(rows.toSet(), hasLength(2), reason: 'Down goes row by row: $rows');
    expect(
      Focus.of(tester.element(find.text('Version s1e1'))).hasPrimaryFocus,
      isTrue,
    );
    await unmount(tester);
  });
}
