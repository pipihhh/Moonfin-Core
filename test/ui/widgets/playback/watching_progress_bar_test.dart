import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moonfin/ui/widgets/playback/watching_progress_bar.dart';

void main() {
  late StreamController<Duration> positions;
  late StreamController<Duration> durations;
  double? progress;

  setUp(() {
    positions = StreamController.broadcast();
    durations = StreamController.broadcast();
    progress = null;
  });
  tearDown(() {
    positions.close();
    durations.close();
  });

  final bar = find.descendant(
    of: find.byType(WatchingProgressBar),
    matching: find.byType(CustomPaint),
  );

  Future<void> pump(WidgetTester tester, {bool visible = true}) async {
    tester.view.physicalSize = const Size(960, 540);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        home: Stack(
          children: [
            Positioned(
              left: 0,
              right: 0,
              bottom: 0,
              child: WatchingProgressBar(
                progress: () => progress,
                positionStream: positions.stream,
                durationStream: durations.stream,
                visible: visible,
              ),
            ),
          ],
        ),
      ),
    );
  }

  testWidgets('lies along the bottom edge and draws the played share', (
    tester,
  ) async {
    await pump(tester);
    expect(bar, paintsNothing, reason: 'the length is not known yet');

    progress = 0.25;
    durations.add(Duration.zero);
    await tester.pump();
    expect(tester.getRect(bar), const Rect.fromLTRB(0, 537, 960, 540));
    expect(
      bar,
      paints
        ..rect(rect: const Rect.fromLTRB(240, 0, 960, 3))
        ..rect(rect: const Rect.fromLTRB(0, 0, 240, 3)),
    );

    progress = 0.5;
    positions.add(Duration.zero);
    await tester.pump();
    expect(
      bar,
      paints
        ..rect(rect: const Rect.fromLTRB(480, 0, 960, 3))
        ..rect(rect: const Rect.fromLTRB(0, 0, 480, 3)),
    );
  });

  testWidgets('position ticks rebuild nothing, and repaint only once the bar '
      'grows by a pixel', (tester) async {
    progress = 0.5;
    await pump(tester);
    await tester.pumpAndSettle();
    final rebuilt = <Type>[];
    debugOnRebuildDirtyWidget = (e, _) => rebuilt.add(e.widget.runtimeType);
    try {
      progress = 0.5 + 0.2 / 960;
      positions.add(Duration.zero);
      await tester.idle();
      expect(tester.renderObject(bar).debugNeedsPaint, isFalse);

      progress = 0.5 + 1 / 960;
      positions.add(Duration.zero);
      await tester.idle();
      expect(tester.renderObject(bar).debugNeedsPaint, isTrue);
      await tester.pump();
    } finally {
      debugOnRebuildDirtyWidget = null;
    }
    expect(rebuilt, isEmpty);
    expect(
      tester.renderObject(bar).isRepaintBoundary ||
          tester.renderObject(bar).parent is RenderRepaintBoundary,
      isTrue,
    );
  });

  testWidgets('takes no touch and says nothing to a screen reader', (
    tester,
  ) async {
    progress = 0.5;
    await pump(tester);
    expect(bar.hitTestable(), findsNothing);
    expect(
      find.descendant(
        of: find.byType(WatchingProgressBar),
        matching: find.byType(ExcludeSemantics),
      ),
      findsOneWidget,
    );
  });

  testWidgets('fades out when hidden', (tester) async {
    progress = 0.5;
    await pump(tester);
    await pump(tester, visible: false);
    await tester.pumpAndSettle();
    expect(
      tester
          .widget<FadeTransition>(
            find.descendant(
              of: find.byType(WatchingProgressBar),
              matching: find.byType(FadeTransition),
            ),
          )
          .opacity
          .value,
      0,
    );
  });
}
