import '../../../data/models/aggregated_item.dart';
import '../../../util/item_watch_state.dart';
import '../../../util/season_queue_context.dart';

/// Whether [entry], one of [episodes], stands for [episode] of the same show.
/// A server can keep an episode's versions as items of their own and list only
/// one of them, under other series and season ids too, so the numbers decide
/// when the list lacks its id. One that lists each version has them apart.
bool isEntryOf(
  List<AggregatedItem> episodes,
  AggregatedItem entry,
  AggregatedItem? episode,
) =>
    episode != null &&
    (entry.id == episode.id ||
        (_overlaps(entry, episode) &&
            !episodes.any((e) => e.id == episode.id)));

bool _overlaps(AggregatedItem a, AggregatedItem b) {
  final aFirst = a.indexNumber;
  final bFirst = b.indexNumber;
  if (aFirst == null || bFirst == null) return false;
  final season = a.parentIndexNumber;
  if (season == null || season != b.parentIndexNumber) return false;
  return aFirst <= (b.indexNumberEnd ?? bFirst) &&
      bFirst <= (a.indexNumberEnd ?? aFirst);
}

/// Where [episode] is in [episodes], its show's list, or -1. Its own id comes
/// first, then its season and episode number.
int episodeIndexIn(List<AggregatedItem> episodes, AggregatedItem? episode) {
  if (episode == null) return -1;
  final byId = episodes.indexWhere((e) => e.id == episode.id);
  return byId >= 0 ? byId : episodes.indexWhere((e) => _overlaps(e, episode));
}

/// [episodes] as a queue that starts at [episode], and where that is.
///
/// Playing an episode never plays another one. When the list has it under
/// another id, [episode] takes that entry's place, since its own id decides
/// which version plays. When the list lacks it, it goes in by number, or plays
/// alone when nothing in the list is of its season.
({List<AggregatedItem> queue, int index}) queueStartingAt(
  List<AggregatedItem> episodes,
  AggregatedItem episode,
) {
  final byId = episodes.indexWhere((e) => e.id == episode.id);
  if (byId >= 0) return (queue: [...episodes], index: byId);

  final twin = episodes.indexWhere((e) => _overlaps(e, episode));
  final rest = [
    for (final e in episodes)
      if (!_overlaps(e, episode)) e,
  ];
  final int at;
  if (twin >= 0) {
    at = twin;
  } else {
    final number = episode.indexNumber;
    final season = episode.parentIndexNumber;
    bool sameSeason(AggregatedItem e) =>
        season != null && e.parentIndexNumber == season;
    if (number == null || !rest.any(sameSeason)) {
      return (queue: [episode], index: 0);
    }
    final next = rest.indexWhere(
      (e) => sameSeason(e) && (e.indexNumber ?? 0) > number,
    );
    at = next >= 0 ? next : rest.lastIndexWhere(sameSeason) + 1;
  }
  return (queue: [...rest]..insert(at, episode), index: at);
}

/// The unwatched episode of [episodes] left part way through, the one played
/// last when there are several.
AggregatedItem? partWayEpisode(Iterable<AggregatedItem> episodes) {
  final unwatched = episodes.where((e) => !e.isPlayed);
  return latestRewatch(unwatched) ??
      // Some lists carry a percentage and no position.
      unwatched.where((e) => (e.playedPercentage ?? 0) > 0).firstOrNull;
}

/// The episode a run of [episodes] carries on with: the one part way through,
/// else the first not watched, specials last. Null when all are watched.
AggregatedItem? episodeToCarryOn(Iterable<AggregatedItem> episodes) {
  final unwatched = episodes.where((e) => !e.isPlayed);
  return partWayEpisode(unwatched) ??
      unwatched.where((e) => !isSpecialEpisode(e)).firstOrNull ??
      unwatched.firstOrNull;
}
