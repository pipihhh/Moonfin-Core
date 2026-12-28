import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:jellyfin_preference/jellyfin_preference.dart';
import 'package:moonfin/data/services/app_update_service.dart';
import 'package:moonfin/preference/user_preferences.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';

// Plain tests only: initializing the widget binding would stub out HttpClient.
void main() {
  test('a failed check does not start the cooldown', () async {
    SharedPreferences.setMockInitialValues({});
    PackageInfo.setMockInitialValues(
      appName: 'Moonfin',
      packageName: 'org.moonfin.test',
      version: '1.0.0',
      buildNumber: '1',
      buildSignature: '',
    );
    var online = false;
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    server.listen((request) async {
      if (!online) {
        request.response.statusCode = HttpStatus.serviceUnavailable;
      } else {
        request.response.write(
          jsonEncode({'tag_name': 'v2.0.0', 'assets': <Object>[]}),
        );
      }
      await request.response.close();
    });
    final store = PreferenceStore();
    await store.init();
    final service = AppUpdateService(
      store,
      UserPreferences(store),
      latestReleaseUri: Uri.parse('http://127.0.0.1:${server.port}/latest'),
      supportsInAppUpdates: true,
    );

    expect(await service.checkForUpdateIfDue(), isNull);
    online = true;
    expect((await service.checkForUpdateIfDue())?.version, 'v2.0.0');
    // The answered check did start it.
    expect(await service.checkForUpdateIfDue(), isNull);
  });
}
