import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moonfin/data/services/app_update_download.dart';
import 'package:moonfin/data/services/app_update_service.dart';

// Plain tests only: initializing the widget binding would stub out HttpClient.
void main() {
  final bytes = List<int>.generate(256 * 1024, (i) => i % 251);
  final digest = sha256.convert(bytes).toString();

  late Directory cache;
  late HttpServer server;
  late int requests;
  late Future<void> Function(HttpRequest request) handle;

  Future<void> serveAll(HttpRequest request) async {
    request.response.contentLength = bytes.length;
    request.response.add(bytes);
    await request.response.close();
  }

  setUp(() async {
    cache = await Directory.systemTemp.createTemp('update_download_test');
    requests = 0;
    handle = serveAll;
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((request) {
      requests++;
      unawaited(handle(request).catchError((_) {}));
    });
  });

  tearDown(() async {
    await server.close(force: true);
    await cache.delete(recursive: true);
  });

  Uri url() => Uri.parse('http://127.0.0.1:${server.port}/Moonfin.apk');

  DesktopUpdateInfo info({String? hash, String version = 'v9.0.0'}) =>
      DesktopUpdateInfo(
        version: version,
        downloadUri: url(),
        releaseNotesUrl: 'https://example.invalid/notes',
        sha256: hash ?? digest,
      );

  List<String> files() => cache
      .listSync(recursive: true)
      .whereType<File>()
      .map((f) => f.path.substring(cache.path.length + 1))
      .toList();

  test('downloads, verifies and reports progress', () async {
    final progress = <double>[];
    final apk = await fetchUpdateApk(
      cacheDir: cache,
      update: info(),
      onProgress: progress.add,
    );

    expect(await apk.readAsBytes(), bytes);
    expect(files(), ['updates/moonfin-v9.0.0.apk']);
    expect(progress.last, 1.0);
    expect(progress, orderedEquals([...progress]..sort()));
  });

  test('reuses a verified copy and drops leftovers for a new one', () async {
    await fetchUpdateApk(cacheDir: cache, update: info());
    await fetchUpdateApk(cacheDir: cache, update: info());
    expect(requests, 1);

    await fetchUpdateApk(
      cacheDir: cache,
      update: info(version: 'v9.0.1'),
    );
    expect(requests, 2);
    expect(files(), ['updates/moonfin-v9.0.1.apk']);
  });

  test('deletes the file on a wrong digest', () async {
    await expectLater(
      fetchUpdateApk(
        cacheDir: cache,
        update: info(hash: '0' * 64),
      ),
      throwsA(isA<UpdateVerificationFailed>()),
    );
    expect(files(), isEmpty);
  });

  test('refuses a release without a hash', () async {
    final update = DesktopUpdateInfo(
      version: 'v9.0.0',
      downloadUri: url(),
      releaseNotesUrl: 'https://example.invalid/notes',
    );

    await expectLater(
      fetchUpdateApk(cacheDir: cache, update: update),
      throwsA(isA<UpdateVerificationFailed>()),
    );
    expect(requests, 0);
    expect(files(), isEmpty);
  });

  test('downloads without a hash when none is asked for', () async {
    final target = File('${cache.path}/installer.exe');
    await downloadUpdate(uri: url(), target: target);
    expect(await target.readAsBytes(), bytes);
  });

  Future<void> stallAfterFirstBytes(HttpRequest request) async {
    request.response.contentLength = bytes.length;
    request.response.bufferOutput = false;
    request.response.add(bytes.sublist(0, 1024));
    await request.response.flush();
  }

  test('a retry right after cancelling is left alone', () async {
    handle = stallAfterFirstBytes;
    final cancel = UpdateDownloadCancel();
    final started = Completer<void>();
    final first = expectLater(
      fetchUpdateApk(
        cacheDir: cache,
        update: info(),
        cancel: cancel,
        onProgress: (_) {
          if (!started.isCompleted) started.complete();
        },
      ),
      throwsA(isA<UpdateDownloadCancelled>()),
    );
    await started.future;

    handle = serveAll;
    cancel.cancel();
    final retry = await fetchUpdateApk(cacheDir: cache, update: info());
    await first;

    expect(await retry.readAsBytes(), bytes);
    expect(files(), ['updates/moonfin-v9.0.0.apk']);
  });

  const idle = Duration(milliseconds: 300);

  for (final (name, stall) in [('the response', false), ('more data', true)]) {
    test('gives up after waiting too long for $name', () async {
      handle = stall ? stallAfterFirstBytes : (_) async {};

      await expectLater(
        fetchUpdateApk(cacheDir: cache, update: info(), idleTimeout: idle),
        throwsA(isA<TimeoutException>()),
      );
      expect(files(), isEmpty);
    });
  }

  test('a slow download that keeps arriving is not cut off', () async {
    handle = (request) async {
      request.response.contentLength = bytes.length;
      request.response.bufferOutput = false;
      final step = bytes.length ~/ 8;
      for (var i = 0; i < bytes.length; i += step) {
        await Future<void>.delayed(const Duration(milliseconds: 30));
        request.response.add(bytes.sublist(i, i + step));
        await request.response.flush();
      }
      await request.response.close();
    };

    final apk = await fetchUpdateApk(
      cacheDir: cache,
      update: info(),
      idleTimeout: idle,
    );
    expect(await apk.length(), bytes.length);
  });

  test('deletes downloads that are not newer than the app', () async {
    final updates = await Directory('${cache.path}/updates').create();
    for (final version in ['v3.1.0', 'v3.2.0-pipihhh', 'v3.3.0-pipihhh']) {
      await File('${updates.path}/moonfin-$version.apk').create();
    }

    await deleteOutdatedUpdateApks(
      cacheDir: cache,
      currentVersion: '3.2.0-pipihhh',
    );

    expect(files(), ['updates/moonfin-v3.3.0-pipihhh.apk']);
  });

  test('cancelling a stalled download removes the partial file', () async {
    handle = stallAfterFirstBytes;
    final cancel = UpdateDownloadCancel();
    final started = Completer<void>();
    final result = fetchUpdateApk(
      cacheDir: cache,
      update: info(),
      cancel: cancel,
      onProgress: (_) {
        if (!started.isCompleted) started.complete();
      },
    );
    final expectation = expectLater(
      result,
      throwsA(isA<UpdateDownloadCancelled>()),
    );
    await started.future;
    cancel.cancel();
    await expectation;
    expect(files(), isEmpty);
  });

  test('cancelling before the server answers ends the download', () async {
    final received = Completer<void>();
    handle = (request) async => received.complete();
    final cancel = UpdateDownloadCancel();
    final expectation = expectLater(
      fetchUpdateApk(cacheDir: cache, update: info(), cancel: cancel),
      throwsA(isA<UpdateDownloadCancelled>()),
    );
    await received.future;
    cancel.cancel();
    await expectation;
    expect(files(), isEmpty);
  });

  test('a server that drops the connection leaves nothing behind', () async {
    handle = (request) async {
      final socket = await request.response.detachSocket(writeHeaders: false);
      socket.add(
        ascii.encode(
          'HTTP/1.1 200 OK\r\nContent-Length: ${bytes.length}\r\n\r\n',
        ),
      );
      socket.add(bytes.sublist(0, 1024));
      await socket.flush();
      socket.destroy();
    };

    await expectLater(
      fetchUpdateApk(cacheDir: cache, update: info()),
      throwsA(isA<HttpException>()),
    );
    expect(files(), isEmpty);
  });

  test('an error status fails the download', () async {
    handle = (request) async {
      request.response.statusCode = HttpStatus.notFound;
      await request.response.close();
    };

    await expectLater(
      fetchUpdateApk(cacheDir: cache, update: info()),
      throwsA(isA<HttpException>()),
    );
    expect(files(), isEmpty);
  });

  test('reads the hash from a GitHub asset digest', () {
    expect(AppUpdateService.sha256FromDigest('sha256:AB12'), 'ab12');
    expect(AppUpdateService.sha256FromDigest('sha512:ab12'), isNull);
    expect(AppUpdateService.sha256FromDigest(null), isNull);
  });
}
