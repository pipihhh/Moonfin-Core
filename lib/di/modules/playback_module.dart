import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:get_it/get_it.dart';
import 'package:playback_core/playback_core.dart';
import 'package:playback_jellyfin/playback_jellyfin.dart';
import 'package:playback_emby/playback_emby.dart';
import 'package:playback_plex/playback_plex.dart';
import 'package:server_core/server_core.dart';

import '../../data/models/aggregated_item.dart';
import '../../data/offline/connectivity_aware_media_server_client.dart';
import '../../data/repositories/offline_repository.dart';
import '../../data/services/audiobook_bookmarks_service.dart';
import '../../data/services/audiobook_notes_service.dart';
import '../../data/services/audiobook_resume_service.dart';
import '../../data/services/auto_download_service.dart';
import '../../data/services/connectivity_service.dart';
import '../../data/services/download_service.dart';
import '../../data/services/log_service.dart';
import '../../data/services/blocked_content_gate.dart';
import '../../data/services/media_server_client_factory.dart';
import '../../data/services/offline_playback_tracker.dart';
import '../../data/services/remove_watched_planner.dart';
import '../../data/services/remove_watched_service.dart';
import '../../data/services/user_data_sync.dart';
import '../../playback/local_aware_player_service.dart';
import '../../playback/local_first_media_stream_resolver.dart';

import '../../playback/hdr_stream_capability.dart';
import '../../playback/headless_session_bootstrap.dart';
import '../../playback/last_playback_session_store.dart';
import '../../playback/media_browse_service.dart';
import '../../playback/html_video_backend.dart';
import '../../playback/known_defects.dart';
import '../../playback/external_player_policy.dart';
import '../../playback/apple_player_ui.dart';
import '../../playback/native_apple_player_backend.dart';
import '../../playback/auto_bitrate_service.dart';
import '../../playback/aether_backend.dart';
import '../../playback/media_kit_player_backend.dart';
import '../../playback/media3_player_backend.dart';
import '../../playback/offline_stream_resolver.dart';
import '../../playback/playback_profile_diagnostics.dart';
import '../../playback/silo_playback_environment.dart';
import '../../playback/server_shuffle_queue.dart';
import '../../playback/silo_plugin_for.dart';
import '../../playback/sleep_timer_controller.dart';
import '../../platform/pip_service.dart';
import '../../preference/preference_constants.dart';
import '../../preference/user_preferences.dart';
import '../../syncplay/syncplay_manager.dart';
import '../../watch_party/silo_watch_party_manager.dart';
import '../../watch_party/watch_party_rooms_service.dart';
import '../../util/platform_detection.dart';
import '../../util/episode_playability.dart';
import '../../util/season_queue_context.dart';
import '../../util/subtitle_track_logic.dart';
import '../../util/playback_track_selection.dart';
import '../../util/secondary_subtitle_track_selection.dart';
import '../../data/utils/version_sources.dart';
import '../../util/media_source_summary.dart';
import '../../util/track_memory.dart';
import '../../util/version_match.dart';

final _getIt = GetIt.instance;

bool _needsDolbyVisionFallback(StreamResolutionResult resolution) {
  for (final stream in resolution.mediaStreams) {
    if (HdrStreamCapability.needsDolbyVisionFallback(stream)) {
      return true;
    }
  }
  return false;
}

bool _shouldUseHtmlVideoBackend(StreamResolutionResult resolution) {
  if (!PlatformDetection.isWeb) {
    return false;
  }

  final mediaType = resolution.mediaType.trim().toLowerCase();
  if (mediaType != 'video') {
    return false;
  }

  return true;
}

String? _currentShowMemoryId(PlaybackManager manager, UserPreferences prefs) {
  final currentItem = manager.queueService.currentItem;
  return currentItem is AggregatedItem
      ? showMemoryIdOf(prefs, currentItem)
      : null;
}

String? _currentOriginalLanguage(PlaybackManager manager) {
  final currentItem = manager.queueService.currentItem;
  return currentItem is AggregatedItem ? currentItem.originalLanguage : null;
}

/// The audio settled for the item about to play only counts for its subtitles,
/// which are picked after it. The audio selector is handed a pick directly.
SessionTrackChoices _sessionTrackChoices(
  PlaybackManager manager, {
  required bool includeSettledAudio,
}) => SessionTrackChoices(
  explicitAudioIndex: includeSettledAudio ? manager.audioStreamIndex : null,
  audioLanguage: manager.lastExplicitAudioLanguage,
  audioIndex: manager.lastExplicitAudioIndex,
  audioTitle: manager.lastExplicitAudioTitle,
  subtitleLanguage: manager.lastExplicitSubtitleLanguage,
  subtitleEnabled: manager.lastExplicitSubtitleEnabled,
);

