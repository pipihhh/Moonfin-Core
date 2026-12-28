import 'package:flutter/material.dart';

import '../data/models/aggregated_library.dart';
import '../ui/navigation/destinations.dart';

/// The route a library tile should open, for every entry point: home tiles, the
/// sidebar, the top toolbar and the mobile bottom nav.
String libraryRoute(
  String id,
  String? collectionType,
  String name, {
  String? serverId,
}) {
  switch ((collectionType ?? '').toLowerCase()) {
    case 'music':
      return Destinations.musicLibrary(id);
    case 'books':
    case 'audiobooks':
      return Destinations.bookLibrary(
        id,
        collectionType: (collectionType ?? '').toLowerCase(),
      );
    case 'livetv':
      return Destinations.liveTvGuide;
    default:
      return Destinations.library(id, serverId: serverId);
  }
}

/// The icon for a library's type, shared by Library Order and the nav buttons.
IconData libraryIcon(AggregatedLibrary library) =>
    libraryTypeIcon(library.collectionType);

IconData libraryTypeIcon(String collectionType) {
  return switch (collectionType.toLowerCase()) {
    'movies' => Icons.movie_rounded,
    'tvshows' => Icons.tv_rounded,
    'music' => Icons.music_note_rounded,
    'books' || 'audiobooks' => Icons.menu_book_rounded,
    'livetv' => Icons.live_tv_rounded,
    'homevideos' || 'photos' => Icons.photo_library_rounded,
    'boxsets' => Icons.collections_bookmark_rounded,
    'playlists' => Icons.playlist_play_rounded,
    _ => Icons.video_library_rounded,
  };
}
