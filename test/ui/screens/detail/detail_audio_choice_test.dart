import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:go_router/go_router.dart';
import 'package:jellyfin_preference/jellyfin_preference.dart';
import 'package:mocktail/mocktail.dart';
import 'package:moonfin/auth/repositories/user_repository.dart';
import 'package:moonfin/data/models/aggregated_item.dart';
import 'package:moonfin/data/models/series_track_preference.dart';
import 'package:moonfin/data/repositories/offline_repository.dart';
import 'package:moonfin/data/services/plugin_sync_service.dart';
import 'package:moonfin/data/viewmodels/item_detail_view_model.dart';
import 'package:moonfin/l10n/app_localizations.dart';
import 'package:moonfin/preference/preference_constants.dart';
import 'package:moonfin/preference/seerr_preferences.dart';
import 'package:moonfin/preference/user_preferences.dart';
import 'package:moonfin/ui/navigation/destinations.dart';
import 'package:moonfin/ui/screens/detail/detail_buttons.dart';
import 'package:moonfin/ui/screens/detail/item_detail_screen.dart';
import 'package:moonfin/util/detail_track_highlight.dart';
import 'package:playback_core/playback_core.dart';
import 'package:server_plex/src/plex_item_mapper.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _ViewModel extends Mock implements ItemDetailViewModel {}

class _Sync extends Mock implements PluginSyncService {}

class _SeerrPrefs extends Mock implements SeerrPreferences {}

class _Users extends Mock implements UserRepository {}

class _Offline extends Mock implements OfflineRepository {}

class _Playback extends Mock implements PlaybackManager {}

class _Queue extends Mock implements QueueService {}

/// An episode whose file flags the English dub, while the server would start
/// on [serverAudio].
AggregatedItem _episode({int? serverAudio}) => AggregatedItem(
  id: 'episode-1',
  serverId: 'server-1',
  rawData: {
    'Id': 'episode-1',
    'Name': 'Episode',
    'Type': 'Episode',
    'SeriesId': 'series-1',
    'MediaSources': [
      {
        'Id': 'episode-1',
        'DefaultAudioStreamIndex': ?serverAudio,
        'MediaStreams': [
          {
            'Type': 'Audio',
            'Index': 1,
            'Language': 'eng',
            'DisplayTitle': 'English',
            'IsDefault': true,
          },
          {
            'Type': 'Audio',
            'Index': 2,
            'Language': 'jpn',
            'DisplayTitle': 'Japanese',
          },
          {
            'Type': 'Subtitle',
            'Index': 3,
            'Language': 'eng',
            'DisplayTitle': 'English subtitles',
            'Codec': 'subrip',
          },
        ],
      },
    ],
  },
);

/// The same kind of episode from Plex, which selected the Japanese track.
AggregatedItem _plexEpisode() => AggregatedItem(
  id: '1715',
  serverId: 'server-1',
  rawData: plexItemToJellyfin({
    'ratingKey': '1715',
    'type': 'episode',
    'title': 'Episode',
    'Media': [
      {
        'id': 3720,
        'Part': [
          {
            'id': 3721,
            'Stream': [
              {
                'id': 1,
                'index': 1,
                'streamType': 2,
                'languageCode': 'eng',
                'default': true,
              },
              {
                'id': 2,
                'index': 2,
                'streamType': 2,
                'languageCode': 'jpn',
                'selected': true,
              },
              {
                'id': 3,
                'index': 3,
                'streamType': 3,
                'languageCode': 'eng',
                'codec': 'srt',
              },
            ],
          },
        ],
      },
    ],
  }),
);