/// Has [manager] start each item on the audio and subtitles the viewer's
/// settings call for.
@visibleForTesting
void wireTrackSelectors(PlaybackManager manager, UserPreferences prefs) {
  manager.audioTrackSelector = (audioStreams, explicitIndex, serverIndex) {
    if (explicitIndex != null) return explicitIndex;

    return selectPlaybackAudioIndex(
      audioStreams: audioStreams,
      prefs: prefs,
      seriesId: _currentShowMemoryId(manager, prefs),
      originalLanguage: _currentOriginalLanguage(manager),
      serverAudioIndex: serverIndex,
      session: _sessionTrackChoices(manager, includeSettledAudio: false),
    );
  };

  manager.similarTracks = (streams, picked) => mostSimilarTracks(
    streams,
    title: (picked['Title'] ?? picked['DisplayTitle']) as String? ?? '',
    language: picked['Language'] as String? ?? '',
    hearingImpaired: isSdhSubtitleStream(picked),
    commentary: isCommentaryTrack(picked),
    codec: picked['Codec'] as String? ?? '',
  );

  manager
      .subtitleTrackSelector = (subtitleStreams, audioStreams, explicitIndex) {
    if (explicitIndex != null) return explicitIndex;

    return selectPlaybackSubtitleIndex(
      subtitleStreams: subtitleStreams,
      audioStreams: audioStreams,
      prefs: prefs,
      seriesId: _currentShowMemoryId(manager, prefs),
      originalLanguage: _currentOriginalLanguage(manager),
      session: _sessionTrackChoices(manager, includeSettledAudio: true),
    );
  };
}

/// The version [stream] played of [item], the way the item lists it, with what
/// only playing it told.
Map<String, dynamic> _playedVersion(
  AggregatedItem item,
  StreamResolutionResult stream,
) {
  // A source the server probed on the way comes back under another id, which
  // only an episode with a single version can still be recognised by.
  final id = MediaStreamResolver.resolveStaticMediaSourceId(
    item,
    stream.mediaSourceId,
  );
  final played =
      item.mediaSources.where((v) => v['Id'] == id).firstOrNull ??
      const <String, dynamic>{};
  return {
    ...played,
    'Bitrate': played['Bitrate'] ?? stream.sourceBitrate,
    // An unprobed version lists no streams until it plays.
    if (mediaSourceStreams(played).isEmpty) 'MediaStreams': stream.mediaStreams,
  };
}

/// Where a queue entry keeps the tracks its versions were asked for, by version
/// id. Apart from the versions as listed, which are matched by what they list.
const _versionTracksKey = '__moonfinVersionTracks';

