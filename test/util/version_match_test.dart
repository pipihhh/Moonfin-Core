import 'package:flutter_test/flutter_test.dart';
import 'package:moonfin/data/models/aggregated_item.dart';
import 'package:moonfin/util/version_match.dart';

AggregatedItem _episode(int number, {String? name, int season = 1}) =>
    AggregatedItem(
      id: 's${season}e$number',
      serverId: 's',
      rawData: {
        'Type': 'Episode',
        'Name': name ?? 'Episode $number',
        'SeriesName': 'The Show',
        'SeriesId': 'show',
        'ParentIndexNumber': season,
        'IndexNumber': number,
      },
    );

Map<String, dynamic> _version(
  String id, {
  String? name,
  int width = 1920,
  int height = 1080,
  Map<String, dynamic> range = const {'VideoRange': 'SDR'},
  String codec = 'h264',
  int? bitrate,
  bool probed = true,
}) => {
  'Id': id,
  'Name': name,
  'Bitrate': bitrate,
  'MediaStreams': [
    if (probed)
      {
        'Type': 'Video',
        'Index': 0,
        'Codec': codec,
        'Width': width,
        'Height': height,
        ...range,
      },
  ],
};

String? _pick(
  Map<String, dynamic> playing,
  List<Map<String, dynamic>> versions, {
  AggregatedItem? from,
  AggregatedItem? to,
}) =>
    levelVersions(
          from: from ?? _episode(1),
          playing: playing,
          to: to ?? _episode(2),
          versions: versions,
        ).firstOrNull?['Id']
        as String?;

