import '../data/models/aggregated_item.dart';

/// What an episode needs to stand in a playback queue. Its versions, streams
/// and chapters are asked for when it plays, since a season can hold hundreds.
const kSeasonQueueEpisodeFields =
    'Type,UserData,SeriesName,ParentIndexNumber,IndexNumber,SeriesId,SeasonId,'
    'RunTimeTicks';

/// Servers file specials under season 0, but a special with AirsBefore/AirsAfter
/// metadata is displayed — and played — inside another season once the library
/// has DisplaySpecialsWithinSeasons on. Its own SeasonId therefore says nothing
/// about which season's queue it belongs to.
bool isSpecialEpisode(AggregatedItem item) => item.parentIndexNumber == 0;

/// Prerolls are stitched into the queue alongside the episodes and say nothing
/// about which season it represents.
bool isPrerollQueueItem(AggregatedItem item) =>
    item.rawData['__moonfinIsPreroll'] == true;

const _withoutSeason = '__moonfinWithoutSeason';

/// [item] as a queue entry that started without the rest of its season, whose
/// list was late.
AggregatedItem withoutItsSeason(AggregatedItem item) => AggregatedItem(
  id: item.id,
  serverId: item.serverId,
  rawData: {...item.rawData, _withoutSeason: true},
);

bool playsWithoutItsSeason(AggregatedItem item) =>
    item.rawData[_withoutSeason] == true;

/// The season of [target] out of [episodes], its show's list, or null when only
/// the server can tell it: a special can be shown in any season.
List<AggregatedItem>? seasonOutOf(
  List<AggregatedItem> episodes,
  AggregatedItem target,
) {
  final number = target.parentIndexNumber;
  if (number == null || number == 0) return null;
  final shownInIt = episodes.any(
    (e) =>
        isSpecialEpisode(e) &&
        (e.rawData['AirsBeforeSeasonNumber'] == number ||
            e.rawData['AirsAfterSeasonNumber'] == number),
  );
  if (shownInIt) return null;
  final season = episodes.where((e) => e.parentIndexNumber == number).toList();
  return season.isEmpty ? null : season;
}

bool _isEpisode(AggregatedItem item) =>
    item.type?.trim().toLowerCase() == 'episode';

bool _same(String? a, String? b) => a != null && a.isNotEmpty && a == b;

/// Whether [a] and [b], each a show, a season or an episode, are of one show.
/// A server can hold a show twice, one copy per version, with ids of their
/// own and the same name.
bool isSameShow(AggregatedItem a, AggregatedItem b) {
  String? idOf(AggregatedItem i) => i.type == 'Series' ? i.id : i.seriesId;
  String? nameOf(AggregatedItem i) =>
      i.type == 'Series' ? i.name : i.seriesName;
  return a.serverId == b.serverId &&
      (_same(idOf(a), idOf(b)) || _same(nameOf(a), nameOf(b)));
}

/// Whether [a] and [b], each a season or an episode, are of one season. The
/// copies of a show give a season several ids, so its number counts and the
/// ids only when a number is missing.
bool isSameSeason(AggregatedItem a, AggregatedItem b) {
  if (!isSameShow(a, b)) return false;
  int? numberOf(AggregatedItem i) =>
      i.type == 'Season' ? i.indexNumber : i.parentIndexNumber;
  final aNumber = numberOf(a);
  final bNumber = numberOf(b);
  if (aNumber != null && bNumber != null) return aNumber == bNumber;
  String? idOf(AggregatedItem i) => i.type == 'Season' ? i.id : i.seasonId;
  return _same(idOf(a), idOf(b));
}

/// The `seasonContext` a link should carry: nothing when the season is the
/// episode's own, since that is what the item already resolves to.
String? seasonContextParam({
  required String? contextSeasonId,
  required String? episodeSeasonId,
}) {
  if (contextSeasonId == null || contextSeasonId.isEmpty) return null;
  if (contextSeasonId == episodeSeasonId) return null;
  return contextSeasonId;
}