/// Has [manager] save what an item plays with, its version and tracks, for the
/// item itself and for the rest of its show, and start every item on what is
/// saved for it. Moving on within a show keeps to the version playing.
@visibleForTesting
void wireTrackMemory(
  PlaybackManager manager,
  UserPreferences prefs, {
  required MediaServerClient? Function(String serverId) clientFor,
  required Future<bool> Function(String itemId) isDownloaded,
}) {
  manager.startSelector = (item, {previousItem, previousStream}) async {
    if (item is! AggregatedItem || item.type == 'Audio') return null;
    final client = clientFor(item.serverId);
    if (client == null) return null;
    final time = Stopwatch()..start();
    // Naming a version other than the downloaded one would stream it instead,
    // or fail with the server out of reach.
    final playsDownload =
        !manager.streamsFromServer || shouldUseOfflineCatalog();
    if (playsDownload && await isDownloaded(item.id)) return null;

    // Silo plans the version along with the rest of the stream.
    final choosesVersion = client.serverType != ServerType.silo;

    // A queue built from a list holds episodes without their versions, so the
    // one about to play is asked about. Its chapters come along for the player
    // and its cast, which would ask for them next.
    Future<void> listVersions(AggregatedItem episode) async {
      if (episode.mediaSources.isNotEmpty) return;
      final full = await client.itemsApi.getItem(
        episode.id,
        fields: 'MediaSources,MediaStreams,Chapters,People',
      );
      for (final key in const [
        'MediaSources',
        'MediaStreams',
        'Chapters',
        'People',
      ]) {
        if (full[key] case final listed?) episode.rawData[key] = listed;
      }
    }

    Future<List<Map<String, dynamic>>> tracksOf(
      Map<String, dynamic> version,
    ) async {
      final id = version['Id'].toString();
      final kept =
          item.rawData[_versionTracksKey] ??=
              <String, List<Map<String, dynamic>>>{};
      return kept[id] ??= mediaSourceStreams(
        (await fetchVersionSources(client, item.id, id))
                .where((s) => s['Id']?.toString() == id)
                .firstOrNull ??
            const {},
      );
    }

    final previous =
        previousItem is AggregatedItem &&
            previousStream != null &&
            _isEpisodeQueueItem(previousItem) &&
            _isEpisodeQueueItem(item) &&
            isSameShow(previousItem, item)
        ? previousItem
        : null;
    final showHasVersion = hasShowVersion(prefs, item);
    if (choosesVersion &&
        (previous != null ||
            showHasVersion ||
            prefs.getItemVersion(item.id) != null)) {
      await listVersions(item);
    }
    final saved = savedTracksOf(prefs, item, ofShow: false);
    if (choosesVersion &&
        item.mediaSources.length > 1 &&
        (previous != null || saved.versionId == null)) {
      // The show's version is the one playing, or the one that comes back after
      // an episode without it.
      var level = versionsLikeShows(prefs, item);
      if (previous != null && !showHasVersion) {
        await listVersions(previous);
        level = levelVersions(
          from: previous,
          playing: _playedVersion(previous, previousStream!),
          to: item,
          versions: item.mediaSources,
        );
      }
      if (level.isNotEmpty) {
        final version = await settleVersion(
          prefs,
          item,
          level,
          ask: tracksOf,
          // Ahead of the manager, which drops the choice when its time is up.
          limit:
              PlaybackManager.startLookupTimeout -
              const Duration(milliseconds: 500) -
              time.elapsed,
          isOver: () => !identical(manager.queueService.currentItem, item),
        );
        return (version: version, audio: null, subtitle: null);
      }
    }
    return (
      version: item.mediaSources
          .where((v) => v['Id']?.toString() == saved.versionId)
          .firstOrNull,
      audio: saved.audio,
      subtitle: saved.subtitle,
    );
  };

  manager.onStreamStarted = (item, stream) {
    if (item is! AggregatedItem ||
        item.type == 'Audio' ||
        stream.liveStreamId != null) {
      return;
    }
    unawaited(rememberItemVersion(prefs, item, stream.mediaSourceId));

    // A download, a group and Silo settle the version themselves.
    if (stream.isLocalMedia ||
        manager.hasTransportInterceptor ||
        clientFor(item.serverId)?.serverType == ServerType.silo) {
      return;
    }
    final played = _playedVersion(item, stream);
    // One the item doesn't list can't be told from its others by name.
    if (played['Id'] == null) return;
    // The one most like the show's can still be another, and with nothing alike
    // the default plays. Neither says anything new of the show.
    final alike = versionsLikeShows(prefs, item);
    if (hasShowVersion(prefs, item) &&
        (alike.isEmpty || alike.any((v) => v['Id'] == played['Id']))) {
      return;
    }
    unawaited(rememberShowVersion(prefs, item, played));
  };
  manager.onSubtitleTrackChanged = (itemId, index) {
    prefs.setItemSubtitleStreamIndex(itemId, index);
  };
  manager.onAudioTrackChanged = (itemId, index) {
    prefs.setItemAudioStreamIndex(itemId, index);
  };

  // This choice carries to the next episode, so it takes the selected signal
  // rather than the changed ones above, which also fire without the viewer.
  void remember(int index, {required bool audio}) {
    final item = manager.queueService.currentItem;
    // Without a series there is nothing to remember a choice for.
    if (item is! AggregatedItem || (item.seriesId ?? '').isEmpty) return;
    // The picker's index points into the resolved streams; a queued or Next Up
    // item often lists none of its own.
    final raw = manager.currentResolution?.mediaStreams ??
        item.rawData['MediaStreams'] as List? ??
        const [];
    final kind = audio ? 'audio' : 'subtitle';
    final pref = createSeriesTrackPreferenceFromStream(
      streams: raw
          .whereType<Map>()
          .map((e) => e.cast<String, dynamic>())
          .where((s) => (s['Type'] as String?)?.toLowerCase() == kind)
          .toList(),
      selectedIndex: index,
    );
    // A track the item doesn't list, an external one added mid playback say,
    // leaves nothing to recognise it by later, so the last choice stays.
    if (pref.isEmpty) return;
    unawaited(rememberShowTrack(prefs, item, pref, audio: audio));
    _rememberSeriesTrackOnServer(
      item,
      item.seriesId!,
      index,
      subtitle: !audio,
    );
  }

  manager.onSubtitleTrackSelected = (_, index) => remember(index, audio: false);
  manager.onAudioTrackSelected = (_, index) => remember(index, audio: true);
}

/// Why this client refuses to direct play [resolution], or null when it does
/// not. Named rather than boolean because a client-side refusal leaves the
/// server's transcodingReasons empty, and a report with no reason at all was
/// what made a display probe failure so hard to recognize.
@visibleForTesting
String? dolbyVisionTranscodeReason(
  StreamResolutionResult resolution,
  UserPreferences prefs,
) {
  if (!(PlatformDetection.isAndroid && PlatformDetection.isTV)) {
    return null;
  }

  // A local resolution is never swapped for a server stream.
  if (resolution.isLocalMedia) {
    return null;
  }

  if (_hasUnsupportedDolbyVisionProfile(resolution)) {
    return 'dolbyVisionProfileNotDirectPlayable';
  }

  if (!_needsDolbyVisionFallback(resolution)) {
    return null;
  }

  if (PlatformDetection.supportsDolbyVision) {
    return null;
  }

  if (!PlatformDetection.supportsAnyHdr) {
    return 'displayReportsNoHdr';
  }

  final selected = prefs.get(UserPreferences.dolbyVisionFallbackBehavior);
  if (selected == DolbyVisionFallbackBehavior.transcode) {
    return 'dolbyVisionFallbackPreferenceTranscode';
  }
  if (selected == DolbyVisionFallbackBehavior.hdr10Fallback &&
      !PlatformDetection.supportsHdr10) {
    return 'displayLacksHdr10ForFallback';
  }

  return null;
}

