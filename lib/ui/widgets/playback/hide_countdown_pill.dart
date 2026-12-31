import 'package:clock/clock.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

/// One run of the timer that hides the player's controls.
class HideCountdown {
  HideCountdown(this.total) : _startedAt = clock.now();

  final Duration total;
  final DateTime _startedAt;

  Duration get left {
    final left = total - clock.now().difference(_startedAt);
    return left.isNegative ? Duration.zero : left;
  }
}

/// A short pill that shrinks toward its middle over the time the controls have
/// left. It only follows the timer, which the player owns.
class HideCountdownPill extends StatefulWidget {
  const HideCountdownPill({
    super.key,
    required this.countdown,
    required this.active,
  });

  /// The timer's current run, or null while it isn't running.
  final ValueListenable<HideCountdown?> countdown;

  /// False while the timer runs but won't hide anything, like when paused.
  final bool active;

  static const size = Size(120, 3);

  @override
  State<HideCountdownPill> createState() => _HideCountdownPillState();
}

class _HideCountdownPillState extends State<HideCountdownPill>
    with SingleTickerProviderStateMixin {
  // Kept at full length when the system turns animations off, or it would run
  // out long before the controls hide.
  late final AnimationController _fill = AnimationController(
    vsync: this,
    animationBehavior: AnimationBehavior.preserve,
  );
  bool _shown = false;

  @override
  void initState() {
    super.initState();
    widget.countdown.addListener(_onCountdown);
    _follow();
  }

  @override
  void didUpdateWidget(HideCountdownPill old) {
    super.didUpdateWidget(old);
    if (old.countdown != widget.countdown) {
      old.countdown.removeListener(_onCountdown);
      widget.countdown.addListener(_onCountdown);
      _follow();
    } else if (old.active != widget.active) {
      _follow();
    }
  }

  @override
  void dispose() {
    widget.countdown.removeListener(_onCountdown);
    _fill.dispose();
    super.dispose();
  }

  void _onCountdown() {
    final wasShown = _shown;
    _follow();
    if (_shown != wasShown) setState(() {});
  }

  void _follow() {
    final run = widget.active ? widget.countdown.value : null;
    final left = run?.left ?? Duration.zero;
    _shown = left > Duration.zero;
    if (!_shown) {
      _fill.stop();
      return;
    }
    // A dialog that closes partway through a run comes back to what's left.
    _fill.value = left.inMicroseconds / run!.total.inMicroseconds;
    _fill.animateTo(0, duration: left);
  }

  @override
  Widget build(BuildContext context) {
    if (!_shown) return const SizedBox.shrink();
    return IgnorePointer(
      child: RepaintBoundary(
        child: CustomPaint(
          size: HideCountdownPill.size,
          painter: _PillPainter(_fill),
        ),
      ),
    );
  }
}

class _PillPainter extends CustomPainter {
  _PillPainter(this.fill) : super(repaint: fill);

  final Animation<double> fill;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromCenter(
          center: size.center(Offset.zero),
          width: size.width * fill.value,
          height: size.height,
        ),
        Radius.circular(size.height / 2),
      ),
      Paint()..color = Colors.white.withValues(alpha: 0.6),
    );
  }

  @override
  bool shouldRepaint(_PillPainter old) => old.fill != fill;
}