/// The season a queue actually represents, read off its first regular episode.
/// Null when the queue holds nothing but specials, which is what playing from
/// the Specials season itself produces.
({String seasonId, int seasonNumber})? resolveQueueSeason(
  List<AggregatedItem> queueItems,
) {
  for (final item in queueItems) {
    if (isPrerollQueueItem(item)) continue;
    if (!_isEpisode(item) || isSpecialEpisode(item)) continue;
    final seasonId = item.seasonId;
    final seasonNumber = item.parentIndexNumber;
    if (seasonId == null || seasonId.isEmpty || seasonNumber == null) continue;
    return (seasonId: seasonId, seasonNumber: seasonNumber);
  }
  return null;
}

/// Whether every item is an episode of this one season of the show [playing]
/// is of, whichever copy of the show it comes from. Specials count as
/// members wherever they are inlined, so a queue of [S2E1 … S2E13, special]
/// still reads as season 2 and can roll over into season 3.
bool isSeasonScopedEpisodeQueue(
  List<AggregatedItem> queueItems, {
  required AggregatedItem playing,
  required String seasonId,
  required int seasonNumber,
}) {
  if (queueItems.isEmpty) return false;

  var sawEpisode = false;
  for (final item in queueItems) {
    if (isPrerollQueueItem(item)) continue;
    if (!_isEpisode(item)) return false;
    sawEpisode = true;
    if (!isSameShow(item, playing)) return false;
    if (isSpecialEpisode(item)) continue;

    final number = item.parentIndexNumber;
    if (number != null ? number != seasonNumber : item.seasonId != seasonId) {
      return false;
    }
  }

  return sawEpisode;
}

/// Ordering for a season-scoped episode list.
///
/// Where a special sits among regular episodes is the air order the server
/// worked out from its AirsBefore/AirsAfter metadata, so a mixed list is left
/// exactly as it arrived — sorting by season number would drag the special to
/// the front, which is not where an airs-after one belongs. Every other list
/// keeps the defensive sort, including the Specials season itself: specials
/// with no placement carry nothing to preserve, and not every backend
/// guarantees an order.
List<AggregatedItem> orderSeasonEpisodes(List<AggregatedItem> episodes) {
  final ordered = List<AggregatedItem>.from(episodes);
  final inlinesSpecials =
      ordered.any(isSpecialEpisode) &&
      ordered.any((episode) => !isSpecialEpisode(episode));
  if (inlinesSpecials) return ordered;

  ordered.sort((a, b) {
    final seasonCmp = (a.parentIndexNumber ?? 0).compareTo(
      b.parentIndexNumber ?? 0,
    );
    if (seasonCmp != 0) return seasonCmp;
    final episodeCmp = (a.indexNumber ?? 0).compareTo(b.indexNumber ?? 0);
    if (episodeCmp != 0) return episodeCmp;
    return a.id.compareTo(b.id);
  });
  return ordered;
}

/// Whether [completedItem] was the last thing this season had to play, which
/// is what lets playback roll on into the next one.
bool isSeasonFinale(
  AggregatedItem completedItem,
  List<AggregatedItem> seasonEpisodes,
) {
  if (seasonEpisodes.isEmpty) return false;

  final completedId = completedItem.id;
  if (seasonEpisodes.last.id == completedId) return true;

  final completedAt = seasonEpisodes.indexWhere((e) => e.id == completedId);
  if (completedAt >= 0) {
    // Only a regular episode still to come holds the season open. A trailing
    // special is an inlined extra, and the queue reached its end without it,
    // so waiting on it would strand playback here instead of moving on.
    return seasonEpisodes.skip(completedAt + 1).every(isSpecialEpisode);
  }

  // A special numbers itself against the Specials season, so its IndexNumber
  // carries no meaning next to this season's episode numbers.
  if (isSpecialEpisode(completedItem)) return false;

  // A multi-episode file counts as its last episode.
  final completedIndex =
      completedItem.indexNumberEnd ?? completedItem.indexNumber;
  if (completedIndex == null) return false;

  int? maxEpisodeIndex;
  for (final episode in seasonEpisodes) {
    // An inlined special's numbers belong to the Specials season.
    if (isSpecialEpisode(episode)) continue;
    final idx = episode.indexNumberEnd ?? episode.indexNumber;
    if (idx == null) continue;
    if (maxEpisodeIndex == null || idx > maxEpisodeIndex) {
      maxEpisodeIndex = idx;
    }
  }

  return maxEpisodeIndex != null && completedIndex >= maxEpisodeIndex;
}
