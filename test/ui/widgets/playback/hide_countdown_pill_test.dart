import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moonfin/ui/widgets/playback/hide_countdown_pill.dart';

void main() {
  late ValueNotifier<HideCountdown?> countdown;
  var builds = 0;

  setUp(() {
    countdown = ValueNotifier(null);
    builds = 0;
  });
  tearDown(() => countdown.dispose());

  final pill = find.descendant(
    of: find.byType(HideCountdownPill),
    matching: find.byType(CustomPaint),
  );

  Future<void> pump(WidgetTester tester, {bool active = true}) =>
      tester.pumpWidget(
        Center(
          child: Builder(
            builder: (_) {
              builds++;
              return HideCountdownPill(countdown: countdown, active: active);
            },
          ),
        ),
      );

  /// The width painted, checked to sit in the middle.
  void expectWidth(double width) {
    expect(
      pill,
      paints..something((method, arguments) {
        if (method != #drawRRect) return false;
        final rect = arguments.first as RRect;
        expect(rect.width, closeTo(width, 1));
        expect(rect.center.dx, closeTo(HideCountdownPill.size.width / 2, 0.01));
        return true;
      }),
    );
  }

  testWidgets('shrinks evenly to nothing over the run', (tester) async {
    await pump(tester);
    expect(pill, findsNothing);

    countdown.value = HideCountdown(const Duration(seconds: 4));
    await tester.pump();
    expect(tester.getSize(pill), HideCountdownPill.size);
    expectWidth(120);
    await tester.pump(const Duration(seconds: 1));
    expectWidth(90);
    await tester.pump(const Duration(seconds: 2));
    expectWidth(30);
    await tester.pump(const Duration(seconds: 1));
    expectWidth(0);
    await tester.pump(const Duration(milliseconds: 1));
    expect(tester.hasRunningAnimations, isFalse);
    expect(builds, 1, reason: 'nothing around the pill rebuilds');
  });

  testWidgets('a new run starts from full', (tester) async {
    await pump(tester);
    countdown.value = HideCountdown(const Duration(seconds: 4));
    await tester.pump();
    await tester.pump(const Duration(seconds: 3));
    expectWidth(30);

    countdown.value = HideCountdown(const Duration(seconds: 2));
    await tester.pump();
    expectWidth(120);
    await tester.pump(const Duration(seconds: 1));
    expectWidth(60);

    countdown.value = null;
    await tester.pump();
    expect(pill, findsNothing);
    expect(tester.hasRunningAnimations, isFalse);
  });

  testWidgets('put aside partway, it comes back to the time left', (
    tester,
  ) async {
    await pump(tester);
    countdown.value = HideCountdown(const Duration(seconds: 4));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));

    await pump(tester, active: false);
    expect(pill, findsNothing);
    expect(tester.hasRunningAnimations, isFalse);
    await tester.pump(const Duration(seconds: 1));

    await pump(tester);
    expectWidth(60);
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expectWidth(30);
    await tester.pump(const Duration(seconds: 1));
  });

  testWidgets('keeps time with the system animations turned off', (
    tester,
  ) async {
    tester.platformDispatcher.accessibilityFeaturesTestValue =
        const FakeAccessibilityFeatures(disableAnimations: true);
    addTearDown(
      tester.platformDispatcher.clearAccessibilityFeaturesTestValue,
    );
    await pump(tester);
    countdown.value = HideCountdown(const Duration(seconds: 4));
    await tester.pump();
    await tester.pump(const Duration(seconds: 2));
    expectWidth(60);
    await tester.pump(const Duration(seconds: 2));
  });
}