bool _hasUnsupportedDolbyVisionProfile(StreamResolutionResult resolution) {
  final prefs = _getIt<UserPreferences>();
  final allowDolbyVisionProfile7ElDirectPlay =
      KnownDefects.shouldAllowDolbyVisionProfile7ElDirectPlay(
        behavior: prefs.get(
          UserPreferences.dolbyVisionProfile7DirectPlayBehavior,
        ),
        // The media3 backend carries the DoVi compat chain, so P7 renders
        // through conversion or stripping wherever it plays.
        hasDoviCompat: PlatformDetection.isAndroid,
      );
  for (final stream in resolution.mediaStreams) {
    if (HdrStreamCapability.streamNeedsDolbyVisionProfileTranscode(
      stream,
      allowDolbyVisionProfile7ElDirectPlay:
          allowDolbyVisionProfile7ElDirectPlay,
    )) {
      return true;
    }
  }
  return false;
}

bool _isEpisodeQueueItem(AggregatedItem item) {
  final type = item.type?.trim().toLowerCase();
  return type == 'episode';
}

MediaServerClient? _resolveClientForServerId(String serverId) {
  final factory = _getIt<MediaServerClientFactory>();
  final direct = factory.getClientIfExists(serverId);
  if (direct != null) return direct;

  if (factory.clients.length == 1) {
    return factory.clients.values.first;
  }

  return null;
}

int? _asInt(dynamic value) {
  if (value is int) return value;
  if (value is num) return value.toInt();
  if (value is String) return int.tryParse(value);
  return null;
}

List<AggregatedItem> _mapServerItemsToAggregated(
  List<dynamic> items,
  String serverId,
) {
  return items
      .whereType<Map<String, dynamic>>()
      .map((raw) {
        final id = raw['Id']?.toString();
        if (id == null || id.isEmpty) {
          return null;
        }
        return AggregatedItem(id: id, serverId: serverId, rawData: raw);
      })
      .whereType<AggregatedItem>()
      .toList(growable: false);
}

Future<List<AggregatedItem>> _fetchSeasonEpisodes({
  required MediaServerClient client,
  required String serverId,
  required String seriesId,
  required String seasonId,
}) async {
  final data = await client.itemsApi.getEpisodes(
    seriesId,
    seasonId: seasonId,
    fields: kSeasonQueueEpisodeFields,
  );
  final rawItems = (data['Items'] as List?) ?? const [];
  final episodes = _mapServerItemsToAggregated(rawItems, serverId);
  return orderSeasonEpisodes(episodes);
}

Future<String?> _resolveNextSeasonId({
  required MediaServerClient client,
  required String seriesId,
  required int currentSeasonNumber,
}) async {
  final seasonsData = await client.itemsApi.getSeasons(seriesId);
  final seasonItems = (seasonsData['Items'] as List?) ?? const [];

  int? bestSeasonNumber;
  String? bestSeasonId;
  for (final raw in seasonItems.whereType<Map<String, dynamic>>()) {
    final candidateId = raw['Id']?.toString();
    if (candidateId == null || candidateId.isEmpty) continue;

    final candidateNumber = _asInt(
      raw['IndexNumber'] ?? raw['ParentIndexNumber'],
    );
    if (candidateNumber == null || candidateNumber <= currentSeasonNumber) {
      continue;
    }

    if (bestSeasonNumber == null || candidateNumber < bestSeasonNumber) {
      bestSeasonNumber = candidateNumber;
      bestSeasonId = candidateId;
    }
  }

  return bestSeasonId;
}

