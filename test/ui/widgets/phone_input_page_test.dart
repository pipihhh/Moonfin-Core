import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moonfin/l10n/app_localizations.dart';
import 'package:moonfin/ui/widgets/phone_input_page.dart';
import 'package:moonfin/util/lan_address.dart';
import 'package:qr_flutter/qr_flutter.dart';

void main() {
  testWidgets('shows a code while its page is served, and stops serving when '
      'it goes away', (tester) async {
    final l10n = lookupAppLocalizations(const Locale('en'));
    final sockets = <ServerSocket>[];

    await tester.runAsync(() async {
      // The page needs an address a phone could reach, which a machine off the
      // network doesn't have.
      if ((await lanUrls(1, '/')).isEmpty) {
        markTestSkipped('no private network address on this machine');
        return;
      }
      await IOOverrides.runZoned(
        () => tester.pumpWidget(
          MaterialApp(
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: Scaffold(
              body: PhoneInputPage(text: '', onText: (_) {}, onSubmit: () {}),
            ),
          ),
        ),
        serverSocketBind:
            (address, port, {backlog = 0, v6Only = false, shared = false}) =>
                Zone.root.run(() async {
                  final socket = await ServerSocket.bind(
                    address,
                    port,
                    backlog: backlog,
                    v6Only: v6Only,
                    shared: shared,
                  );
                  sockets.add(socket);
                  return socket;
                }),
      );
      for (
        var i = 0;
        i < 100 && find.byType(QrImageView).evaluate().isEmpty;
        i++
      ) {
        await Future<void>.delayed(const Duration(milliseconds: 50));
        await tester.pump();
      }

      expect(find.byType(QrImageView), findsOneWidget);
      expect(find.text(l10n.phoneInputTitle), findsOneWidget);
      expect(find.text(l10n.phoneInputHint), findsOneWidget);
      final port = sockets.single.port;
      (await Socket.connect('127.0.0.1', port)).destroy();

      await tester.pumpWidget(const SizedBox());

      await expectLater(
        Socket.connect('127.0.0.1', port),
        throwsA(isA<SocketException>()),
      );
    });
  });
}
