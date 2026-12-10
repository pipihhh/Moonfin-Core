import 'package:flutter_test/flutter_test.dart';
import 'package:moonfin/data/services/app_update_service.dart';

void main() {
  group('AppUpdateService.isStoreInstaller', () {
    test('recognizes the stores that redistribute the sideload APK', () {
      expect(AppUpdateService.isStoreInstaller('com.android.vending'), isTrue);
      expect(AppUpdateService.isStoreInstaller('com.amazon.venezia'), isTrue);
      expect(
        AppUpdateService.isStoreInstaller('com.sec.android.app.samsungapps'),
        isTrue,
      );
      expect(AppUpdateService.isStoreInstaller('org.fdroid.fdroid'), isTrue);
      expect(AppUpdateService.isStoreInstaller('org.fdroid.basic'), isTrue);
      expect(AppUpdateService.isStoreInstaller('com.looker.droidify'), isTrue);
      expect(
        AppUpdateService.isStoreInstaller('com.machiav3lli.fdroid'),
        isTrue,
      );
    });

    test('matches case-insensitively and ignores surrounding whitespace', () {
      expect(AppUpdateService.isStoreInstaller(' Com.Amazon.Venezia '), isTrue);
    });

    test('sideload installers do not count as stores', () {
      expect(AppUpdateService.isStoreInstaller(null), isFalse);
      expect(AppUpdateService.isStoreInstaller(''), isFalse);
      expect(
        AppUpdateService.isStoreInstaller('com.android.packageinstaller'),
        isFalse,
      );
      expect(
        AppUpdateService.isStoreInstaller(
          'com.google.android.packageinstaller',
        ),
        isFalse,
      );
      expect(AppUpdateService.isStoreInstaller('com.android.shell'), isFalse);
    });
  });

  group('AppUpdateService.isNewerVersion', () {
    test('compares semver core versions with custom identifiers', () {
      expect(
        AppUpdateService.isNewerVersion('v3.1.3-pipihhh', '3.1.2-pipihhh'),
        isTrue,
      );
      expect(
        AppUpdateService.isNewerVersion('3.1.2-pipihhh', '3.1.2-pipihhh'),
        isFalse,
      );
      expect(
        AppUpdateService.isNewerVersion('3.1.1-pipihhh', '3.1.2-pipihhh'),
        isFalse,
      );
    });

    test('compares custom suffix revisions when core version matches', () {
      expect(
        AppUpdateService.isNewerVersion('3.1.2-pipihhh.1', '3.1.2-pipihhh'),
        isTrue,
      );
      expect(
        AppUpdateService.isNewerVersion('3.1.2-pipihhh.2', '3.1.2-pipihhh.1'),
        isTrue,
      );
      expect(
        AppUpdateService.isNewerVersion('3.1.2-pipihhh.1', '3.1.2-pipihhh.2'),
        isFalse,
      );
    });
  });
}