@visibleForTesting
Future<List<dynamic>> nextSeasonItemsProvider(
  dynamic completedItem,
  List<dynamic> queueItems,
  int _,
) async {
  if (completedItem is! AggregatedItem) return const <dynamic>[];
  // A server's shuffle grows by the item it picks next.
  final shuffled = await ServerShuffleQueue.instance.extend(completedItem);
  if (shuffled != null) return shuffled;
  if (!_isEpisodeQueueItem(completedItem)) return const <dynamic>[];

  final seriesId = completedItem.seriesId;
  if (seriesId == null || seriesId.isEmpty) return const <dynamic>[];

  if (queueItems.any((item) => item is! AggregatedItem)) {
    return const <dynamic>[];
  }
  final episodeQueue = queueItems.cast<AggregatedItem>();

  // An inlined special carries the Specials season on itself, so the season to
  // continue from is the one the rest of the queue is made of.
  final queueSeason = resolveQueueSeason(episodeQueue);
  final seasonId = queueSeason?.seasonId ?? completedItem.seasonId;
  final seasonNumber =
      queueSeason?.seasonNumber ?? completedItem.parentIndexNumber;
  if (seasonId == null || seasonId.isEmpty) return const <dynamic>[];
  if (seasonNumber == null) return const <dynamic>[];

  if (!isSeasonScopedEpisodeQueue(
    episodeQueue,
    playing: completedItem,
    seasonId: seasonId,
    seasonNumber: seasonNumber,
  )) {
    return const <dynamic>[];
  }

  final client = _resolveClientForServerId(completedItem.serverId);
  if (client == null) return const <dynamic>[];

  List<AggregatedItem> currentSeasonEpisodes;
  try {
    currentSeasonEpisodes = await _fetchSeasonEpisodes(
      client: client,
      serverId: completedItem.serverId,
      seriesId: seriesId,
      seasonId: seasonId,
    );
  } catch (_) {
    return const <dynamic>[];
  }

  if (!isSeasonFinale(completedItem, currentSeasonEpisodes)) {
    // One that started alone, its season's list being late, goes on here.
    final alone = episodeQueue.where(playsWithoutItsSeason).firstOrNull;
    final at = alone == null
        ? -1
        : currentSeasonEpisodes.indexWhere((e) => e.id == alone.id);
    final queued = {for (final item in episodeQueue) item.id};
    return at < 0
        ? const <dynamic>[]
        : currentSeasonEpisodes
              .skip(at + 1)
              .where(isEligibleNextEpisodeCandidate)
              .where((e) => !queued.contains(e.id))
              .toList();
  }

  String? nextSeasonId;
  try {
    nextSeasonId = await _resolveNextSeasonId(
      client: client,
      seriesId: seriesId,
      currentSeasonNumber: seasonNumber,
    );
  } catch (_) {
    return const <dynamic>[];
  }

  if (nextSeasonId == null || nextSeasonId.isEmpty) {
    return const <dynamic>[];
  }

  try {
    final nextSeasonEpisodes = await _fetchSeasonEpisodes(
      client: client,
      serverId: completedItem.serverId,
      seriesId: seriesId,
      seasonId: nextSeasonId,
    );
    final playableEpisodes = nextSeasonEpisodes
        .where(isEligibleNextEpisodeCandidate)
        .toList();
    return playableEpisodes;
  } catch (_) {
    return const <dynamic>[];
  }
}

/// Writes a series' track choice through to a server that keeps one
/// ([SeriesTrackPreferencesApi], Silo). Best effort: the device's
/// own choice is already saved.
void _rememberSeriesTrackOnServer(
  dynamic item,
  String seriesId,
  int streamIndex, {
  required bool subtitle,
}) {
  if (item is! AggregatedItem) return;
  final Object? items;
  try {
    items = _resolveClientForServerId(item.serverId)?.itemsApi;
  } catch (_) {
    return;
  }
  if (items is! SeriesTrackPreferencesApi) return;
  final write = subtitle
      ? items.setSeriesSubtitleChoice(
          seriesId,
          itemId: item.id,
          streamIndex: streamIndex,
        )
      : items.setSeriesAudioChoice(
          seriesId,
          itemId: item.id,
          streamIndex: streamIndex,
        );
  write.catchError((Object _) {});
}

