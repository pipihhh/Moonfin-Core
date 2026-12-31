import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:jellyfin_preference/jellyfin_preference.dart';
import 'package:mocktail/mocktail.dart';
import 'package:moonfin/data/repositories/item_mutation_repository.dart';
import 'package:moonfin/data/repositories/mdblist_repository.dart';
import 'package:moonfin/data/repositories/tmdb_repository.dart';
import 'package:moonfin/data/services/plugin_sync_service.dart';
import 'package:moonfin/data/services/user_data_sync.dart';
import 'package:moonfin/data/viewmodels/item_detail_view_model.dart';
import 'package:moonfin/preference/user_preferences.dart';
import 'package:server_core/server_core.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Client extends Mock implements MediaServerClient {}

class _UserLibraryApi extends Mock implements UserLibraryApi {}

class _PluginSyncService extends Mock implements PluginSyncService {}

class _ItemsApi extends Fake implements ItemsApi {
  late Map<String, dynamic> item;

  @override
  Future<Map<String, dynamic>> getItem(
    String itemId, {
    String? fields,
    String? mediaSourceId,
  }) async => item;
}

/// Answers like the server does: the asked version alone, probed.
class _PlaybackApi extends Fake implements PlaybackApi {
  final asked = <String?>[];
  final held = <String, Completer<void>>{};
  Object? refusal;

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
    await held[id]?.future;
    if (refusal case final refusal?) throw refusal;
    return {
      'MediaSources': [
        {
          'Id': id ?? 'probed',
          'Container': 'mkv',
          'MediaStreams': [
            {'Type': 'Audio', 'Index': 1, 'Title': 'sound of $id'},
          ],
        },
      ],
    };
  }
}

/// Stands for a source with no MediaStreams key at all.
const _missing = Object();

