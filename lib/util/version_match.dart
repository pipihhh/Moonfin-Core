import 'package:collection/collection.dart' show mergeSort;

import '../data/models/aggregated_item.dart';
import '../data/utils/video_range_label.dart';
import 'media_source_summary.dart';

/// The one of [versions] of [to] most like [playing], a version of [from], or
/// null to leave the choice to the server.
///
/// The same name counts most, once what names the episode is taken out of it.
/// Without one, a version has to share the resolution and HDR kind. The codec,
/// the most words in common and then the closest bitrate settle what is left. All of these are read out
/// of the names while a version is unprobed and lists no streams.
Map<String, dynamic>? matchVersion({
  required AggregatedItem from,
  required Map<String, dynamic> playing,
  required AggregatedItem to,
  required List<Map<String, dynamic>> versions,
}) => levelVersions(
  from: from,
  playing: playing,
  to: to,
  versions: versions,
).firstOrNull;

/// The [versions] [matchVersion] can only tell apart by their bitrate, the
/// closest first. Empty when nothing is alike.
List<Map<String, dynamic>> levelVersions({
  required AggregatedItem from,
  required Map<String, dynamic> playing,
  required AggregatedItem to,
  required List<Map<String, dynamic>> versions,
}) {
  if (versions.length < 2) return const [];

  final name = _versionName(playing, from);
  // Word for word first: in "Version 1" the number can pass for the episode's.
  var named = versions
      .where((v) => _name(v).isNotEmpty && _name(v) == _name(playing))
      .toList();
  if (named.isEmpty && name.isNotEmpty) {
    named = versions.where((v) => _versionName(v, to) == name).toList();
  }
  // A name every version carries tells none of them apart.
  if (named.isNotEmpty && named.length < versions.length) {
    final alike = _samePicture(named, playing);
    return _closest(alike.isEmpty ? named : alike, playing, name, to);
  }
  return _closest(_samePicture(versions, playing), playing, name, to);
}

final _episodeMarkers = [
  // S01E02, S01E01E02, S01E01-E02 and S01E01-02, but not the 1080 of
  // S01E01-1080p.
  RegExp(
    r'(?<![a-z0-9])s\d{1,4}[\s._-]*e\d{1,4}(?:-?e\d{1,4}|-\d{1,3}(?![\da-z]))*',
  ),
  // 1x02, but not the 1x264 of 5.1x264.
  RegExp(r'(?<![\w.])\d{1,2}x\d{2,3}(?!\d)'),
  RegExp(r'(?<![a-z])(?:season|episode)[\s._-]*\d+'),
  RegExp(r'第\s*[\d一二三四五六七八九十百]+\s*[季集话話期]'),
  // The checksum anime releases end on.
  RegExp(r'\[[0-9a-f]{8}\]'),
];
final _separators = RegExp(r'[^\p{L}\p{N}]+', unicode: true);

String _words(String text) =>
    ' ${text.toLowerCase().replaceAll(_separators, ' ').trim()} ';

String _name(Map<String, dynamic> version) =>
    (version['Name'] as String? ?? '').trim().toLowerCase();

/// What a version's name says beyond which episode it is, or nothing.
String _versionName(Map<String, dynamic> version, AggregatedItem episode) {
  var name = _name(version);
  for (final marker in _episodeMarkers) {
    name = name.replaceAll(marker, ' ');
  }
  final number = episode.indexNumber;
  if (number != null) {
    // "Show - 02 [1080p]". Dots don't count around it, or 5.1 would lose its 1.
    name = name.replaceAll(
      RegExp('(?<=^|[\\s_-])0*$number(?=\$|[\\s_-])'),
      ' ',
    );
  }
  var words = _words(name);
  for (final title in [episode.seriesName, episode.name]) {
    final said = _words(title ?? '');
    if (said.trim().isNotEmpty) words = words.replaceAll(said, ' ');
  }
  return words.trim();
}