void registerPlaybackModule() {
  final pipService = PipService();
  _getIt.registerSingleton<PipService>(pipService);

  final prefs = _getIt<UserPreferences>();

  MediaKitPlayerBackend? backend;
  Media3PlayerBackend? media3Backend;
  NativeApplePlayerBackend? nativeApplePlayerBackend;
  AetherBackend? iosBackend;

  if (PlatformDetection.isAppleTV) {
    nativeApplePlayerBackend = NativeApplePlayerBackend(prefs);
    _getIt.registerSingleton<NativeApplePlayerBackend>(nativeApplePlayerBackend);
    // Backs the Flutter player option. It sits idle until a video picks it.
    iosBackend = AetherBackend(prefs);
    _getIt.registerSingleton<AetherBackend>(iosBackend);
  } else if (PlatformDetection.isIOS || PlatformDetection.isMacOS) {
    // AetherEngine serves main playback on iOS and macOS: video, live TV,
    // music, audiobooks and offline. The media_kit backend isn't constructed,
    // though on macOS media_kit itself stays for trailers and theme music.
    iosBackend = AetherBackend(prefs);
    _getIt.registerSingleton<AetherBackend>(iosBackend);
    // Backs the native player. It sits idle until a video picks it.
    nativeApplePlayerBackend = NativeApplePlayerBackend(prefs);
    _getIt.registerSingleton<NativeApplePlayerBackend>(nativeApplePlayerBackend);
  } else {
    backend = MediaKitPlayerBackend(prefs);
    _getIt.registerSingleton<MediaKitPlayerBackend>(backend);
    // The constructor subscribes to moonfin/media3_video_events, which only
    // Android implements, so building this anywhere else raises on its own.
    if (PlatformDetection.isAndroid) {
      media3Backend = Media3PlayerBackend(prefs);
      _getIt.registerSingleton<Media3PlayerBackend>(media3Backend);
    }
  }

  HtmlVideoBackend? htmlBackend;
  if (PlatformDetection.isWeb) {
    htmlBackend = HtmlVideoBackend(prefs);
    _getIt.registerSingleton<HtmlVideoBackend>(htmlBackend);
  }

  final useMedia3ByDefault =
      PlatformDetection.isAndroid &&
      prefs.get(UserPreferences.playbackEnginePreference) ==
          PlaybackEnginePreference.media3;
  final PlayerBackend initialBackend = PlatformDetection.isAppleTV
      ? nativeApplePlayerBackend!
      : (PlatformDetection.isIOS || PlatformDetection.isMacOS)
      ? iosBackend!
      : PlatformDetection.isWeb
      ? (htmlBackend ?? backend!)
      : (useMedia3ByDefault ? media3Backend! : backend!);
  _getIt.registerSingleton<PlayerBackend>(initialBackend);

  final manager = PlaybackManager()
    // Apple plays a live server playlist through AVPlayer, which shows
    // interlaced video as a black picture.
    ..deinterlaceLiveTvOnServer =
        PlatformDetection.isApple || PlatformDetection.isAppleTV;
  manager.onTransportInterceptorChanged = () =>
      unawaited(pipService.setInGroup(manager.hasTransportInterceptor));
  // A launch that hangs goes quiet in the network log, since the stall sits
  // between requests. The bringup phases bracket every stage of a start, so
  // the last phase in a report names the stage that never finished.
  var lastBringupPhase = PlaybackBringupPhase.idle;
  manager.bringupStateStream.listen((state) {
    if (state.phase == lastBringupPhase) return;
    lastBringupPhase = state.phase;
    if (state.phase == PlaybackBringupPhase.idle) return;
    final log = _getIt<LogService>();
    final detail = [
      ?state.backend,
      if (state.itemId != null) 'item ${state.itemId}',
      ?state.playMethod,
      if (state.error != null) 'error ${state.error}',
    ].join(', ');
    log.log(
      LogCategory.playback,
      'Bringup: ${state.phase.name}${detail.isEmpty ? '' : ' ($detail)'}',
      level: state.phase == PlaybackBringupPhase.failed
          ? LogLevel.warning
          : LogLevel.debug,
    );
  });
  final autoBitrate = AutoBitrateService(_getIt<MediaServerClientFactory>());
  manager
    ..autoBitrateProvider = autoBitrate.measuredBpsForActiveServer
    ..savedAutoBitrateProvider = autoBitrate.savedBpsForActiveServer;

  wireTrackMemory(
    manager,
    prefs,
    clientFor: _resolveClientForServerId,
    isDownloaded: (itemId) async =>
        await _getIt<OfflineStreamResolver>().resolve(itemId) != null,
  );

  manager.onSecondarySubtitleTrackSelected = (itemId, index, stream) async {
    final streams = manager.currentResolution?.mediaStreams
            .where((s) => s['Type'] == 'Subtitle')
            .toList() ??
        const <Map<String, dynamic>>[];
    await prefs.setItemSecondarySubtitleSelection(
      itemId,
      stream == null
          ? const {'off': true}
          : secondarySubtitleTrackSelection(streams, index),
    );
  };
  manager.secondarySubtitleTrackSelector = (itemId, streams) {
    if (itemId.isEmpty ||
        !prefs.get(UserPreferences.secondarySubtitlesEnabled)) {
      return null;
    }
    return restoreSecondarySubtitleTrack(
      prefs.getItemSecondarySubtitleSelection(itemId),
      streams,
      isCompatible: (stream) {
        final index = stream['Index'];
        return index is int &&
            index != manager.subtitleStreamIndex &&
            manager.canUseAsSecondarySubtitle(index);
      },
    );
  };

  manager.setBackend(initialBackend);
  manager.setBackendSelector((resolution, currentBackend) {
    if (PlatformDetection.isAppleTV) {
      // Music and audiobooks keep the native player whichever video player
      // is picked.
      final isAudio = resolution.mediaType.toLowerCase().contains('audio');
      if (isAudio || useNativeApplePlayer()) {
        if (currentBackend is NativeApplePlayerBackend) return currentBackend;
        return _getIt<NativeApplePlayerBackend>();
      }
      if (currentBackend is AetherBackend) return currentBackend;
      return _getIt<AetherBackend>();
    }

    if (PlatformDetection.isIOS || PlatformDetection.isMacOS) {
      // Music and audiobooks stay on the Flutter path, which owns the lock
      // screen and CarPlay on iOS.
      final isAudio = resolution.mediaType.toLowerCase().contains('audio');
      if (!isAudio && useNativeApplePlayer()) {
        if (currentBackend is NativeApplePlayerBackend) return currentBackend;
        return _getIt<NativeApplePlayerBackend>();
      }
      if (currentBackend is AetherBackend) return currentBackend;
      return _getIt<AetherBackend>();
    }

    if (PlatformDetection.isWeb) {
      final webHtmlBackend = htmlBackend;
      if (webHtmlBackend != null && _shouldUseHtmlVideoBackend(resolution)) {
        if (currentBackend is HtmlVideoBackend) {
          return currentBackend;
        }
        return webHtmlBackend;
      }

      if (currentBackend is MediaKitPlayerBackend) return currentBackend;
      return _getIt<MediaKitPlayerBackend>();
    }

    if (PlatformDetection.isAndroid) {
      final preferMedia3 =
          prefs.get(UserPreferences.playbackEnginePreference) ==
          PlaybackEnginePreference.media3;
      if (preferMedia3) {
        if (currentBackend is Media3PlayerBackend) return currentBackend;
        return _getIt<Media3PlayerBackend>();
      }
      if (currentBackend is MediaKitPlayerBackend) return currentBackend;
      return _getIt<MediaKitPlayerBackend>();
    }

    if (currentBackend is MediaKitPlayerBackend) return currentBackend;
    return _getIt<MediaKitPlayerBackend>();
  });
  manager.setTranscodeSelector(
    (resolution) => dolbyVisionTranscodeReason(resolution, prefs),
  );
  manager.setStartPositionAdjuster((_, startPosition) {
    final prefs = _getIt<UserPreferences>();
    final raw = prefs.get(UserPreferences.resumeSubtractDuration);
    final secs = int.tryParse(raw) ?? 0;
    if (secs <= 0) return startPosition;
    final rewind = Duration(seconds: secs);
    if (startPosition <= rewind) return Duration.zero;
    return startPosition - rewind;
  });
  manager.setDiagnosticLogger(
    (message) => _getIt<LogService>().log(LogCategory.playback, message),
  );
  manager.setPlaybackDecisionLogger((context) {
    final audioCapabilityProfile = prefs.detectedAudioCapabilities;

    final audioSpdifCodecs = context.backend is MediaKitPlayerBackend
        ? MediaKitPlayerBackend.passthroughCodecsFromSet(
            MediaKitPlayerBackend.passthroughCodecsFor(prefs),
            downmixToStereo: prefs.get(UserPreferences.downmixToStereo),
          )
        : const <String>[];

    PlaybackProfileDiagnostics.instance.logPlaybackDecision(
      context: context,
      audioCapabilityProfile: audioCapabilityProfile,
      deviceAudioCapabilities: PlatformDetection.hasAudioCapabilities
          ? PlatformDetection.audioCapabilitiesSnapshot
          : const <String, dynamic>{},
      audioSpdifCodecs: audioSpdifCodecs,
      // Preference state behind the channel math, so a report showing an
      // unexpected stereo cap is attributable without a settings screenshot.
      audioPreferenceContext: <String, dynamic>{
        'passthroughMode': prefs.get(UserPreferences.audioPassthroughMode).name,
        'passthroughCodecs': prefs
            .resolvedPassthroughCodecs()
            .map((codec) => codec.wireName)
            .toList(growable: false),
        'downmixToStereo': prefs.get(UserPreferences.downmixToStereo),
        'prefMaxAudioChannels': prefs.resolveMaxAudioChannels(),
        if (Media3PlayerBackend.ffmpegDecoderDiagnostics != null)
          'ffmpegDecoder': Media3PlayerBackend.ffmpegDecoderDiagnostics,
      },
    );
  });
  manager.setContentRefusal(
    queueFilter: (item) {
      if (item is! AggregatedItem) return false;
      if (!_getIt.isRegistered<BlockedContentGate>()) return false;
      return _getIt<BlockedContentGate>().isBlockedNow(item);
    },
    playRefusal: (item) async {
      if (item is! AggregatedItem) return false;
      if (!_getIt.isRegistered<BlockedContentGate>()) return false;
      return _getIt<BlockedContentGate>().isBlocked(item);
    },
  );

  manager.setExternalPlaybackDecider(ExternalPlayerPolicy.coversQueue);
  manager.setNextSeasonItemsProvider(nextSeasonItemsProvider);
  manager.setResolverConfigurator(_ensureResolverForItem);
  final audioArbiter = PlaybackArbiter();
  _getIt.registerSingleton<PlaybackArbiter>(audioArbiter);
  manager.setAudioArbiter(audioArbiter);
  wireTrackSelectors(manager, prefs);

  _getIt.registerSingleton<PlaybackManager>(manager);

  _getIt.registerLazySingleton<OfflineStreamResolver>(
    () => OfflineStreamResolver(_getIt<OfflineRepository>()),
  );
  _getIt.registerLazySingleton<OfflinePlaybackTracker>(
    () => OfflinePlaybackTracker(_getIt<OfflineRepository>()),
  );

  _getIt.registerLazySingleton<SyncPlayManager>(
    () => SyncPlayManager(_getIt<PlaybackManager>(), _getIt<UserPreferences>()),
  );
  _getIt.registerLazySingleton<SiloWatchPartyManager>(
    () => SiloWatchPartyManager(_getIt<PlaybackManager>()),
  );
  _getIt.registerLazySingleton<WatchPartyRoomsService>(
    () => WatchPartyRoomsService(
      _getIt<SiloWatchPartyManager>(),
      _getIt<UserPreferences>(),
      _getIt<SyncPlayManager>(),
    ),
  );

  _getIt.registerLazySingleton<AudiobookBookmarksService>(
    () => AudiobookBookmarksService(),
    dispose: (s) => s.dispose(),
  );
  _getIt.registerLazySingleton<AudiobookNotesService>(
    () => AudiobookNotesService(),
    dispose: (s) => s.dispose(),
  );
  _getIt.registerLazySingleton<AudiobookResumeService>(
    () => AudiobookResumeService(),
  );
  _getIt.registerLazySingleton<HeadlessSessionBootstrap>(
    () => HeadlessSessionBootstrap(),
  );
  _getIt.registerLazySingleton<LastPlaybackSessionStore>(
    () => LastPlaybackSessionStore(),
  );
  _getIt.registerLazySingleton<MediaBrowseService>(
    () => MediaBrowseService(
      _getIt<MediaServerClientFactory>(),
      _getIt<HeadlessSessionBootstrap>(),
      _getIt<AudiobookResumeService>(),
      _getIt<LastPlaybackSessionStore>(),
      _getIt<OfflineRepository>(),
    ),
  );
  _getIt.registerLazySingleton<SleepTimerController>(
    () => SleepTimerController(_getIt<PlaybackManager>()),
    dispose: (s) => s.dispose(),
  );
}