void main() {
  group('by name', () {
    void same(
      String playing,
      String wanted,
      String other, {
      AggregatedItem? from,
      AggregatedItem? to,
    }) => test('"$playing" goes on with "$wanted"', () {
      expect(
        _pick(
          _version('b1', name: playing, probed: false),
          [
            _version('a2', name: other, probed: false),
            _version('b2', name: wanted, probed: false),
          ],
          from: from,
          to: to,
        ),
        'b2',
      );
    });

    same('WEB-DL', 'web.dl', 'BluRay');
    same(
      'The.Show.S01E01.2160p.WEB-DL.H265-GRP',
      'The.Show.S01E02.2160p.WEB-DL.H265-GRP',
      'The.Show.S01E02.1080p.WEB-DL.H264-GRP',
    );
    same(
      'The Show - S01E01 - Pilot - Remux',
      'The Show - S01E02 - The Long Way - Remux',
      'The Show - S01E02 - The Long Way - WEB',
      from: _episode(1, name: 'Pilot'),
      to: _episode(2, name: 'The Long Way'),
    );
    same(
      'The Show S01E01-1080p',
      'The Show S02E03-1080p',
      'The Show S02E03-4K',
      to: _episode(3, season: 2),
    );
    same('The Show 1x01 GRP', 'The Show 1x02 GRP', 'The Show 1x02 OTHER');
    same('第1集 国语版', '第02集 国语版', '第02集 粤语版');
    same(
      '[Sub] The Show - 01 [1080p][A1B2C3D4]',
      '[Sub] The Show - 02 [1080p][0F9E8D7C]',
      '[Raw] The Show - 02 [1080p][11223344]',
    );
    same(
      'Harbor.2006.S06E01.BluRay.1080p.x265.10bit',
      'Harbor.2006.S06E02.BluRay.1080p.x265.10bit',
      'Harbor.2006.S06E02.Remux.1080p.H.264.TrueHD 5.1.8bit.24fps-GRP',
    );
    // The number is the version's here, not the episode's.
    same('Version 1', 'Version 1', 'Version 2');
    // An episode title the server knows in another language stays in the name.
    same(
      'Harbor.S06E01.Low.Tide.1080p.x265',
      'Harbor.S06E02.High.Water.1080p.x265',
      'Harbor.S06E02.High.Water.1080p.H.264',
    );
    same(
      'Harbor.S06E01.Low.Tide.2160p.HDR10',
      'Harbor.S06E02.High.Water.UHD.HDR',
      'Harbor.S06E02.High.Water.2160p',
    );
    // The 1 of 5.1 is no episode number.
    same(
      'The Show S01E01 DDP5.1x264',
      'The Show S01E02 DDP5.1x264',
      'The Show S01E02 AAC2.0x264',
    );
  });

  test('the name wins over a closer picture', () {
    expect(
      _pick(_version('b1', name: 'Director'), [
        _version('a2', name: 'Theatrical'),
        _version('b2', name: 'Director', width: 1280, height: 720),
      ]),
      'b2',
    );
  });

  test('versions sharing the name are told apart by the picture', () {
    expect(
      _pick(_version('b1', name: 'GRP', width: 3840, height: 2160), [
        _version('a2', name: 'GRP'),
        _version('b2', name: 'GRP', width: 3840, height: 2160),
        _version('c2', name: 'OTHER', width: 3840, height: 2160),
      ]),
      'b2',
    );
  });

  test('a name with nothing but the episode in it says nothing', () {
    expect(
      _pick(
        _version('b1', name: 'The Show S01E01', width: 3840, height: 2160),
        [
          _version('a2', name: 'The Show S01E02'),
          _version('b2', name: 'x', width: 3840, height: 2160),
        ],
      ),
      'b2',
    );
  });

  group('by picture', () {
    test('resolution, whatever the crop', () {
      expect(
        _pick(_version('b1', width: 3840, height: 2160), [
          _version('a2'),
          _version('b2', width: 3840, height: 1600),
        ]),
        'b2',
      );
    });

    test('HDR kind, in the words Emby and Jellyfin use', () {
      final versions = [
        _version('sdr'),
        _version('dv', range: {'ExtendedVideoType': 'DolbyVision'}),
        _version('hdr', range: {'VideoRange': 'HDR 10'}),
      ];
      expect(
        _pick(_version('x', range: {'VideoRangeType': 'HDR10'}), versions),
        'hdr',
      );
      expect(
        _pick(
          _version('x', range: {'VideoRangeType': 'DOVIWithHDR10'}),
          versions,
        ),
        'dv',
      );
    });

    test('then codec before bitrate', () {
      expect(
        _pick(_version('b1', codec: 'hevc', bitrate: 8000000), [
          _version('a2', bitrate: 8000000),
          _version('b2', codec: 'hevc', bitrate: 20000000),
        ]),
        'b2',
      );
    });

    test('then the closest bitrate', () {
      expect(
        _pick(_version('b1', bitrate: 8000000), [
          _version('a2', bitrate: 30000000),
          _version('n2'),
          _version('b2', bitrate: 6000000),
        ]),
        'b2',
      );
    });
  });

  group("the server's default", () {
    test('when no version has the resolution and HDR kind', () {
      expect(
        _pick(_version('b1', width: 3840, height: 2160), [
          _version('a2'),
          _version('c2', width: 1280, height: 720),
        ]),
        isNull,
      );
    });

    test('when nothing is known of the pictures', () {
      expect(
        _pick(_version('b1', name: 'X', probed: false), [
          _version('a2', name: 'Y', probed: false),
          _version('c2', name: 'Z', probed: false),
        ]),
        isNull,
      );
    });

    test('when the names say another picture', () {
      expect(
        _pick(_version('b1', name: 'Low Tide 2160p', probed: false), [
          _version('a2', name: 'High Water 1080p', probed: false),
          _version('c2', name: 'High Water 720p', probed: false),
        ]),
        isNull,
      );
    });

    test('when there is one version, or none', () {
      final playing = _version('b1', name: 'B');
      expect(_pick(playing, [_version('b2', name: 'B')]), isNull);
      expect(_pick(playing, []), isNull);
    });
  });
}
