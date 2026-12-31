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
import 'package:moonfin/ui/theme/app_theme.dart';
import 'package:moonfin/ui/widgets/focus/hub_focus_memory.dart';
import 'package:moonfin/util/platform_detection.dart';
import 'package:moonfin_design/moonfin_design.dart';
import 'package:playback_core/playback_core.dart';
import 'package:server_core/server_core.dart';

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
    return {
      'MediaSources': [
        {
          'Id': id,
          'MediaStreams': const [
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

class _ItemsApi extends Mock implements ItemsApi {
  late Map<String, Map<String, dynamic>> items;

  /// What each season id answers with.
  late Map<String, List<Map<String, dynamic>>> seasons;
  List<Map<String, dynamic>> nextUp = const [];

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
  }) async => _full(items[itemId]!);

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
  }) async => {
    'Items': seasonId == null
        ? [for (final list in seasons.values.toSet()) ...list]
        : seasons[seasonId] ?? const [],
  };
}

void main() {
  late _ItemsApi api;
  late _Playback playback;
  late _PlaybackApi playbackApi;
  late UserPreferences prefs;
  late GoRouter router;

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
    final client = _Client();
    api = _ItemsApi();
    serve([
      for (final s in [1, 2])
        for (var e = 1; e <= 3; e++) _ep(s, e),
    ]);
    when(
      () => api.getNextUp(
        parentId: any(named: 'parentId'),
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
    when(
      () => offline.getSeriesEpisodes(any()),
    ).thenAnswer((_) async => const []);
    when(
      () => offline.getSeasonEpisodes(any()),
    ).thenAnswer((_) async => const []);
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
      expect(focus is FocusScopeNode || focus == null, isFalse,
          reason: 'focus is lost on ${stack()}');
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
      serve([for (final e in [1, 3]) _ep(6, e)]);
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
      serve([for (final e in [1, 2]) _ep(1, e)]);
      api.items['mine'] = opened;
      api.seasons['s6-b'] = api.seasons['s1']!;
      await open(tester, ['mine']);
      await playUntil(tester, opened);
      expect(playedNow(), [['mine'], 'mine', const Duration(minutes: 10)]);
      await unmount(tester);
    });
  });

  group('A2 the episode part way through comes first', () {
    const partWay = {'Played': false, 'PlaybackPositionTicks': 6000000000};
    final show = [
      _ep(1, 1),
      _ep(1, 2),
      _ep(1, 3, user: partWay),
    ];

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
      expect(playedNow(), [['s1e1', 's1e2', 's1e3'], 's1e1', Duration.zero]);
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

    testWidgets("a season opened from an episode takes the show's pages' place",
        (tester) async {
      await open(tester, ['show', 's1', 's1e1']);
      await openAllEpisodes(tester);
      pickSeason(tester, 2);
      await settle(tester);
      expect(stack(), ['show', 's2']);
      expect(focusOnPlay(), isTrue);
      await unmount(tester);
    });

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