MediaServerClient? _currentActiveResolverClient;

void resetActiveStreamResolver() {
  _currentActiveResolverClient = null;
}

void setActiveStreamResolver(MediaServerClient client) {
  if (identical(client, _currentActiveResolverClient) &&
      _getIt.isRegistered<MediaStreamResolver>() &&
      _getIt.isRegistered<PlayerService>()) {
    return;
  }

  if (_getIt.isRegistered<MediaStreamResolver>()) {
    _getIt.unregister<MediaStreamResolver>();
  }
  if (_getIt.isRegistered<PlayerService>()) {
    _getIt.unregister<PlayerService>();
  }

  final (
    MediaStreamResolver serverResolver,
    PlayerService serverService,
  ) = switch (client.serverType) {
    ServerType.jellyfin => () {
      final p = JellyfinPlugin(client);
      return (p.createStreamResolver(), p.createPlaySessionService());
    }(),
    ServerType.emby => () {
      final p = EmbyPlugin(client);
      return (p.createStreamResolver(), p.createPlaySessionService());
    }(),
    ServerType.plex => (
      PlexMediaStreamResolver(client),
      PlexPlaySessionService(client),
    ),
    ServerType.silo => () {
      final p = siloPluginFor(client, environment: siloPlaybackEnvironment);
      return (p.createStreamResolver(), p.createPlaySessionService());
    }(),
  };

  // Local-first: completed downloads play from disk instead of streaming,
  // with progress mirrored to the downloads DB (and to the server when
  // reachable).
  final resolver = LocalFirstMediaStreamResolver(
    inner: serverResolver,
    offline: _getIt<OfflineStreamResolver>(),
    streamFromServer: () => _getIt<PlaybackManager>().streamsFromServer,
    restoreSubtitles: (itemId) async {
      if (_getIt.isRegistered<DownloadService>()) {
        await _getIt<DownloadService>().restoreMissingSubtitles(itemId);
      }
    },
  );
  final service = LocalAwarePlayerService(
    serverService,
    _getIt<OfflineRepository>(),
    canReachServer: () =>
        !_getIt.isRegistered<ConnectivityService>() ||
        _getIt<ConnectivityService>().canReachServer,
    onStopped: _onItemStopped,
  );

  _getIt.registerSingleton<MediaStreamResolver>(resolver);
  _getIt.registerSingleton<PlayerService>(service);

  final manager = _getIt<PlaybackManager>();
  manager.setResolver(resolver);
  manager.setPlayerService(service);

  _currentActiveResolverClient = client;
}

