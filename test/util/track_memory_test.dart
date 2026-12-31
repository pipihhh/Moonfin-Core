import 'package:flutter_test/flutter_test.dart';
import 'package:moonfin/data/models/aggregated_item.dart';
import 'package:moonfin/data/models/series_track_preference.dart';
import 'package:moonfin/preference/user_preferences.dart';
import 'package:moonfin/util/track_memory.dart';

import 'media_segment_fakes.dart';

void main() {
  late UserPreferences prefs;
  setUp(() async => prefs = await testPrefs());

  List<Map<String, dynamic>> versions(List<String> ids) => [
    for (final id in ids) {'Id': id},
  ];
  AggregatedItem item(List<String> ids) => AggregatedItem(
    id: 'e',
    serverId: 's',
    rawData: {'Type': 'Episode', 'MediaSources': versions(ids)},
  );
  SavedTracks saved(List<String> ids) =>
      savedTracksOf(prefs, item(ids));
  const none = (versionId: null, audio: null, subtitle: null);

  test('a number saved without a version counts for the only one', () async {
    await prefs.setItemAudioStreamIndex('e', 2);
    await rememberItemVersion(prefs, item(['a']), 'a');
    expect(saved(['a']), (versionId: null, audio: 2, subtitle: null));
    expect(saved(['a', 'b']), none);
  });

  test('numbers go with their version', () async {
    final both = item(['a', 'b']);
    await rememberItemVersion(prefs, both, 'b');
    await prefs.setItemAudioStreamIndex('e', 2);
    await prefs.setItemSubtitleStreamIndex('e', 3);
    await rememberItemVersion(prefs, both, 'b');
    expect(saved(['a', 'b']), (versionId: 'b', audio: 2, subtitle: 3));
    expect(saved(['a']), none);
    expect(saved(['a', 'c']), none);

    await rememberItemVersion(prefs, both, 'a');
    expect(saved(['a', 'b']), (versionId: 'a', audio: null, subtitle: null));
  });

  test('a number saved right after a change of version stays', () async {
    await prefs.setItemAudioStreamIndex('e', 2);
    final change = rememberItemVersion(prefs, item(['a', 'b']), 'b');
    final number = prefs.setItemAudioStreamIndex('e', 5);
    await Future.wait([change, number]);
    expect(saved(['a', 'b']).audio, 5);
  });

  group('one choice for a show', () {
    AggregatedItem of(String series, String? name, {String server = 's'}) =>
        AggregatedItem(
          id: 'x',
          serverId: server,
          rawData: {'Type': 'Episode', 'SeriesId': series, 'SeriesName': ?name},
        );
    const older = SeriesTrackPreference(language: 'ger');
    const newer = SeriesTrackPreference(language: 'chi');
    String? found(AggregatedItem item) => prefs
        .getSeriesSubtitlePreference(showMemoryIdOf(prefs, item)!)
        .language;

    test('is found from every copy, over older ones', () async {
      await prefs.setSeriesSubtitlePreference('a', older);
      await prefs.setSeriesSubtitlePreference('b', older);
      await rememberShowTrack(prefs, of('b', 'Show'), newer, audio: false);
      expect(found(of('a', 'Show')), 'chi');
      expect(found(of('b', 'Show')), 'chi');
      expect(found(of('b', null)), 'chi');
      expect(
        found(
          const AggregatedItem(
            id: 'a',
            serverId: 's',
            rawData: {'Type': 'Series', 'Name': 'Show'},
          ),
        ),
        'chi',
      );
      expect(found(of('a', 'Another')), 'ger');
      expect(found(of('a', 'Show', server: 't')), 'ger');

      await rememberShowTrack(prefs, of('a', 'Show'), older, audio: false);
      expect(found(of('b', 'Show')), 'ger');
    });

    test('kept before is still found', () async {
      await prefs.setSeriesSubtitlePreference('a', older);
      expect(found(of('a', 'Show')), 'ger');
    });
  });
}
