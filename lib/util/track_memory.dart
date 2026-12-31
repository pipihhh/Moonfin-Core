import 'package:playback_core/playback_core.dart' show MediaStreamResolver;

import '../data/models/aggregated_item.dart';
import '../data/models/series_track_preference.dart';
import '../preference/preference_constants.dart';
import '../preference/user_preferences.dart';
import 'media_source_summary.dart';
import 'subtitle_track_logic.dart';
import 'version_match.dart';

/// What to start an item with: the version, when it has several, and the audio
/// and subtitle numbers in it. Null for what nothing is remembered of.
typedef SavedTracks = ({String? versionId, int? audio, int? subtitle});

/// What was last played or picked on [item] itself, or else, with [ofShow],
/// the version most like the one last played in its show.
///
/// A number only means something in the version it was saved for. One saved
/// without a version counts while the item has no other.
SavedTracks savedTracksOf(
  UserPreferences prefs,
  AggregatedItem item, {
  bool ofShow = true,
}) {
  final versions = item.mediaSources;
  final saved = prefs.getItemVersion(item.id);
  final listed = versions.any((v) => v['Id']?.toString() == saved);
  if (saved == null ? versions.length > 1 : !listed) {
    final alike = ofShow ? versionLikeShows(prefs, item) : null;
    return (versionId: alike?['Id']?.toString(), audio: null, subtitle: null);
  }
  int? number(int value) => value == -2 ? null : value;
  return (
    versionId: versions.length > 1 ? saved : null,
    audio: number(prefs.getItemAudioStreamIndex(item.id)),
    subtitle: number(prefs.getItemSubtitleStreamIndex(item.id)),
  );
}

/// Saves [versionId] as the version of [item] the numbers saved from now on
/// belong to, and the one to open it on. Those of another version go.
Future<void> rememberItemVersion(
  UserPreferences prefs,
  AggregatedItem item,
  String? versionId,
) async {
  // The server can answer under an id of the session's own.
  final id = MediaStreamResolver.resolveStaticMediaSourceId(item, versionId);
  if (id == null || id.isEmpty) return;
  // The only version needs no telling apart.
  if (item.mediaSources.length == 1 && prefs.getItemVersion(item.id) == null) {
    return;
  }
  await prefs.setItemVersion(item.id, id);
}

({String? id, String? name}) _showOf(AggregatedItem item) =>
    item.type == 'Series'
    ? (id: item.id, name: item.name)
    : (id: item.seriesId, name: item.seriesName);

/// The id the track choices for the show of [item] are kept under, the same
/// for every copy the server holds of the show. Null when it's of no show.
String? showMemoryIdOf(UserPreferences prefs, AggregatedItem? item) {
  if (item == null) return null;
  final show = _showOf(item);
  final id = show.id;
  if (id == null || id.isEmpty) return null;
  return prefs.getShowMemoryId(item.serverId, show.name ?? '') ?? id;
}

/// The id to keep something for the show of [item] under. The first one kept
/// settles which copy's id the others go by.
Future<String?> _settleShowMemoryId(
  UserPreferences prefs,
  AggregatedItem item,
) async {
  final id = showMemoryIdOf(prefs, item);
  final name = _showOf(item).name ?? '';
  if (id != null && name.isNotEmpty) {
    await prefs.setShowMemoryId(item.serverId, name, id);
  }
  return id;
}

/// Keeps [pref] as the audio or subtitle choice for the show of [item].
Future<void> rememberShowTrack(
  UserPreferences prefs,
  AggregatedItem item,
  SeriesTrackPreference pref, {
  required bool audio,
}) async {
  if (pref.isEmpty) return;
  final id = await _settleShowMemoryId(prefs, item);
  if (id == null) return;
  await (audio
      ? prefs.setSeriesAudioPreference(id, pref)
      : prefs.setSeriesSubtitlePreference(id, pref));
}

/// Whether [item] is an episode with a version to choose.
bool _hasVersions(AggregatedItem item) =>
    item.type == 'Episode' && item.mediaSources.length > 1;

/// Keeps [version] of [item] as the one the show's other episodes start on.
/// Only what [levelVersions] compares is kept, since no two episodes share an
/// id.
Future<void> rememberShowVersion(
  UserPreferences prefs,
  AggregatedItem item,
  Map<String, dynamic> version,
) async {
  if (!_hasVersions(item)) return;
  final id = await _settleShowMemoryId(prefs, item);
  if (id == null) return;
  Map<String, dynamic> only(Map<String, dynamic> from, List<String> keys) => {
    for (final key in keys) key: ?from[key],
  };
  await prefs.setShowVersion(id, {
    'Episode': only(item.rawData, const ['SeriesName', 'Name', 'IndexNumber']),
    'Version': {
      ...only(version, const ['Name', 'Bitrate']),
      'MediaStreams': [
        for (final stream in mediaSourceStreams(version))
          if (stream['Type'] == 'Video')
            only(stream, const [
              'Type',
              'Codec',
              'Width',
              'Height',
              'IsInterlaced',
              'VideoRange',
              'VideoRangeType',
              'ExtendedVideoType',
            ]),
      ],
    },
  });
}

