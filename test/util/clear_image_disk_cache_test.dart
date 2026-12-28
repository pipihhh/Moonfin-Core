import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter_cache_manager/flutter_cache_manager.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moonfin/util/image_cache_index.dart';
import 'package:moonfin/util/tv_image_cache_io.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:plugin_platform_interface/plugin_platform_interface.dart';

class _TempPathProvider extends PathProviderPlatform
    with MockPlatformInterfaceMixin {
  _TempPathProvider(this.root);

  final Directory root;

  @override
  Future<String?> getTemporaryPath() async => root.path;

  // Where the index before this one is looked for, which finds nothing.
  @override
  Future<String?> getApplicationSupportPath() async => root.path;

  @override
  Future<String?> getApplicationCachePath() async => root.path;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('clearing removes cached artwork and saves the emptied index', () async {
    final root = Directory.systemTemp.createTempSync('clear_image_cache_test_');
    final original = PathProviderPlatform.instance;
    PathProviderPlatform.instance = _TempPathProvider(root);
    addTearDown(() {
      PathProviderPlatform.instance = original;
      root.deleteSync(recursive: true);
    });
    await configureImageDiskCache();
    final manager =
        CachedNetworkImageProvider.defaultCacheManager as CacheManager;
    const url = 'http://127.0.0.1/poster.jpg';
    final cached = await manager.putFile(url, Uint8List.fromList([1, 2, 3]));

    final index = File(
      '${root.path}/${DefaultCacheManager.key}/'
      '${ImageCacheIndex.indexFileName}',
    );
    List<dynamic> savedRows() =>
        (jsonDecode(index.readAsStringSync()) as Map)['e'] as List;
    // The row is on disk before the clear, as after any pause of the app.
    await flushImageCacheIndex();
    expect(savedRows(), hasLength(1));
    expect(cached.existsSync(), isTrue);

    await clearImageDiskCache();

    expect(cached.existsSync(), isFalse);
    expect(await manager.getFileFromCache(url), isNull);
    // Saved by the clear itself, not left to the timed flush.
    expect(savedRows(), isEmpty);
  });
}
