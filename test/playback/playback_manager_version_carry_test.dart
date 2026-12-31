import 'dart:async';

import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moonfin/data/models/aggregated_item.dart';
import 'package:moonfin/di/modules/playback_module.dart';
import 'package:moonfin/preference/user_preferences.dart';
import 'package:playback_core/playback_core.dart';
import 'package:server_core/server_core.dart';

import '../util/fake_player_backend.dart';
import '../util/media_segment_fakes.dart';

typedef _Ask = ({String item, String? version, bool pinned, int? audio});

/// Plays the version asked for, else the item's default, out of every version
/// the server holds.
class _Resolver extends MediaStreamResolver {
  _Resolver(this.server);

  final Map<String, List<Map<String, dynamic>>> server;
  final asks = <_Ask>[];
  var transcodes = false;
  var fails = false;

  /// The version played when none is asked for, when it isn't the first.
  final defaults = <String, String>{};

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
    final id = (mediaItem as AggregatedItem).id;
    asks.add((
      item: id,
      version: mediaSourceId,
      pinned: pinMediaSource,
      audio: audioStreamIndex,
    ));
    if (fails) throw StateError('no stream');
    final wanted = mediaSourceId ?? defaults[id];
    final source = server[id]!.firstWhere(
      (s) => s['Id'] == wanted,
      orElse: () => server[id]!.first,
    );
    return StreamResolutionResult(
      streamUrl: 'http://server.test/${asks.length}',
      mediaSourceId: source['Id'] as String,
      playSessionId: 'session-${asks.length}',
      playMethod: transcodes
          ? StreamPlayMethod.transcode
          : StreamPlayMethod.directPlay,
      mediaStreams: (source['MediaStreams'] as List).cast(),
      selectedAudioStreamIndex: 1,
      sourceBitrate: source['Bitrate'] as int?,
    );
  }
}

class _Items extends Fake implements ItemsApi {
  _Items(this.server);

  final Map<String, List<Map<String, dynamic>>> server;
  final asked = <String>[];
  Future<void> Function(String id)? before;

  @override
  Future<Map<String, dynamic>> getItem(
    String itemId, {
    String? mediaSourceId,
    String? fields,
  }) async {
    asked.add(itemId);
    await before?.call(itemId);
    return {'Id': itemId, 'MediaSources': server[itemId]};
  }
}

class _Client extends FakeClient {
  _Client(this._items, this.serverType);

  final _Items _items;
  @override
  final ServerType serverType;
  @override
  ItemsApi get itemsApi => _items;
}

Map<String, dynamic> _track(String type, int index, String language) => {
  'Type': type,
  'Index': index,
  'Language': language,
  'Codec': type == 'Audio' ? 'aac' : 'subrip',
};

Map<String, dynamic> _source(
  String id,
  String name, {
  List<Map<String, dynamic>>? tracks,
}) => {
  'Id': id,
  'Name': name,
  'MediaStreams': [
    {
      'Type': 'Video',
      'Index': 0,
      'Codec': 'h264',
      'Width': 1920,
      'Height': 1080,
    },
    ...tracks ?? [_track('Audio', 1, 'jpn')],
  ],
};

