import 'package:flutter_test/flutter_test.dart';
import 'package:moonfin/data/models/aggregated_item.dart';
import 'package:moonfin/ui/screens/detail/episode_queue.dart';

AggregatedItem _ep(
  String id,
  int? season,
  int? number, {
  int? end,
  int position = 0,
  bool played = false,
  String? at,
}) => AggregatedItem(
  id: id,
  serverId: 'srv',
  rawData: {
    'Id': id,
    'Type': 'Episode',
    'ParentIndexNumber': ?season,
    'IndexNumber': ?number,
    'IndexNumberEnd': ?end,
    'UserData': {
      'Played': played,
      'PlaybackPositionTicks': position,
      'LastPlayedDate': ?at,
    },
  },
);

void main() {
  final season = [for (var n = 1; n <= 4; n++) _ep('e$n', 1, n)];

  (List<String>, int) start(List<AggregatedItem> list, AggregatedItem opened) {
    final (:queue, :index) = queueStartingAt(list, opened);
    expect(queue[index].id, opened.id);
    return ([for (final e in queue) e.id], index);
  }

  void expectStart(
    List<AggregatedItem> list,
    AggregatedItem opened,
    List<String> ids,
    int index,
  ) {
    final (gotIds, gotIndex) = start(list, opened);
    expect(gotIds, ids);
    expect(gotIndex, index);
  }

  test('starts at the entry with its id', () {
    expectStart(season, season[2], ['e1', 'e2', 'e3', 'e4'], 2);
  });

  test("takes the place of the entry with its number", () {
    expectStart(season, _ep('mine', 1, 3), ['e1', 'e2', 'mine', 'e4'], 2);
  });

  test('a file of two episodes takes the place of both', () {
    expectStart(season, _ep('mine', 1, 2, end: 3), ['e1', 'mine', 'e4'], 1);
    expectStart(
      [_ep('e1-2', 1, 1, end: 2), _ep('e3', 1, 3)],
      _ep('mine', 1, 2),
      ['mine', 'e3'],
      0,
    );
  });

  test('goes in by number when the list lacks it', () {
    expectStart(
      [season[0], season[3]],
      _ep('mine', 1, 2),
      ['e1', 'mine', 'e4'],
      1,
    );
    expectStart([season[0]], _ep('mine', 1, 9), ['e1', 'mine'], 1);
  });

  test('plays alone rather than among other seasons, or with no number', () {
    expectStart(season, _ep('mine', 2, 1), ['mine'], 0);
    expectStart(season, _ep('mine', 1, null), ['mine'], 0);
    expectStart(season, _ep('mine', null, 1), ['mine'], 0);
    expectStart(const [], _ep('mine', 1, 1), ['mine'], 0);
  });

  test('a special never stands for an episode of the same number', () {
    final listed = [season[0], _ep('special', 0, 2), season[1]];
    expectStart(listed, _ep('mine', 1, 2), ['e1', 'special', 'mine'], 2);
    expectStart(listed, _ep('mine', 0, 2), ['e1', 'mine', 'e2'], 1);
  });

  test('carries on with the episode part way through, the last played one', () {
    final older = _ep('e2', 1, 2, position: 9, at: '2026-01-01T00:00:00Z');
    final newer = _ep('e4', 1, 4, position: 9, at: '2026-02-01T00:00:00Z');
    expect(episodeToCarryOn([season[0], older, newer])?.id, 'e4');
    expect(episodeToCarryOn([_ep('s', 0, 1), season[0]])?.id, 'e1');
    expect(
      episodeToCarryOn([_ep('e1', 1, 1, played: true, position: 9)]),
      isNull,
    );
  });

  test('stands for an episode by number only when the list lacks its id', () {
    List<String> entriesOf(List<AggregatedItem> list, AggregatedItem episode) =>
        [
          for (final e in list)
            if (isEntryOf(list, e, episode)) e.id,
        ];
    expect(entriesOf(season, _ep('mine', 1, 2)), ['e2']);
    // This library lists both files of episode 2.
    final both = [...season, _ep('mine', 1, 2)];
    expect(entriesOf(both, _ep('mine', 1, 2)), ['mine']);
    expect(entriesOf(both, season[1]), ['e2']);
  });
}
