import 'dart:async';

import 'package:flutter/material.dart';
import 'package:moonfin_design/moonfin_design.dart';

/// How far the video has got, as a thin line for the bottom edge of the
/// picture while the player's controls are hidden.
class WatchingProgressBar extends StatefulWidget {
  const WatchingProgressBar({
    super.key,
    required this.progress,
    this.positionStream,
    this.durationStream,
    this.visible = true,
  });

  /// The played share from 0 to 1, or null while the length isn't known.
  final double? Function() progress;

  /// Each event reads [progress] again.
  final Stream<Duration>? positionStream;
  final Stream<Duration>? durationStream;

  final bool visible;

  static const double height = 3;

  @override
  State<WatchingProgressBar> createState() => _WatchingProgressBarState();
}

class _WatchingProgressBarState extends State<WatchingProgressBar> {
  final _filled = ValueNotifier<double?>(null);
  StreamSubscription<Duration>? _positionSub;
  StreamSubscription<Duration>? _durationSub;

  @override
  void initState() {
    super.initState();
    _listen();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _update();
  }

  @override
  void didUpdateWidget(WatchingProgressBar old) {
    super.didUpdateWidget(old);
    if (old.positionStream != widget.positionStream ||
        old.durationStream != widget.durationStream) {
      _stopListening();
      _listen();
    }
    _update();
  }

  @override
  void dispose() {
    _stopListening();
    _filled.dispose();
    super.dispose();
  }

  void _listen() {
    _positionSub = widget.positionStream?.listen((_) => _update());
    _durationSub = widget.durationStream?.listen((_) => _update());
  }

  void _stopListening() {
    _positionSub?.cancel();
    _durationSub?.cancel();
  }

  void _update() {
    // Left alone while hidden, so the fade out keeps its last length.
    if (!mounted || !widget.visible) return;
    final progress = widget.progress();
    if (progress == null) {
      _filled.value = null;
      return;
    }
    // Rounded to whole screen pixels. Most position ticks move a film's bar by
    // less than one, and those don't repaint.
    final pixels =
        (MediaQuery.sizeOf(context).width *
                MediaQuery.devicePixelRatioOf(context))
            .ceil();
    if (pixels <= 0) return;
    _filled.value = (progress.clamp(0.0, 1.0) * pixels).round() / pixels;
  }

  @override
  Widget build(BuildContext context) {
    return IgnorePointer(
      child: ExcludeSemantics(
        child: AnimatedOpacity(
          duration: const Duration(milliseconds: 200),
          opacity: widget.visible ? 1 : 0,
          child: RepaintBoundary(
            child: CustomPaint(
              size: const Size(double.infinity, WatchingProgressBar.height),
              painter: _BarPainter(
                filled: _filled,
                color: AppColorScheme.rangeProgress.withValues(alpha: 0.7),
                track: Colors.white.withValues(alpha: 0.15),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _BarPainter extends CustomPainter {
  _BarPainter({required this.filled, required this.color, required this.track})
    : super(repaint: filled);

  final ValueNotifier<double?> filled;
  final Color color;
  final Color track;

  // From the left in every language, like the seek bar.
  @override
  void paint(Canvas canvas, Size size) {
    final share = filled.value;
    if (share == null) return;
    final played = size.width * share;
    canvas.drawRect(
      Rect.fromLTRB(played, 0, size.width, size.height),
      Paint()..color = track,
    );
    canvas.drawRect(
      Rect.fromLTRB(0, 0, played, size.height),
      Paint()..color = color,
    );
  }

  @override
  bool shouldRepaint(_BarPainter old) =>
      old.filled != filled || old.color != color || old.track != track;
}