AggregatedItem _item(
  String id,
  List<Map<String, dynamic>> sources, {
  String series = 'show',
  String type = 'Episode',
  bool listsSources = true,
}) => AggregatedItem(
  id: id,
  serverId: 's',
  rawData: {
    'Id': id,
    'Type': type,
    'Name': id,
    'SeriesId': ?(type == 'Episode' ? series : null),
    'SeriesName': ?(type == 'Episode' ? series : null),
    if (listsSources) 'MediaSources': sources,
    if (listsSources) 'MediaStreams': sources.first['MediaStreams'],
  },
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  // Every episode has A, the server's default, and B.
  final server = <String, List<Map<String, dynamic>>>{
    for (final e in ['e1', 'e2', 'e3', 'other', 'movie'])
      e: [_source('$e-a', 'A'), _source('$e-b', 'B')],
    'single': [_source('single-a', 'B')],
  };

  late FakePlayerBackend backend;
  late _Resolver resolver;
  late _Items items;
  late PlaybackManager manager;
  late Set<String> downloads;
  late UserPreferences prefs;

  setUp(() async => prefs = await testPrefs());

  void start({
    Map<String, List<Map<String, dynamic>>>? on,
    ServerType type = ServerType.emby,
  }) {
    final catalog = on ?? server;
    backend = FakePlayerBackend();
    resolver = _Resolver(catalog);
    items = _Items(catalog);
    downloads = {};
    manager = PlaybackManager()
      ..setBackend(backend)
      ..setResolver(resolver);
    addTearDown(manager.dispose);
    final client = _Client(items, type);
    wireTrackMemory(
      manager,
      prefs,
      clientFor: (_) => client,
      isDownloaded: (id) async => downloads.contains(id),
    );
  }

  AggregatedItem episode(String id, {bool listsSources = true}) =>
      _item(id, resolver.server[id]!, listsSources: listsSources);

  List<(String, String?)> asks() => [
    for (final ask in resolver.asks) (ask.item, ask.version),
  ];

  Future<void> playB(List<AggregatedItem> queue, {int at = 0}) async {
    await manager.playItems(
      queue,
      startIndex: at,
      mediaSourceId: '${queue[at].id}-b',
      pinMediaSource: true,
    );
    resolver.asks.clear();
  }

  Future<void> endEpisode() async {
    manager.clock = () => DateTime.now().add(const Duration(minutes: 45));
    manager.state.setPosition(backend.duration);
    backend.completed.add(true);
    await pumpEventQueue();
  }

  group('the version played goes on', () {
    test('when an episode ends', () async {
      start();
      await playB([episode('e1'), episode('e2')]);
      await endEpisode();
      expect(asks(), [('e2', 'e2-b')]);
      // The viewer didn't pick it, so the server isn't held to it.
      expect(resolver.asks.single.pinned, isFalse);
      expect(items.asked, isEmpty);
    });

    test('on Next, and on the one after', () async {
      start();
      await playB([episode('e1'), episode('e2'), episode('e3')]);
      await manager.nextInQueue();
      await manager.nextInQueueAsFinished();
      expect(asks(), [('e2', 'e2-b'), ('e3', 'e3-b')]);
    });

    test('on Previous', () async {
      start();
      await playB([episode('e1'), episode('e2')], at: 1);
      await manager.previous();
      expect(asks(), [('e1', 'e1-b')]);
    });

    test('on a pick from the queue', () async {
      start();
      await playB([episode('e1'), episode('e2'), episode('e3')]);
      await manager.playFromQueue(2);
      expect(asks(), [('e3', 'e3-b')]);
    });

    test('on a pick in the episode browser', () async {
      start();
      await playB([episode('e1')]);
      await manager.playItems(
        [episode('e2'), episode('e3')],
        startIndex: 1,
        carryTrackSelections: true,
      );
      expect(asks(), [('e3', 'e3-b')]);
    });

    test('into a season queued ahead of time', () async {
      start();
      manager.setNextSeasonItemsProvider(
        (_, queue, _) async => queue.length == 1 ? [episode('e2')] : const [],
      );
      await playB([episode('e1')]);
      await pumpEventQueue();
      expect(manager.queueService.length, 2);
      await endEpisode();
      expect(asks(), [('e2', 'e2-b')]);
    });

    test('into a season fetched once the last episode ends', () async {
      start();
      var asked = 0;
      manager.setNextSeasonItemsProvider(
        (_, _, _) async => ++asked == 2 ? [episode('e2')] : const [],
      );
      await playB([episode('e1')]);
      await endEpisode();
      expect(asks(), [('e2', 'e2-b')]);
    });

    test('to entries that came without their versions', () async {
      start();
      await playB([
        episode('e1', listsSources: false),
        episode('e2', listsSources: false),
        episode('e3', listsSources: false),
      ]);
      await manager.nextInQueue();
      expect(asks(), [('e2', 'e2-b')]);
      expect(items.asked, ['e2', 'e1']);
      // The queue keeps the answers.
      await manager.nextInQueue();
      await manager.previous();
      expect(asks().skip(1), [('e3', 'e3-b'), ('e2', 'e2-b')]);
      expect(items.asked, ['e2', 'e1', 'e3']);
    });
  });

  group("the server's default plays", () {
    test('when the versions cannot be fetched', () async {
      start();
      await playB([episode('e1'), episode('e2', listsSources: false)]);
      items.before = (_) async => throw StateError('offline');
      await manager.nextInQueue();
      expect(asks(), [('e2', null)]);
    });

    test('when they take too long', () {
      fakeAsync((async) {
        start();
        unawaited(playB([episode('e1'), episode('e2', listsSources: false)]));
        async.flushMicrotasks();
        items.before = (_) => Completer<void>().future;
        unawaited(manager.nextInQueue());
        async.elapse(const Duration(seconds: 4));
        expect(asks(), isEmpty);
        async.elapse(const Duration(seconds: 2));
        expect(asks(), [('e2', null)]);
      });
    });

    test('for an episode with one version', () async {
      start();
      await playB([episode('e1'), episode('single')]);
      await manager.nextInQueue();
      expect(asks(), [('single', null)]);
    });

    test('for another show, and for a movie', () async {
      start();
      await playB([
        episode('e1'),
        _item('other', server['other']!, series: 'another'),
        _item('movie', server['movie']!, type: 'Movie'),
      ]);
      await manager.nextInQueue();
      await manager.nextInQueue();
      expect(asks(), [('other', null), ('movie', null)]);
    });

    test('for a download, which plays from its own file', () async {
      start();
      await playB([episode('e1'), episode('e2')]);
      downloads.add('e2');
      await manager.nextInQueue();
      expect(asks(), [('e2', null)]);
    });

    test('on Silo, which plans the version itself', () async {
      start(type: ServerType.silo);
      await playB([episode('e1'), episode('e2', listsSources: false)]);
      await manager.nextInQueue();
      expect(asks(), [('e2', null)]);
      expect(items.asked, isEmpty);
    });

    test('while a group decides what plays', () async {
      start();
      await playB([episode('e1'), episode('e2', listsSources: false)]);
      manager.setTransportInterceptor((_, {position}) async => false);
      await manager.nextInQueue();
      expect(asks(), [('e2', null)]);
      expect(items.asked, isEmpty);
    });
  });

  group('while the versions are being fetched', () {
    test('a pick of another episode goes ahead alone', () async {
      start();
      await playB([
        episode('e1'),
        episode('e2', listsSources: false),
        episode('e3'),
      ]);
      final slow = Completer<void>();
      items.before = (_) => slow.future;
      final next = manager.nextInQueue();
      await pumpEventQueue();
      await manager.playFromQueue(2);
      slow.complete();
      await next;
      expect(asks(), [('e3', 'e3-b')]);
      expect(manager.currentResolution?.mediaSourceId, 'e3-b');
    });

    test('a second pick of the same episode still gets the version', () async {
      start();
      await playB([episode('e1'), episode('e2', listsSources: false)]);
      final slow = Completer<void>();
      items.before = (_) => slow.future;
      final next = manager.nextInQueue();
      await pumpEventQueue();
      items.before = null;
      await manager.playFromQueue(1);
      slow.complete();
      await next;
      expect(asks(), [('e2', 'e2-b')]);
    });

    test('a fetch that then fails changes nothing', () async {
      start();
      await playB([
        episode('e1'),
        episode('e2', listsSources: false),
        episode('e3'),
      ]);
      final slow = Completer<void>();
      items.before = (_) => slow.future;
      final next = manager.nextInQueue();
      await pumpEventQueue();
      await manager.playFromQueue(2);
      slow.completeError(StateError('offline'));
      await next;
      expect(asks(), [('e3', 'e3-b')]);
      expect(manager.currentResolution?.mediaSourceId, 'e3-b');
    });

    test('Stop leaves it stopped', () async {
      start();
      await playB([episode('e1'), episode('e2', listsSources: false)]);
      final slow = Completer<void>();
      items.before = (_) => slow.future;
      final next = manager.nextInQueue();
      await pumpEventQueue();
      await manager.stop();
      slow.complete();
      await next;
      expect(asks(), isEmpty);
    });
  });

  test('a carried version still has its audio checked', () async {
    // Asked with no track named, the server can direct play audio the profile
    // holds back.
    start(
      on: {
        for (final e in ['e1', 'e2'])
          e: [
            _source('$e-a', 'A'),
            _source(
              '$e-b',
              'B',
              tracks: [
                {'Type': 'Audio', 'Index': 1, 'Codec': 'truehd'},
              ],
            ),
          ],
      },
    );
    backend.profile = {
      'DirectPlayProfiles': [
        {'Type': 'Audio', 'AudioCodec': 'truehd'},
      ],
    };
    await playB([episode('e1'), episode('e2')]);
    await manager.nextInQueue();
    expect(
      [for (final ask in resolver.asks) (ask.version, ask.audio)],
      [('e2-b', null), ('e2-b', 1)],
    );
  });

  for (final answers in [true, false]) {
    test('a season queued while the end asks for it is queued once '
        '(answer: $answers)', () async {
      start();
      final answer = Completer<List<dynamic>>();
      var calls = 0;
      // The start asks too, and gets nothing.
      manager.setNextSeasonItemsProvider(
        (_, _, _) async => calls++ == 0 ? const [] : answer.future,
      );
      final e1 = episode('e1');
      await manager.playItems([e1]);
      await endEpisode();
      manager.queueService.surround(
        e1,
        before: const [],
        after: [episode('e2'), episode('e3')],
      );
      answer.complete(answers ? [episode('e2'), episode('e3')] : const []);
      await pumpEventQueue();
      expect(
        [for (final e in manager.queueService.items) (e as AggregatedItem).id],
        ['e1', 'e2', 'e3'],
      );
      expect(asks().last.$1, 'e2');
    });
  }

  test('a fresh start of the same show keeps its version', () async {
    start();
    await playB([episode('e1')]);
    await manager.playItems([episode('e2')]);
    expect(asks(), [('e2', 'e2-b')]);
  });

  test('the version of the show comes back after a fallback', () async {
    start(
      on: {
        ...server,
        // Nothing here is like B.
        'odd': [_source('odd-c', 'C 4K'), _source('odd-d', 'D 4K')].map((v) {
          return {...v, 'MediaStreams': <Map<String, dynamic>>[]};
        }).toList(),
        'after': [
          _source('after-c', 'C 4K'),
          _source('after-b', 'B'),
        ],
      },
    );
    await playB([episode('e1'), episode('odd'), episode('after')]);
    await manager.nextInQueue();
    await manager.nextInQueue();
    expect(asks(), [('odd', null), ('after', 'after-b')]);
    await manager.playItems([episode('e3')]);
    expect(asks().last, ('e3', 'e3-b'));
  });

  test('a version named by the caller wins, and becomes the show\'s', () async {
    start();
    await playB([episode('e1')]);
    await manager.playItems([episode('e2')], mediaSourceId: 'e2-a');
    await manager.playItems([episode('e3')]);
    expect(asks(), [('e2', 'e2-a'), ('e3', 'e3-a')]);
  });

  group('of six versions', () {
    const kinds = [
      '2160p.UHD.BluRay.REMUX.DV.HEVC.TrueHD.7.1-GRPA',
      '2160p.WEB-DL.HDR.HEVC.DDP5.1-GRPB',
      '1080p.BluRay.REMUX.H.264.DTS-HD.MA.5.1-GRPA',
      '1080p.BluRay.x265.10bit.AC3-GRPC',
      '1080p.BluRay.x265.10bit.AC3-GRPD',
      '720p.WEB-DL.H.264.AAC-GRPB',
    ];
    const titles = ['Pilot', 'The Long Way', 'Ashes', 'Home Again'];

    /// Each episode lists them in an order of its own, unprobed, under a title
    /// the server words differently.
    Map<String, List<Map<String, dynamic>>> six({(int, int)? without}) => {
      for (var e = 0; e < 4; e++)
        'n$e': [
          for (var i = 0; i < 6; i++)
            if (((i * 5 + e) % 6) case final k when without != (e, k))
              {
                'Id': 'n$e-$k',
                'Name': 'Show.S01E0${e + 1}.'
                    '${titles[e].replaceAll(' ', '.')}.${kinds[k]}',
                'MediaStreams': <Map<String, dynamic>>[],
              },
        ],
    };

    for (var k = 0; k < 6; k++) {
      test('${kinds[k]} goes on with its own kind', () async {
        start(on: six());
        await manager.playItems([
          for (var e = 0; e < 3; e++) episode('n$e'),
        ], mediaSourceId: 'n0-$k');
        await manager.nextInQueue();
        await manager.nextInQueue();
        expect(asks(), [for (var e = 0; e < 3; e++) ('n$e', 'n$e-$k')]);
        // The next day.
        start(on: six());
        await manager.playItems([episode('n3')]);
        expect(asks(), [('n3', 'n3-$k')]);
      });

      test('${kinds[k]} comes back after an episode without it', () async {
        start(on: six(without: (1, k)));
        await manager.playItems([
          for (var e = 0; e < 3; e++) episode('n$e'),
        ], mediaSourceId: 'n0-$k');
        await manager.nextInQueue();
        // The nearest of its picture, or the server's default.
        expect(
          asks().last.$2,
          switch (k) {
            2 => isIn(['n1-3', 'n1-4']),
            3 => 'n1-4',
            4 => 'n1-3',
            _ => isNull,
          },
        );
        await manager.nextInQueue();
        expect(asks().last, ('n2', 'n2-$k'));
      });
    }
  });

  group('tracks are matched in the version that plays', () {
    // B lists its tracks the other way round.
    final a = [
      _track('Audio', 1, 'jpn'),
      _track('Audio', 2, 'eng'),
      _track('Subtitle', 3, 'eng'),
      _track('Subtitle', 4, 'fre'),
    ];
    final b = [
      _track('Audio', 1, 'eng'),
      _track('Audio', 2, 'jpn'),
      _track('Subtitle', 3, 'fre'),
      _track('Subtitle', 4, 'eng'),
    ];
    Map<String, List<Map<String, dynamic>>> catalog({
      List<Map<String, dynamic>>? nextB,
    }) => {
      'e1': [_source('e1-a', 'A', tracks: a), _source('e1-b', 'B', tracks: b)],
      'e2': [
        _source('e2-a', 'A', tracks: a),
        _source('e2-b', 'B', tracks: nextB ?? b),
      ],
    };

    // The app's selectors keep an index settled before them.
    void keepSettledTracks() {
      manager.audioTrackSelector = (_, explicit, _) => explicit;
      manager.subtitleTrackSelector = (_, _, explicit) => explicit;
    }

    test('when it is not the default one', () async {
      start(on: catalog());
      keepSettledTracks();
      await playB([episode('e1'), episode('e2')]);
      await manager.changeAudioTrack(2);
      await manager.changeSubtitleTrack(4);
      resolver.asks.clear();
      await manager.nextInQueue();
      expect(asks(), [('e2', 'e2-b')]);
      expect(resolver.asks.single.audio, 2);
      expect((manager.audioStreamIndex, manager.subtitleStreamIndex), (2, 4));
    });

    test('when the server plays another than the default', () async {
      start(on: catalog());
      keepSettledTracks();
      manager.startSelector = null;
      resolver.defaults['e2'] = 'e2-b';
      final kept = <(String, int?)>[];
      manager.onAudioTrackChanged = (id, index) => kept.add((id, index));
      await playB([episode('e1'), episode('e2')]);
      await manager.changeAudioTrack(2);
      await manager.changeSubtitleTrack(4);
      await manager.nextInQueue();
      expect((manager.audioStreamIndex, manager.subtitleStreamIndex), (2, 4));
      expect(kept.last, ('e2', 2));
    });

    test('and are not saved for an item that never started', () async {
      start(on: catalog());
      keepSettledTracks();
      await playB([episode('e1'), episode('e2')]);
      await manager.changeAudioTrack(2);
      final kept = <(String, int?)>[];
      manager.onAudioTrackChanged = (id, index) => kept.add((id, index));
      resolver.fails = true;
      await expectLater(manager.nextInQueue(), throwsStateError);
      resolver.fails = false;
      await manager.playItems([episode('e2')]);
      expect(kept, isEmpty);
    });

    test('and a transcode is asked for again with them', () async {
      start(on: catalog());
      keepSettledTracks();
      manager.startSelector = null;
      resolver
        ..defaults['e2'] = 'e2-b'
        ..transcodes = true;
      await playB([episode('e1'), episode('e2')]);
      await manager.changeAudioTrack(2);
      resolver.asks.clear();
      await manager.nextInQueue();
      expect([for (final ask in resolver.asks) ask.audio], [1, 2]);
    });

    test('and never by the default when it lists none', () async {
      final unlisted = catalog();
      start(on: unlisted);
      keepSettledTracks();
      final e2 = _item('e2', [
        unlisted['e2']!.first,
        {...unlisted['e2']!.last, 'MediaStreams': <Map<String, dynamic>>[]},
      ]);
      await playB([episode('e1'), e2]);
      await manager.changeAudioTrack(2);
      resolver.asks.clear();
      await manager.nextInQueue();
      expect(resolver.asks.first, (
        item: 'e2',
        version: 'e2-b',
        pinned: false,
        audio: null,
      ));
    });
  });

  group('two copies of a show, unprobed and told apart by name', () {
    const signs = '\u4e2d\u4e0a\u82f1\u4e0b-R3_ASS';
    const wanted = '\u4e2d\u4e0a\u82f1\u4e0b-YY_ASS';
    const simplified = '\u7b80\u4f53\u4e2d\u6587-YY_SRT';

    List<Map<String, dynamic>> small(List<String> subtitles) => [
      _track('Audio', 1, 'eng'),
      for (final (i, title) in subtitles.indexed)
        {
          ..._track('Subtitle', i + 2, 'chi'),
          'Title': title,
          'IsDefault': i == 0,
        },
    ];
    final large = [
      _track('Audio', 1, 'eng'),
      _track('Audio', 2, 'eng'),
      _track('Subtitle', 3, 'eng'),
      _track('Subtitle', 4, 'ger'),
    ];

    /// Each copy sits in a library of its own, so the episode opened and the
    /// ones listed name another series and season. The version belonging to
    /// the id asked for comes first.
    Map<String, dynamic> smallSource(int e, List<String> subtitles) => _source(
      'mediasource_small$e',
      'Harbor.2006.S06E0$e.BluRay.1080p.x265.10bit',
      tracks: small(subtitles),
    );
    Map<String, dynamic> largeSource(int e) => _source(
      'mediasource_large$e',
      'Harbor.2006.S06E0$e.Remux.1080p.H.264.TrueHD 5.1.8bit.24fps-GRP',
      tracks: large,
    );
    AggregatedItem listed(String id, int number, String copy) => AggregatedItem(
      id: id,
      serverId: 's',
      rawData: {
        'Id': id,
        'Type': 'Episode',
        'Name': 'Episode $number',
        'SeriesName': 'Harbor',
        'SeriesId': 'series-$copy',
        'SeasonId': 'season-$copy',
        'ParentIndexNumber': 6,
        'IndexNumber': number,
        'MediaStreams': <Map<String, dynamic>>[],
        'MediaSources': [
          for (final source in resolver.server[id]!)
            {
              'Id': source['Id'],
              'Name': source['Name'],
              'Container': 'strm',
              'MediaStreams': <Map<String, dynamic>>[],
            },
        ],
      },
    );

    Future<void> goOnFrom(List<String> subtitles, List<String> next) async {
      start(
        on: {
          'small2': [smallSource(2, subtitles), largeSource(2)],
          'large3': [largeSource(3), smallSource(3, next)],
        },
      );
      wireTrackSelectors(manager, await testPrefs());
      await manager.playItems([
        listed('small2', 2, 'small'),
        listed('large3', 3, 'large'),
      ], mediaSourceId: 'mediasource_small2');
      await manager.changeSubtitleTrack(3);
      resolver.asks.clear();
      await endEpisode();
      expect(asks(), [('large3', 'mediasource_small3')]);
      expect(manager.currentResolution?.mediaSourceId, 'mediasource_small3');
      expect(items.asked, isEmpty);
    }

    String? subtitleTitle() =>
        manager.currentResolution!.mediaStreams.firstWhere(
              (s) => s['Index'] == manager.subtitleStreamIndex,
            )['Title']
            as String?;

    test('go on in the same copy with the same subtitle', () async {
      const tracks = [signs, wanted, simplified];
      await goOnFrom(tracks, tracks);
      expect(manager.subtitleStreamIndex, 3);
      expect(subtitleTitle(), wanted);
    });

    test('even when its place is taken by another in the language', () async {
      await goOnFrom([signs, wanted, simplified], [signs, simplified, wanted]);
      expect(manager.subtitleStreamIndex, 4);
      expect(subtitleTitle(), wanted);
    });
  });
}
