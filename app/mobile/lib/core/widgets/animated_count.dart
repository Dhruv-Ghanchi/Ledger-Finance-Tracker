import 'package:flutter/material.dart';
import '../utils/app_fonts.dart';
import '../utils/formatters.dart';
import '../utils/motion.dart';

/// Rolling INR currency counter rendered in JetBrains Mono tabular figures.
/// Animates from the previous value to [value] and settles immediately when
/// animations are disabled (`MediaQuery.disableAnimationsOf(context)`).
class AnimatedCount extends StatefulWidget {
  final num value;
  final bool compact;
  final bool sign;
  final TextStyle? style;
  final String? obscuredText;
  final Duration duration;

  const AnimatedCount({
    super.key,
    required this.value,
    this.compact = false,
    this.sign = false,
    this.style,
    this.obscuredText,
    this.duration = AppMotion.count,
  });

  @override
  State<AnimatedCount> createState() => _AnimatedCountState();
}

class _AnimatedCountState extends State<AnimatedCount> {
  late double _previous;

  @override
  void initState() {
    super.initState();
    _previous = widget.value.toDouble();
  }

  @override
  void didUpdateWidget(covariant AnimatedCount oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.value != widget.value) {
      _previous = oldWidget.value.toDouble();
    }
  }

  @override
  Widget build(BuildContext context) {
    final target = widget.value.toDouble();
    final reduced = AppMotion.reduced(context);
    final baseStyle = (widget.style ?? const TextStyle()).copyWith(
      fontFamily: AppFonts.mono,
      fontFeatures: const [FontFeature.tabularFigures()],
    );

    if (widget.obscuredText != null) {
      return Text(widget.obscuredText!, style: baseStyle, maxLines: 1);
    }

    if (reduced) {
      return Text(
        formatINR(target, compact: widget.compact, sign: widget.sign),
        style: baseStyle,
        maxLines: 1,
      );
    }

    return TweenAnimationBuilder<double>(
      tween: Tween<double>(begin: _previous, end: target),
      duration: widget.duration,
      curve: AppMotion.easeOut,
      builder: (context, animatedValue, _) {
        return Text(
          formatINR(animatedValue, compact: widget.compact, sign: widget.sign),
          style: baseStyle,
          maxLines: 1,
        );
      },
    );
  }
}

/// Fluid animated circular progress ring drawn with a [CustomPainter] arc.
class LedgerProgressRing extends StatefulWidget {
  final double progress;
  final double size;
  final double strokeWidth;
  final Color color;
  final Color? trackColor;
  final Widget? center;

  const LedgerProgressRing({
    super.key,
    required this.progress,
    this.size = 40,
    this.strokeWidth = 3.5,
    required this.color,
    this.trackColor,
    this.center,
  });

  @override
  State<LedgerProgressRing> createState() => _LedgerProgressRingState();
}

class _LedgerProgressRingState extends State<LedgerProgressRing> {
  late double _previous;

  @override
  void initState() {
    super.initState();
    _previous = widget.progress.clamp(0.0, 1.0);
  }

  @override
  void didUpdateWidget(covariant LedgerProgressRing oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.progress != widget.progress) {
      _previous = oldWidget.progress.clamp(0.0, 1.0);
    }
  }

  @override
  Widget build(BuildContext context) {
    final target = widget.progress.clamp(0.0, 1.0);
    final reduced = AppMotion.reduced(context);
    final track = widget.trackColor ?? const Color(0xFFE4E4E7);

    return RepaintBoundary(
      child: SizedBox(
        width: widget.size,
        height: widget.size,
        child: TweenAnimationBuilder<double>(
          tween: Tween<double>(begin: _previous, end: target),
          duration: reduced ? Duration.zero : AppMotion.slow,
          curve: AppMotion.easeOut,
          builder: (context, value, child) {
            return CustomPaint(
              painter: _ProgressRingPainter(
                progress: value,
                strokeWidth: widget.strokeWidth,
                color: widget.color,
                trackColor: track,
              ),
              child: child,
            );
          },
          child: widget.center != null ? Center(child: widget.center) : null,
        ),
      ),
    );
  }
}

class _ProgressRingPainter extends CustomPainter {
  final double progress;
  final double strokeWidth;
  final Color color;
  final Color trackColor;

  _ProgressRingPainter({
    required this.progress,
    required this.strokeWidth,
    required this.color,
    required this.trackColor,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final radius = (size.shortestSide - strokeWidth) / 2;

    final trackPaint = Paint()
      ..color = trackColor
      ..strokeWidth = strokeWidth
      ..style = PaintingStyle.stroke;

    final arcPaint = Paint()
      ..color = color
      ..strokeWidth = strokeWidth
      ..strokeCap = StrokeCap.round
      ..style = PaintingStyle.stroke;

    canvas.drawCircle(center, radius, trackPaint);
    if (progress > 0) {
      const startAngle = -1.5707963267948966; // -pi / 2
      final sweepAngle = 6.283185307179586 * progress; // 2 * pi * progress
      canvas.drawArc(
        Rect.fromCircle(center: center, radius: radius),
        startAngle,
        sweepAngle,
        false,
        arcPaint,
      );
    }
  }

  @override
  bool shouldRepaint(covariant _ProgressRingPainter oldDelegate) {
    return oldDelegate.progress != progress ||
        oldDelegate.color != color ||
        oldDelegate.trackColor != trackColor ||
        oldDelegate.strokeWidth != strokeWidth;
  }
}
