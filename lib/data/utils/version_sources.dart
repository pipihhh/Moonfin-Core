import 'package:server_core/server_core.dart';

/// What the server finds in the version [mediaSourceId] of [itemId], which can
/// be listed without streams, as a .strm is until it's played. Each source
/// that has streams, and nothing for one that can't be read.
Future<List<Map<String, dynamic>>> fetchVersionSources(
  MediaServerClient client,
  String itemId,
  String mediaSourceId,
) async {
  final info = await client.playbackApi.getPlaybackInfo(
    itemId,
    requestBody: PlaybackInfoRequest(
      itemId: itemId,
      mediaSourceId: mediaSourceId,
      autoOpenLiveStream: false,
    ).toJson(),
    userId: client.userId,
  );
  return [
    for (final source
        in (info['MediaSources'] as List? ?? const []).whereType<Map>())
      if ((source['MediaStreams'] as List?)?.isNotEmpty ?? false)
        source.cast<String, dynamic>(),
  ];
}