/// Smart downloads and the remove-watched rule react as soon as an item
/// stops, rather than waiting for the server's debounced user data event or
/// the next reconnect.
void _onItemStopped(
  dynamic item,
  StreamResolutionResult resolution,
  Duration position,
) {
  if (item is! AggregatedItem) return;
  if (item.type == 'Episode' && _getIt.isRegistered<AutoDownloadService>()) {
    _getIt<AutoDownloadService>().onEpisodeStopped(item.serverId);
  }
  if (removeWatchedTypes.contains(item.type) &&
      _getIt.isRegistered<RemoveWatchedService>()) {
    final removeWatched = _getIt<RemoveWatchedService>();
    if (resolution.isLocalMedia) {
      removeWatched.onDownloadStopped(item, position);
    }
    removeWatched.onItemStopped(item.id);
  }
  // Plex sends no user data events, and the other servers' event is lost when
  // the socket is down, so the new resume point and watched state are asked
  // for. Plex items don't name their server, so one without an id belongs to
  // the active client.
  if (!_getIt.isRegistered<MediaServerClientFactory>() ||
      !_getIt.isRegistered<MediaServerClient>()) {
    return;
  }
  final client = _getIt<MediaServerClientFactory>().clientForServerOrActive(
    item.serverId,
  );
  unawaited(
    userDataSync.refreshFromServer(client, [
      item.id,
      ?item.seasonId,
      ?item.seriesId,
    ]),
  );
}

Future<void> _ensureResolverForItem(dynamic item) async {
  if (item is! AggregatedItem) return;
  final factory = _getIt<MediaServerClientFactory>();
  final client = factory.getClientIfExists(item.serverId);
  if (client == null) return;
  setActiveStreamResolver(client);
}
