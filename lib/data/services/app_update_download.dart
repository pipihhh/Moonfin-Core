import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';

import 'app_update_service.dart';

/// How long a download may go without receiving anything. Slow is fine.
const updateIdleTimeout = Duration(seconds: 60);

/// The download was stopped by its [UpdateDownloadCancel].
class UpdateDownloadCancelled implements Exception {
  const UpdateDownloadCancelled();
}

/// The downloaded file doesn't match what the release declared.
class UpdateVerificationFailed implements Exception {
  const UpdateVerificationFailed();
}

/// Stops a running [downloadUpdate], even while it waits for the server.
class UpdateDownloadCancel {
  bool _cancelled = false;
  HttpClient? _client;

  bool get isCancelled => _cancelled;

  void cancel() {
    _cancelled = true;
    _client?.close(force: true);
  }
}

/// Streams [uri] into [target]. The bytes go to a `.part` file first, so
/// [target] only ever exists complete and, when [sha256Hex] is given, verified.
/// Fails once [idleTimeout] passes without any data, the response included.
Future<void> downloadUpdate({
  required Uri uri,
  required File target,
  String? sha256Hex,
  void Function(double progress)? onProgress,
  UpdateDownloadCancel? cancel,
  Duration idleTimeout = updateIdleTimeout,
}) async {
  // Unique, so a cancelled download still cleaning up can't touch a retry's.
  final part = File(
    '${target.path}.${DateTime.now().microsecondsSinceEpoch}.part',
  );
  final client = HttpClient()..connectionTimeout = const Duration(seconds: 15);
  cancel?._client = client;

  void throwIfCancelled() {
    if (cancel?.isCancelled ?? false) throw const UpdateDownloadCancelled();
  }

  try {
    throwIfCancelled();
    final request = await client.getUrl(uri);
    final response = await request.close().timeout(idleTimeout);
    if (response.statusCode != 200) {
      throw HttpException(
        'Server returned status code ${response.statusCode}',
        uri: uri,
      );
    }

    final total = response.contentLength;
    var downloaded = 0;
    Digest? digest;
    final hasher = sha256.startChunkedConversion(
      ChunkedConversionSink.withCallback((digests) => digest = digests.single),
    );
    final output = await part.open(mode: FileMode.write);
    try {
      // Awaiting each write holds the socket back when storage is slow, and
      // that pause doesn't count towards the idle timeout.
      await for (final chunk in response.timeout(idleTimeout)) {
        await output.writeFrom(chunk);
        hasher.add(chunk);
        downloaded += chunk.length;
        if (total > 0) onProgress?.call(downloaded / total);
      }
    } finally {
      await output.close();
    }
    hasher.close();
    throwIfCancelled();

    if (sha256Hex != null && digest.toString() != sha256Hex.toLowerCase()) {
      throw const UpdateVerificationFailed();
    }
    await part.rename(target.path);
  } catch (_) {
    try {
      await part.delete();
    } on FileSystemException {
      // Never created, or a retry has already cleared the directory.
    }
    throwIfCancelled();
    rethrow;
  } finally {
    client.close(force: true);
  }
}

// Must match res/xml/update_file_paths.xml.
Directory _apkDirectory(Directory cacheDir) =>
    Directory('${cacheDir.path}/updates');

/// The update's APK in [cacheDir]. A verified copy from an earlier attempt is
/// reused, since Android may restart the app when the install permission
/// changes. Anything else left over is deleted before downloading. A release
/// without a hash is refused.
Future<File> fetchUpdateApk({
  required Directory cacheDir,
  required DesktopUpdateInfo update,
  void Function(double progress)? onProgress,
  UpdateDownloadCancel? cancel,
  Duration idleTimeout = updateIdleTimeout,
}) async {
  final expected = update.sha256?.toLowerCase();
  if (expected == null) throw const UpdateVerificationFailed();

  final directory = _apkDirectory(cacheDir);
  final version = update.version.replaceAll(RegExp(r'[^0-9A-Za-z.+-]'), '_');
  final apk = File('${directory.path}/moonfin-$version.apk');

  if (await apk.exists() &&
      (await sha256.bind(apk.openRead()).first).toString() == expected) {
    return apk;
  }
  if (await directory.exists()) await directory.delete(recursive: true);
  await directory.create(recursive: true);

  await downloadUpdate(
    uri: update.downloadUri,
    target: apk,
    sha256Hex: expected,
    onProgress: onProgress,
    cancel: cancel,
    idleTimeout: idleTimeout,
  );
  return apk;
}

/// Deletes downloaded APKs that aren't newer than [currentVersion].
Future<void> deleteOutdatedUpdateApks({
  required Directory cacheDir,
  required String currentVersion,
}) async {
  final directory = _apkDirectory(cacheDir);
  if (!await directory.exists()) return;

  final name = RegExp(r'moonfin-(.+)\.apk$');
  await for (final entry in directory.list()) {
    final version = name.firstMatch(entry.path)?.group(1);
    if (version != null &&
        !AppUpdateService.isNewerVersion(version, currentVersion)) {
      await entry.delete();
    }
  }
}
