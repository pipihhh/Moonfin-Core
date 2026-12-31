import 'dart:async';

import 'package:collection/collection.dart';
import 'package:flutter/widgets.dart';
import 'package:go_router/go_router.dart';

import '../../../data/models/aggregated_item.dart';
import '../../../data/viewmodels/item_detail_view_model.dart';
import '../../../util/season_queue_context.dart';
import '../../navigation/destinations.dart';
import 'episode_queue.dart';

/// The details pages in the stack by the key of their route, so the pages
/// under the one on top can be told apart: a route only knows its item's id.
final _openPages = <LocalKey, ItemDetailViewModel>{};

/// Keeps the page of [viewModel] known by its route for as long as it's open.
/// Reading the route ties this to it, so it sits around the page rather than
/// in it, and [child] is left as it was when a screen opens or closes on top.
class OpenDetailPage extends StatefulWidget {
  const OpenDetailPage({
    super.key,
    required this.viewModel,
    required this.child,
  });

  final ItemDetailViewModel viewModel;
  final Widget child;

  @override
  State<OpenDetailPage> createState() => _OpenDetailPageState();
}

class _OpenDetailPageState extends State<OpenDetailPage> {
  LocalKey? _key;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final page = ModalRoute.of(context)?.settings;
    final key = page is Page ? page.key : null;
    if (key == _key) return;
    _forget();
    _key = key;
    if (key != null) _openPages[key] = widget.viewModel;
  }

  void _forget() {
    if (identical(_openPages[_key], widget.viewModel)) _openPages.remove(_key);
  }

  @override
  void dispose() {
    _forget();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

/// Opens season [number] of the show on screen. The season's own item gives
/// its id when the seasons are loaded, otherwise one of its episodes does.
/// Does nothing on that season's own page.
void openSeasonPage(BuildContext context, ItemDetailViewModel vm, int? number) {
  if (number == null) return;
  final page = vm.item;
  final onSeason = page?.type == 'Season';
  if (onSeason && page?.indexNumber == number) return;
  final season = vm.seasons.firstWhereOrNull((s) => s.indexNumber == number);
  final episodes = onSeason ? vm.episodes : vm.seriesEpisodes;
  final episode = episodes.firstWhereOrNull(
    (e) => e.parentIndexNumber == number,
  );
  final id = season?.id ?? episode?.seasonId;
  if (id == null || id == page?.id) return;
  _openSeason(
    context,
    from: page,
    id: id,
    number: number,
    serverId: season?.serverId ?? episode?.serverId,
  );
}

/// Opens [season] from the page of [from]. [full] is for Quick Look, whose
/// drawer opens a season's full page.
void openSeasonItem(
  BuildContext context,
  AggregatedItem season, {
  required AggregatedItem? from,
  bool full = false,
}) {
  _openSeason(
    context,
    from: from != null && isSameShow(from, season) ? from : null,
    id: season.id,
    number: season.indexNumber,
    serverId: season.serverId,
    full: full,
  );
}

/// From an episode's or another season's page the season takes the place of
/// the show's pages on top, so Back never goes through seasons already left.
void _openSeason(
  BuildContext context, {
  required AggregatedItem? from,
  required String id,
  required int? number,
  required String? serverId,
  bool full = false,
}) {
  String location({bool full = false}) =>
      Destinations.item(id, serverId: serverId, full: full);
  if (from?.type != 'Episode' && from?.type != 'Season') {
    context.push(location(full: full));
    return;
  }
  final router = GoRouter.of(context);
  final run = _showPagesOnTop(router, from!);
  final open = run
      .skip(1)
      .where((p) => p.item?.type == 'Season')
      .firstWhereOrNull(
        (p) =>
            p.item?.id == id ||
            (number != null && p.item?.indexNumber == number),
      );
  _rebuildTop(router, run, keep: open, locations: [
    if (open == null) location(full: full || _isFull(run.first)),
  ]);
}

/// Opens [episode] from the page of [from]. Another episode's page of the same
/// show gives up its place, so Back leaves the run of episodes in one press.
/// [contextSeasonId] is the season the episode was listed under.
void openEpisodePage(
  BuildContext context,
  AggregatedItem episode, {
  required AggregatedItem? from,
  String? contextSeasonId,
}) {
  final location = Destinations.item(
    episode.id,
    serverId: episode.serverId,
    // Only a special is listed under a season that isn't its own.
    seasonContext: isSpecialEpisode(episode)
        ? seasonContextParam(
            contextSeasonId: contextSeasonId,
            episodeSeasonId: episode.seasonId,
          )
        : null,
  );
  from?.type == 'Episode' && isSameShow(from!, episode)
      ? context.pushReplacement(location)
      : context.push(location);
}

/// Brings the pages in line with [last], the episode playback ended on, when
/// that isn't what the page of [vm] shows. An episode's page becomes the page
/// of [last], and a season page under it, or one playback was started from,
/// becomes the season of [last]. Returns whether anything changed.
bool followLastPlayed(
  BuildContext context,
  ItemDetailViewModel vm,
  Object? last,
) {
  final item = vm.item;
  if (item == null ||
      last is! AggregatedItem ||
      last.type?.toLowerCase() != 'episode') {
    return false;
  }
  final onEpisode = item.type == 'Episode';
  if (!onEpisode && item.type != 'Season') return false;
  final sameShow = isSameShow(item, last);
  if (last.id == item.id || (sameShow && isEntryOf(vm.episodes, last, item))) {
    return false;
  }
  // A special's own season is Specials, which is never the season the viewer
  // was moved into, so only a season page that lists it follows it.
  final seasonId = isSpecialEpisode(last) ? null : last.seasonId;
  final hasSeason = seasonId != null && seasonId.isNotEmpty;
  if (!onEpisode && (!sameShow || !hasSeason || _lists(vm, last))) {
    return false;
  }

  final router = GoRouter.of(context);
  // Another page came up over this one meanwhile.
  final top = router.routerDelegate.currentConfiguration.last;
  final page = context.findAncestorStateOfType<_OpenDetailPageState>();
  if (page != null && page._key != top.pageKey) return false;

  final run = _showPagesOnTop(router, last);
  final full = _isFull(run.first);
  final seasons = run.where((p) => p.item?.type == 'Season').toList();
  final keep =
      seasons.firstWhereOrNull((p) => _lists(p.vm!, last)) ??
      (hasSeason ? null : seasons.firstOrNull);
  _rebuildTop(router, run, keep: keep, locations: [
    if (keep == null && hasSeason && (seasons.isNotEmpty || !onEpisode))
      Destinations.item(seasonId, serverId: last.serverId, full: full),
    if (onEpisode)
      Destinations.item(
        last.id,
        serverId: last.serverId,
        seasonContext: isSpecialEpisode(last)
            ? seasonContextParam(
                contextSeasonId: vm.effectiveSeasonId,
                episodeSeasonId: last.seasonId,
              )
            : null,
        full: full,
      ),
  ]);
  return true;
}

/// Whether [season]'s page lists [episode], a special shown in it included.
bool _lists(ItemDetailViewModel season, AggregatedItem episode) {
  final item = season.item;
  return (item != null && isSameSeason(item, episode)) ||
      episodeIndexIn(season.episodes, episode) >= 0;
}

typedef _ShowPage = ({RouteMatch match, ItemDetailViewModel? vm});

extension on _ShowPage {
  AggregatedItem? get item => vm?.item;
}

/// The page on top, then the season and episode pages of [show] right under
/// it. A page that isn't a season's or an episode's, like the show's own that
/// Marquee plays episodes from, stands alone.
List<_ShowPage> _showPagesOnTop(GoRouter router, AggregatedItem show) {
  bool isOfShow(AggregatedItem? item) =>
      (item?.type == 'Season' || item?.type == 'Episode') &&
      isSameShow(item!, show);
  final matches = router.routerDelegate.currentConfiguration.matches;
  final top = router.routerDelegate.currentConfiguration.last;
  final topVm = _openPages[top.pageKey];
  return [
    (match: top, vm: topVm),
    if (isOfShow(topVm?.item))
      for (final match
          in matches.reversed
              .skip(1)
              .whereType<RouteMatch>()
              .takeWhile(
                (m) => isOfShow(_openPages[m.pageKey]?.item),
              ))
        (match: match, vm: _openPages[match.pageKey]),
  ];
}

bool _isFull(_ShowPage page) => switch (page.match) {
  ImperativeRouteMatch(:final matches) =>
    matches.uri.queryParameters['full'] == 'true',
  _ => false,
};

/// Puts [keep], when one of [run] stays, then a page for each of [locations]
/// in the place of [run], all in one step: a page left behind never loads, and
/// the one kept has its focus as it was.
void _rebuildTop(
  GoRouter router,
  List<_ShowPage> run, {
  required _ShowPage? keep,
  required List<String> locations,
}) {
  final current = router.routerDelegate.currentConfiguration;
  var pages = current.remove(run.last.match);
  if (keep != null) {
    final kept = keep.match;
    pages = keep != run.last && kept is ImperativeRouteMatch && pages.isNotEmpty
        ? pages.push(kept)
        : current.remove(run[run.indexOf(keep) - 1].match);
  }
  for (final location in locations) {
    final matches = router.configuration.findMatch(Uri.parse(location));
    pages = pages.isEmpty
        ? matches
        : pages.push(
            ImperativeRouteMatch(
              pageKey: _newPageKey(),
              matches: matches,
              completer: Completer<Object?>(),
            ),
          );
  }
  router.restore(pages);
}

int _pageCount = 0;

/// The time keeps it apart from keys restored from an earlier run of the app.
ValueKey<String> _newPageKey() => ValueKey(
  'details-${DateTime.now().microsecondsSinceEpoch}-${_pageCount++}',
);