Map<String, dynamic>? _video(Map<String, dynamic> version) =>
    mediaSourceStreams(version).where((s) => s['Type'] == 'Video').firstOrNull;

typedef _Picture = ({String? resolution, String range, String? codec});

_Picture _pictureFromStreams(Map<String, dynamic> version) {
  final video = _video(version)!;
  return (
    resolution: AggregatedItem(
      id: '',
      serverId: '',
      rawData: {
        'MediaStreams': [video],
      },
    ).videoResolution,
    range: videoRangeLabel(video),
    codec: video['Codec']?.toString().toLowerCase(),
  );
}

final _resolutionsInName = {
  '1080p': RegExp(r' 1080p '),
  '720p': RegExp(r' 720p '),
  // Last, since a 1080p file can come off a "UHD BluRay".
  '4K': RegExp(r' (?:2160p|4k|uhd) '),
};
final _rangesInName = {
  'Dolby Vision': RegExp(r' (?:dv|dovi|dolby vision) '),
  'HDR': RegExp(r' (?:hdr|hdr10|hdr10plus|hlg) '),
};
final _codecsInName = {
  'hevc': RegExp(r' (?:[xh] ?265|hevc) '),
  'h264': RegExp(r' (?:[xh] ?264|avc) '),
  'av1': RegExp(r' av1 '),
};

_Picture _pictureFromName(Map<String, dynamic> version) {
  final words = _words(_name(version));
  String? said(Map<String, RegExp> kinds) =>
      kinds.entries.where((e) => e.value.hasMatch(words)).firstOrNull?.key;
  return (
    resolution: said(_resolutionsInName),
    range: said(_rangesInName) ?? 'SDR',
    codec: said(_codecsInName),
  );
}

/// How to read the picture of [playing] and [versions] alike. What a name says
/// can't be held against what streams say, so one unprobed version puts all of
/// them down to their names.
_Picture Function(Map<String, dynamic>) _reader(
  List<Map<String, dynamic>> versions,
  Map<String, dynamic> playing,
) => [playing, ...versions].every((v) => _video(v) != null)
    ? _pictureFromStreams
    : _pictureFromName;

/// The [versions] with the resolution and HDR kind of [playing].
List<Map<String, dynamic>> _samePicture(
  List<Map<String, dynamic>> versions,
  Map<String, dynamic> playing,
) {
  final read = _reader(versions, playing);
  final wanted = read(playing);
  if (wanted.resolution == null) return const [];
  return versions.where((v) {
    final picture = read(v);
    return picture.resolution == wanted.resolution &&
        picture.range == wanted.range;
  }).toList();
}

/// Those with [playing]'s codec and then the most words of its [name], such as
/// the source and the release group. The closest bitrate leads, then the order
/// they came in.
List<Map<String, dynamic>> _closest(
  List<Map<String, dynamic>> versions,
  Map<String, dynamic> playing,
  String name,
  AggregatedItem to,
) {
  final read = _reader(versions, playing);
  final codec = read(playing).codec;
  final sameCodec = versions.where((v) => read(v).codec == codec).toList();
  final words = name.split(' ').toSet();
  int shared(Map<String, dynamic> v) =>
      _versionName(v, to).split(' ').toSet().intersection(words).length;
  final candidates = sameCodec.isEmpty ? versions : sameCodec;
  final most = candidates.map(shared).fold(0, (a, b) => a > b ? a : b);
  final bitrate = playing['Bitrate'] as num?;
  num distance(Map<String, dynamic> v) {
    final other = v['Bitrate'] as num?;
    return bitrate == null || other == null
        ? double.infinity
        : (other - bitrate).abs();
  }

  final level = [
    for (final v in candidates)
      if (shared(v) == most) v,
  ];
  mergeSort(level, compare: (a, b) => distance(a).compareTo(distance(b)));
  return level;
}