Map<String, dynamic>? _showVersionOf(
  UserPreferences prefs,
  AggregatedItem item,
) {
  if (item.type != 'Episode') return null;
  final id = showMemoryIdOf(prefs, item);
  return id == null ? null : prefs.getShowVersion(id);
}

/// Whether a version is kept for the show of the episode [item].
bool hasShowVersion(UserPreferences prefs, AggregatedItem item) =>
    _showVersionOf(prefs, item) != null;

/// The version of the episode [item] most like the one last played in its
/// show, or null when none is kept or nothing is alike.
Map<String, dynamic>? versionLikeShows(
  UserPreferences prefs,
  AggregatedItem item,
) => versionsLikeShows(prefs, item).firstOrNull;

/// Every version of the episode [item] that is level as the one most like its
/// show's, for [settleVersion] to choose from.
List<Map<String, dynamic>> versionsLikeShows(
  UserPreferences prefs,
  AggregatedItem item,
) {
  final kept = _hasVersions(item) ? _showVersionOf(prefs, item) : null;
  if (kept == null) return const [];
  return levelVersions(
    from: AggregatedItem(
      id: '',
      serverId: item.serverId,
      rawData: (kept['Episode'] as Map).cast<String, dynamic>(),
    ),
    playing: (kept['Version'] as Map).cast<String, dynamic>(),
    to: item,
    versions: item.mediaSources,
  );
}

/// The one of [level], versions of [item] nothing else tells apart, whose
/// subtitles, and then audio, are most like those chosen for the show, or else
/// in the languages set. The first when that tells nothing either.
///
/// [ask] gets the tracks of a version that lists none, one at a time and three
/// at most. An exact match, an [ask] that throws, [limit] running out or
/// [isOver], when the answer has no use any more, ends the asking, and what is
/// known by then decides.
Future<Map<String, dynamic>> settleVersion(
  UserPreferences prefs,
  AggregatedItem item,
  List<Map<String, dynamic>> level, {
  required Future<List<Map<String, dynamic>>> Function(
    Map<String, dynamic> version,
  )
  ask,
  required Duration limit,
  required bool Function() isOver,
}) async {
  if (level.length < 2) return level.first;
  final wanted = _wantedTracks(prefs, item);
  if (wanted.audio.isEmpty && wanted.subtitle.isEmpty) return level.first;

  final time = Stopwatch()..start();
  var asksLeft = 3;
  var best = level.first;
  List<int>? bestParts;
  for (final version in level) {
    var streams = mediaSourceStreams(version);
    if (streams.isEmpty && asksLeft > 0 && !isOver()) {
      asksLeft--;
      try {
        streams = await ask(version).timeout(limit - time.elapsed);
      } catch (_) {
        asksLeft = 0;
      }
    }
    if (streams.isEmpty) continue;
    ({bool exact, List<int> parts}) likeness(
      String type,
      SeriesTrackPreference pref,
    ) => trackLikeness(
      streams: streams.where((s) => s['Type'] == type).toList(),
      pref: pref,
    );
    final subtitle = likeness('Subtitle', wanted.subtitle);
    final audio = likeness('Audio', wanted.audio);
    final parts = [..._padded(subtitle.parts), ..._padded(audio.parts)];
    if (bestParts == null || _isMore(parts, bestParts)) {
      best = {...version, 'MediaStreams': streams};
      bestParts = parts;
    }
    if (wanted.subtitle.isEmpty ? audio.exact : subtitle.exact) break;
  }
  // Tracks that are like nothing say no more than none.
  return bestParts?.any((part) => part > 0) ?? false ? best : level.first;
}

/// [parts] of a track's likeness, with one that has none behind every other.
List<int> _padded(List<int> parts) =>
    parts.isEmpty ? const [0, 0, 0, 0, 0, 0, 0] : [1, ...parts];

bool _isMore(List<int> parts, List<int> than) {
  for (var i = 0; i < parts.length; i++) {
    if (parts[i] != than[i]) return parts[i] > than[i];
  }
  return false;
}

/// The tracks chosen for the show of [item], or else the languages set. Empty
/// for what is off or left to the server.
({SeriesTrackPreference audio, SeriesTrackPreference subtitle}) _wantedTracks(
  UserPreferences prefs,
  AggregatedItem item,
) {
  final id = showMemoryIdOf(prefs, item);
  var audio = id == null
      ? SeriesTrackPreference.empty
      : prefs.getSeriesAudioPreference(id);
  if (audio.isEmpty) {
    final language = prefs.get(UserPreferences.defaultAudioLanguage);
    if (language != 'auto') audio = SeriesTrackPreference(language: language);
  }
  var subtitle = id == null
      ? SeriesTrackPreference.empty
      : prefs.getSeriesSubtitlePreference(id);
  if (subtitle.isEmpty &&
      !const {
        SubtitleMode.none,
        SubtitleMode.forced,
      }.contains(prefs.get(UserPreferences.subtitleMode))) {
    subtitle = SeriesTrackPreference(
      language: prefs.get(UserPreferences.defaultSubtitleLanguage),
    );
  }
  return (
    audio: audio,
    subtitle: subtitle.isNone ? SeriesTrackPreference.empty : subtitle,
  );
}