void main() {
  late UserPreferences prefs;
  late _Playback playback;

  setUpAll(() => registerFallbackValue(Duration.zero));

  setUp(() async {
    await GetIt.instance.reset();
    SharedPreferences.setMockInitialValues({});
    final store = PreferenceStore();
    await store.init();
    prefs = UserPreferences(store);
    await prefs.set(UserPreferences.defaultSubtitleLanguage, 'eng');
    await prefs.set(UserPreferences.subtitleMode, SubtitleMode.foreign);
    GetIt.instance.registerSingleton<UserPreferences>(prefs);

    final sync = _Sync();
    when(() => sync.seerrAvailable).thenReturn(false);
    GetIt.instance.registerSingleton<PluginSyncService>(sync);

    final seerrPrefs = _SeerrPrefs();
    when(() => seerrPrefs.showRequestStatus).thenReturn(false);
    GetIt.instance.registerSingleton<SeerrPreferences>(seerrPrefs);

    final users = _Users();
    when(() => users.currentUserStream).thenAnswer((_) => const Stream.empty());
    GetIt.instance.registerSingleton<UserRepository>(users);

    final offline = _Offline();
    when(() => offline.getItem(any())).thenAnswer((_) async => null);
    GetIt.instance.registerSingleton<OfflineRepository>(offline);

    playback = _Playback();
    when(() => playback.queueService).thenReturn(_Queue());
    GetIt.instance.registerSingleton<PlaybackManager>(playback);
  });

  tearDown(() => GetIt.instance.reset());

  int? audioPick;

  Future<DetailActionButtonsState> open(
    WidgetTester tester,
    AggregatedItem item, {
    List<AggregatedItem> others = const [],
    bool loading = false,
  }) async {
    audioPick = null;
    tester.view.physicalSize = const Size(1920, 1080);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final vm = _ViewModel();
    when(() => vm.item).thenReturn(item);
    when(() => vm.isSeerrOnly).thenReturn(false);
    when(() => vm.actionsSettled).thenReturn(true);
    when(() => vm.supportsPersonalRating).thenReturn(false);
    when(() => vm.searchesYouTubeForTrailer).thenReturn(false);
    when(() => vm.features).thenReturn(const []);
    when(() => vm.episodes).thenReturn([item, ...others]);
    when(() => vm.isLoadingVersion(any())).thenReturn(loading);
    when(() => vm.selectedAudioIndex).thenAnswer((_) => audioPick);
    when(() => vm.selectedAudioIndex = any()).thenAnswer((call) {
      return audioPick = call.positionalArguments.first as int?;
    });

    final router = GoRouter(
      routes: [
        GoRoute(
          path: '/',
          builder: (_, _) => Scaffold(
            body: SingleChildScrollView(
              child: DetailActionButtons(
                viewModel: vm,
                itemId: item.id,
                onSelectedMediaSourceChanged: (_) {},
              ),
            ),
          ),
        ),
        GoRoute(
          path: Destinations.videoPlayer,
          builder: (_, _) => const Text('video player'),
        ),
      ],
    );
    addTearDown(router.dispose);
    await tester.pumpWidget(
      MaterialApp.router(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: const [Locale('en')],
        routerConfig: router,
      ),
    );
    await tester.pump();
    return tester.state(find.byType(DetailActionButtons));
  }

  /// What the page says will play, as (audio, subtitles).
  Future<(String, String)> shown(
    WidgetTester tester,
    AggregatedItem item,
  ) async {
    final state = await open(tester, item);
    final choices = {
      for (final choice in state.trackChoices(
        AppLocalizations.of(state.context),
      ))
        choice.kind: choice.current,
    };
    return (choices[DetailButton.audio]!, choices[DetailButton.subtitles]!);
  }

  /// What pressing Play hands the player, as (audio, subtitles).
  Future<(Object?, Object?)> played(
    WidgetTester tester,
    AggregatedItem item,
  ) async {
    Map<Symbol, dynamic>? sent;
    when(
      () => playback.bringupState,
    ).thenReturn(const PlaybackBringupState.idle());
    when(() => playback.playbackDeferredToExternalPlayer).thenReturn(false);
    when(
      () => playback.playItems(
        any(),
        startIndex: any(named: 'startIndex'),
        startPosition: any(named: 'startPosition'),
        audioStreamIndex: any(named: 'audioStreamIndex'),
        subtitleStreamIndex: any(named: 'subtitleStreamIndex'),
        mediaSourceId: any(named: 'mediaSourceId'),
        pinMediaSource: any(named: 'pinMediaSource'),
        audioSelectionExplicit: any(named: 'audioSelectionExplicit'),
        subtitleSelectionExplicit: any(named: 'subtitleSelectionExplicit'),
        enableDirectPlay: any(named: 'enableDirectPlay'),
        enableDirectStream: any(named: 'enableDirectStream'),
      ),
    ).thenAnswer((call) async => sent = call.namedArguments);

    await open(tester, item);
    await tester.tap(find.text('Play'));
    await tester.pumpAndSettle();
    expect(find.text('video player'), findsOneWidget);
    return (sent?[#audioStreamIndex], sent?[#subtitleStreamIndex]);
  }

  testWidgets("Play sends the server's audio and the subtitles it brings", (
    tester,
  ) async {
    expect(await played(tester, _episode(serverAudio: 2)), (2, 3));
  });

  testWidgets('Play sends the track Plex selected', (tester) async {
    expect(await played(tester, _plexEpisode()), (2, 3));
  });

  testWidgets("Play leaves out the audio picked in the last show", (
    tester,
  ) async {
    when(() => playback.lastExplicitAudioLanguage).thenReturn('eng');
    when(() => playback.lastExplicitAudioIndex).thenReturn(1);
    expect(await played(tester, _plexEpisode()), (2, 3));
  });

  test("marks subtitles without the last show's choice", () {
    when(() => playback.lastExplicitSubtitleEnabled).thenReturn(false);
    when(() => playback.lastExplicitSubtitleLanguage).thenReturn('fre');
    final streams = [
      for (final s in _episode().mediaSources.first['MediaStreams'] as List)
        Map<String, dynamic>.of(s as Map<String, dynamic>),
    ];
    expect(
      highlightedSubtitleIndex(
        subtitleStreams: streams.where((s) => s['Type'] == 'Subtitle').toList(),
        audioStreams: streams.where((s) => s['Type'] == 'Audio').toList(),
        activeAudioIndex: 2,
      ),
      3,
    );
  });

  testWidgets("names the server's audio and the subtitles it brings", (
    tester,
  ) async {
    expect(await shown(tester, _episode(serverAudio: 2)), (
      'Japanese',
      'English subtitles',
    ));
  });

  testWidgets('keeps foreign only subtitles off for English audio', (
    tester,
  ) async {
    expect(await shown(tester, _episode(serverAudio: 1)), ('English', 'None'));
  });

  testWidgets('names the English track when the server names none', (
    tester,
  ) async {
    expect(await shown(tester, _episode()), ('English', 'None'));
  });

  testWidgets("names the series' remembered audio over the server's", (
    tester,
  ) async {
    await prefs.setSeriesAudioPreference(
      'series-1',
      const SeriesTrackPreference(language: 'jpn'),
    );
    expect(await shown(tester, _episode(serverAudio: 1)), (
      'Japanese',
      'English subtitles',
    ));
  });

  // The other copy of the show has series ids of its own, and an older choice.
  testWidgets('an audio track picked here is the one choice for every copy of '
      'the show', (tester) async {
    const older = SeriesTrackPreference(language: 'eng', title: 'English');
    for (final id in ['series-1', 'series-2', 'series-3']) {
      await prefs.setSeriesAudioPreference(id, older);
    }
    AggregatedItem listed(String series, String name) => AggregatedItem(
      id: 'of-$series',
      serverId: 'server-1',
      rawData: {
        'Id': 'of-$series',
        'Type': 'Episode',
        'SeriesId': series,
        'SeriesName': name,
      },
    );
    final state = await open(
      tester,
      AggregatedItem(
        id: 'episode-1',
        serverId: 'server-1',
        rawData: {..._episode().rawData, 'SeriesName': 'A Show'},
      ),
    );
    state.openTrackPicker(DetailButton.audio);
    await tester.pumpAndSettle();
    await tester.tap(find.textContaining('Japanese').last);
    await tester.pumpAndSettle();

    expect(audioPick, 2);
    final audio = _episode().mediaSources.first['MediaStreams'] as List;
    int? starts(AggregatedItem item) => highlightedAudioIndex(
      audioStreams: audio.take(2).toList().cast(),
      item: item,
    );
    expect(starts(listed('series-1', 'A Show')), 2);
    expect(starts(listed('series-2', 'A Show')), 2);
    expect(starts(listed('series-3', 'Another')), 1);
  });

  group('the track rows', () {
    AggregatedItem withStreams(List<Map<String, dynamic>> streams) =>
        AggregatedItem(
          id: 'episode-1',
          serverId: 'server-1',
          rawData: {
            ..._episode().rawData,
            'MediaSources': [
              {'Id': 'a', 'Name': 'A', 'MediaStreams': streams},
              {'Id': 'b', 'Name': 'B'},
            ],
          },
        );

    Future<List<(DetailButton, String, bool)>> rows(
      WidgetTester tester,
      AggregatedItem item, {
      bool loading = false,
    }) async {
      final state = await open(tester, item, loading: loading);
      return [
        for (final c in state.trackChoices(
          AppLocalizations.of(state.context),
        ))
          (c.kind, c.current, c.opens),
      ];
    }

    testWidgets('say so while the tracks are on their way', (tester) async {
      expect(await rows(tester, withStreams(const []), loading: true), [
        (DetailButton.audio, 'Loading…', false),
        (DetailButton.subtitles, 'Loading…', false),
        (DetailButton.version, 'A', true),
      ]);
    });

    testWidgets('leave out tracks nothing is known of', (tester) async {
      expect(await rows(tester, withStreams(const [])), [
        (DetailButton.version, 'A', true),
      ]);
    });

    testWidgets('name the one audio track without a picker', (tester) async {
      const one = [
        {'Type': 'Audio', 'Index': 1, 'DisplayTitle': 'English'},
      ];
      final item = withStreams(one);
      expect(await rows(tester, item), [
        (DetailButton.audio, 'English', false),
        (DetailButton.version, 'A', true),
      ]);
      tester
          .state<DetailActionButtonsState>(find.byType(DetailActionButtons))
          .openTrackPicker(DetailButton.audio);
      await tester.pumpAndSettle();
      expect(find.textContaining('1 - English'), findsNothing);
    });
  });
}
