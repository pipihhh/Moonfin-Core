import 'package:flutter_test/flutter_test.dart';
import 'package:moonfin/util/library_route.dart';

void main() {
  test('libraryRoute opens each library by its collection type', () {
    expect(
      libraryRoute('lib-books', 'books', 'Books'),
      '/books/lib-books?collectionType=books',
    );
    expect(libraryRoute('lib-music', 'music', 'Music'), '/music/lib-music');
    expect(libraryRoute('lib-tv', 'livetv', 'Live TV'), '/live-tv/guide');
    expect(
      libraryRoute('lib-movies', 'movies', 'Movies'),
      startsWith('/library/lib-movies'),
    );
    expect(
      libraryRoute('lib-mixed', null, 'Games'),
      startsWith('/library/lib-mixed'),
    );
  });
}
