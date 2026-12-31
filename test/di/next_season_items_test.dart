import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:mocktail/mocktail.dart';
import 'package:moonfin/data/models/aggregated_item.dart';
import 'package:moonfin/data/services/media_server_client_factory.dart';
import 'package:moonfin/di/modules/playback_module.dart';
import 'package:moonfin/util/season_queue_context.dart';
import 'package:server_core/server_core.dart';

class _Client extends Mock implements MediaServerClient {}

class _Factory extends Mock implements MediaServerClientFactory {}

Map<String, dynamic> _raw(int season, int number, {String copy = 'a'}) => {
  'Id': '$copy-s${season}e$number',
  'Type': 'Episode',
  'SeriesId': 'show-$copy',
  'SeriesName': 'A Show',
  'SeasonId': '$copy-s$season',
  'ParentIndexNumber': season,
  'IndexNumber': number,
  'MediaSources': [
    {'Id': 'mediasource_$copy-s${season}e$number'},
  ],
};

AggregatedItem _ep(int season, int number, {String copy = 'a'}) =>
    AggregatedItem(
      id: '$copy-s${season}e$number',
      serverId: 'srv',
      rawData: _raw(season, number, copy: copy),
    );

/// The show is held twice. Either copy's id answers with the listed one, as
/// the server does.
class _ItemsApi extends Fake implements ItemsApi {
  @override
  Future<Map<String, dynamic>> getSeasons(
    String seriesId, {
    String? fields,
  }) async => {
    'Items': [
      for (final n in [6, 7]) {'Id': 'a-s$n', 'IndexNumber': n},
    ],
  };

  @override
  Future<Map<String, dynamic>> getEpisodes(
    String seriesId, {
    String? seasonId,
    String? fields,
  }) async {
    final season = int.parse(seasonId!.split('-s').last);
    return {
      'Items': [for (var n = 1; n <= 3; n++) _raw(season, n)],
    };
  }
}

void main() {
  setUp(() async {
    await GetIt.instance.reset();
    final client = _Client();
    when(() => client.itemsApi).thenReturn(_ItemsApi());
    when(() => client.serverType).thenReturn(ServerType.emby);
    final factory = _Factory();
    when(() => factory.getClientIfExists(any())).thenReturn(client);
    when(() => factory.clientForServerOrActive(any())).thenReturn(client);
    GetIt.instance.registerSingleton<MediaServerClientFactory>(factory);
  });

  tearDown(() => GetIt.instance.reset());

  // One episode was opened from the show's other copy and keeps its own ids.
  for (final opened in [1, 2, 3]) {
    test('season 6 rolls into season 7 with episode $opened of the other copy '
        'in the queue', () async {
      final queue = [
        for (var n = 1; n <= 3; n++) _ep(6, n, copy: n == opened ? 'b' : 'a'),
      ];
      final next = await nextSeasonItemsProvider(queue.last, queue, 2);
      expect(
        [for (final e in next) (e as AggregatedItem).id],
        ['a-s7e1', 'a-s7e2', 'a-s7e3'],
      );
    });
  }

  for (final copy in ['a', 'b']) {
    test('an episode of copy $copy that started alone goes on with the rest', () async {
      final queue = [withoutItsSeason(_ep(6, 1, copy: copy))];
      final next = await nextSeasonItemsProvider(queue.last, queue, 0);
      expect(
        [for (final e in next) (e as AggregatedItem).id],
        ['a-s6e2', 'a-s6e3'],
      );
    });
  }

  test('a queue of two seasons rolls into nothing', () async {
    final queue = [_ep(5, 1), _ep(6, 3)];
    expect(await nextSeasonItemsProvider(queue.last, queue, 1), isEmpty);
  });
}