Map<String, dynamic> _episode(Object? streams, {int versions = 2}) => {
  'Id': 'mine',
  'Name': 'Part 2',
  'Type': 'Episode',
  'MediaStreams': const [],
  'MediaSources': [
    for (final id in ['mine', 'twin', 'third'].take(versions))
      {
        'Id': 'mediasource_$id',
        'Name': 'Version $id',
        'Container': 'strm',
        if (!identical(streams, _missing)) 'MediaStreams': streams,
      },
  ],
};

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late _Client client;
  late _ItemsApi items;
  late _PlaybackApi playback;

  setUp(() async {
    await GetIt.instance.reset();
    userDataSync.reset();
    SharedPreferences.setMockInitialValues({});
    final store = PreferenceStore();
    await store.init();
    GetIt.instance.registerSingleton<UserPreferences>(UserPreferences(store));
    final pluginSync = _PluginSyncService();
    when(() => pluginSync.seerrAvailable).thenReturn(false);
    GetIt.instance.registerSingleton<PluginSyncService>(pluginSync);
    client = _Client();
    items = _ItemsApi();
    playback = _PlaybackApi();
    when(() => client.itemsApi).thenReturn(items);
    when(() => client.playbackApi).thenReturn(playback);
    when(() => client.baseUrl).thenReturn('http://server');
    when(() => client.serverType).thenReturn(ServerType.emby);
  });

  tearDown(() async {
    userDataSync.reset();
    await GetIt.instance.reset();
  });

  ItemDetailViewModel page() {
    final tmdb = TmdbRepository(client);
    final vm = ItemDetailViewModel(
      itemId: 'mine',
      serverId: 'srv1',
      client: client,
      mutations: ItemMutationRepository(client),
      mdbListRepository: MdbListRepository(client, tmdb),
      tmdbRepository: tmdb,
    );
    addTearDown(vm.dispose);
    return vm;
  }

  Future<void> later() => Future<void>.delayed(Duration.zero);

  Future<void> pick(ItemDetailViewModel vm, String id) async {
    vm.pickedMediaSourceId = 'mediasource_$id';
    await vm.load(mediaSourceId: 'mediasource_$id');
    await later();
  }

  /// The tracks each version shows, by title.
  Map<Object?, List<Object?>> tracks(ItemDetailViewModel vm) => {
    for (final source in vm.item!.mediaSources)
      source['Id']: [
        for (final s in versionStreams(vm.item!, source)) s['Title'],
      ],
  };

  for (final (streams, name) in [
    (_missing, 'missing'),
    (null, 'null'),
    (const [], 'empty'),
  ]) {
    test('asks for the shown version when its streams are $name', () async {
      items.item = _episode(streams);
      final vm = page();
      await vm.load();
      await later();
      expect(playback.asked, ['mediasource_mine']);
      expect(tracks(vm), {
        'mediasource_mine': ['sound of mediasource_mine'],
        'mediasource_twin': <Object?>[],
      });
      expect(
        [for (final s in vm.item!.mediaSources) (s['Name'], s['Container'])],
        [('Version mine', 'mkv'), ('Version twin', 'strm')],
      );
    });
  }

  test('asks for each version once, when it is picked', () async {
    items.item = _episode(const [], versions: 3);
    final vm = page();
    await vm.load();
    await later();
    await pick(vm, 'twin');
    await pick(vm, 'mine');
    await pick(vm, 'twin');
    expect(playback.asked, ['mediasource_mine', 'mediasource_twin']);
    expect(tracks(vm), {
      'mediasource_mine': ['sound of mediasource_mine'],
      'mediasource_twin': ['sound of mediasource_twin'],
      'mediasource_third': <Object?>[],
    });
  });

  test('an answer that lands after another version was picked goes to its own '
      'version', () async {
    items.item = _episode(const []);
    playback.held['mediasource_mine'] = Completer();
    playback.held['mediasource_twin'] = Completer();
    final vm = page();
    await vm.load();
    await later();
    expect(vm.isLoadingVersion('mediasource_mine'), isTrue);

    await pick(vm, 'twin');
    expect(vm.isLoadingVersion('mediasource_twin'), isTrue);
    playback.held['mediasource_mine']!.complete();
    await later();
    expect(vm.isLoadingVersion('mediasource_mine'), isFalse);
    expect(vm.isLoadingVersion('mediasource_twin'), isTrue);
    expect(tracks(vm), {
      'mediasource_mine': ['sound of mediasource_mine'],
      'mediasource_twin': <Object?>[],
    });

    playback.held['mediasource_twin']!.complete();
    await later();
    expect(vm.isLoadingVersion('mediasource_twin'), isFalse);
    expect(tracks(vm)['mediasource_twin'], ['sound of mediasource_twin']);
  });

  for (final versions in [1, 2]) {
    test('a refusal is not asked again, with $versions versions', () async {
      items.item = _episode(const [], versions: versions);
      playback.refusal = StateError('429');
      final vm = page();
      await vm.load();
      await later();
      await vm.load();
      await later();
      expect(playback.asked, hasLength(1));
      expect(vm.isLoadingVersion('mediasource_mine'), isFalse);
      expect(tracks(vm).values.expand((t) => t), isEmpty);
    });
  }

  test('asks nothing when the shown version lists its streams', () async {
    items.item = _episode(const [
      {'Type': 'Audio', 'Index': 1, 'Title': 'listed'},
    ]);
    final vm = page();
    await vm.load();
    await later();
    expect(playback.asked, isEmpty);
  });

  test('a version picked by hand is up when the page is opened again', () async {
    items.item = _episode(const []);
    final vm = page();
    await vm.load();
    vm.selectedSubtitleIndex = 4;
    vm.pickVersion('mediasource_twin');
    await vm.load(mediaSourceId: 'mediasource_twin');
    expect(vm.selectedSubtitleIndex, isNull);
    vm.selectedAudioIndex = 1;

    var again = page();
    await again.load();
    expect(again.shownVersionId, 'mediasource_twin');
    expect(again.selectedAudioIndex, 1);

    // The server no longer has that version.
    items.item = _episode(const [], versions: 1);
    again = page();
    await again.load();
    expect(again.shownVersionId, isNull);
    expect(again.selectedAudioIndex, isNull);
  });

  test('marking it watched forgets the version and its tracks', () async {
    final prefs = GetIt.instance<UserPreferences>();
    final library = _UserLibraryApi();
    when(() => library.markPlayed(any())).thenAnswer((_) async => {});
    when(() => client.userLibraryApi).thenReturn(library);
    await prefs.setItemVersion('mine', 'mediasource_twin');
    await prefs.setItemAudioStreamIndex('mine', 1);
    await ItemMutationRepository(client).setPlayed('mine', isPlayed: true);
    expect(prefs.getItemVersion('mine'), isNull);
    expect(prefs.getItemAudioStreamIndex('mine'), -2);
  });

  test("the item's own streams never stand in for another version", () async {
    items.item = {
      ..._episode(const []),
      'MediaStreams': const [
        {'Type': 'Audio', 'Index': 1, 'Title': 'the first version'},
      ],
    };
    playback.refusal = StateError('403');
    final vm = page();
    await vm.load();
    await later();
    await pick(vm, 'twin');
    expect(playback.asked, ['mediasource_twin']);
    expect(tracks(vm), {
      'mediasource_mine': ['the first version'],
      'mediasource_twin': <Object?>[],
    });
  });
}
