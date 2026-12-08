import 'dart:math' as math;
import 'package:flutter/material.dart';
import '../utils/motion.dart';

enum SkeletonVariant { list, cards, home, analytics }

enum EmptyIllustrationType { entries, ious, analytics, search }

/// Configurable skeleton loading view driven by a single shimmer [AnimationController].
/// Falls back to a static placeholder when animations are disabled.
class LoadingView extends StatefulWidget {
  final SkeletonVariant variant;
  final int itemCount;

  const LoadingView({
    super.key,
    this.variant = SkeletonVariant.list,
    this.itemCount = 6,
  });

  @override
  State<LoadingView> createState() => _LoadingViewState();
}

class _LoadingViewState extends State<LoadingView>
    with SingleTickerProviderStateMixin {
  late final AnimationController _shimmerCtrl;

  @override
  void initState() {
    super.initState();
    _shimmerCtrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1400),
    )..repeat();
  }

  @override
  void dispose() {
    _shimmerCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final reduced = AppMotion.reduced(context);
    if (reduced && _shimmerCtrl.isAnimating) {
      _shimmerCtrl.stop();
    } else if (!reduced && !_shimmerCtrl.isAnimating) {
      _shimmerCtrl.repeat();
    }

    final content = switch (widget.variant) {
      SkeletonVariant.home => _buildHomeSkeleton(),
      SkeletonVariant.analytics => _buildAnalyticsSkeleton(),
      SkeletonVariant.cards => _buildCardsSkeleton(widget.itemCount),
      SkeletonVariant.list => _buildListSkeleton(widget.itemCount),
    };

    if (reduced) {
      return Semantics(
        label: 'Loading',
        child: content,
      );
    }

    return Semantics(
      label: 'Loading',
      child: AnimatedBuilder(
        animation: _shimmerCtrl,
        builder: (context, child) {
          final slide = (_shimmerCtrl.value * 2) - 0.5;
          return ShaderMask(
            blendMode: BlendMode.srcATop,
            shaderCallback: (bounds) {
              return LinearGradient(
                begin: Alignment(slide - 0.5, 0),
                end: Alignment(slide + 0.5, 0),
                colors: const [
                  Color(0xFFE4E4E7),
                  Color(0xFFF4F4F5),
                  Color(0xFFE4E4E7),
                ],
                stops: const [0.1, 0.5, 0.9],
              ).createShader(bounds);
            },
            child: child,
          );
        },
        child: content,
      ),
    );
  }

  Widget _box(double width, double height, {double radius = 8}) {
    return Container(
      width: width,
      height: height,
      decoration: BoxDecoration(
        color: const Color(0xFFE4E4E7),
        borderRadius: BorderRadius.circular(radius),
      ),
    );
  }

  Widget _buildListSkeleton(int count) {
    return ListView.builder(
      physics: const NeverScrollableScrollPhysics(),
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 16),
      itemCount: count,
      itemBuilder: (_, _) => Padding(
        padding: const EdgeInsets.only(bottom: 16),
        child: Row(
          children: [
            _box(40, 40, radius: 999),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  _box(130, 14),
                  const SizedBox(height: 6),
                  _box(88, 10),
                ],
              ),
            ),
            const SizedBox(width: 12),
            _box(68, 16),
          ],
        ),
      ),
    );
  }

  Widget _buildCardsSkeleton(int count) {
    return ListView.builder(
      physics: const NeverScrollableScrollPhysics(),
      padding: const EdgeInsets.all(16),
      itemCount: count,
      itemBuilder: (_, _) => Container(
        margin: const EdgeInsets.only(bottom: 12),
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: const Color(0xFFE2E2E5)),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Row(
                  children: [
                    _box(32, 32, radius: 999),
                    const SizedBox(width: 12),
                    _box(110, 14),
                  ],
                ),
                _box(72, 16),
              ],
            ),
            const SizedBox(height: 12),
            _box(140, 10),
          ],
        ),
      ),
    );
  }

  Widget _buildHomeSkeleton() {
    return SingleChildScrollView(
      physics: const NeverScrollableScrollPhysics(),
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _box(double.infinity, 152, radius: 24),
          const SizedBox(height: 24),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              _box(140, 18),
              _box(64, 18),
            ],
          ),
          const SizedBox(height: 16),
          _box(double.infinity, 72, radius: 16),
          const SizedBox(height: 24),
          _box(160, 18),
          const SizedBox(height: 12),
          for (var i = 0; i < 4; i++)
            Padding(
              padding: const EdgeInsets.only(bottom: 14),
              child: Row(
                children: [
                  _box(40, 40, radius: 999),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        _box(120, 14),
                        const SizedBox(height: 6),
                        _box(80, 10),
                      ],
                    ),
                  ),
                  _box(64, 14),
                ],
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildAnalyticsSkeleton() {
    return SingleChildScrollView(
      physics: const NeverScrollableScrollPhysics(),
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            height: 108,
            child: Row(
              children: [
                Expanded(child: _box(double.infinity, 104, radius: 16)),
                const SizedBox(width: 12),
                Expanded(child: _box(double.infinity, 104, radius: 16)),
              ],
            ),
          ),
          const SizedBox(height: 24),
          _box(double.infinity, 250, radius: 20),
          const SizedBox(height: 20),
          _box(double.infinity, 220, radius: 20),
        ],
      ),
    );
  }
}

/// Unified error view with a friendly message and retry action using theme greys.
class ErrorView extends StatelessWidget {
  final String message;
  final VoidCallback? onRetry;

  const ErrorView({super.key, this.message = 'Something went wrong', this.onRetry});

  String _shorten(String msg) {
    if (msg.length <= 140) return msg;
    return '${msg.substring(0, 137)}...';
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              Icons.cloud_off_outlined,
              size: 40,
              color: theme.colorScheme.onSurfaceVariant.withValues(alpha: 0.6),
            ),
            const SizedBox(height: 12),
            Text(
              'Could not load data',
              style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 6),
            Text(
              _shorten(message),
              textAlign: TextAlign.center,
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
            if (onRetry != null) ...[
              const SizedBox(height: 16),
              OutlinedButton.icon(
                onPressed: onRetry,
                icon: const Icon(Icons.refresh, size: 18),
                label: const Text('Retry'),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// Unified empty state with monochrome line-art illustration, title, prompt, and primary action.
class EmptyView extends StatefulWidget {
  final IconData icon;
  final EmptyIllustrationType? illustration;
  final Color accentColor;
  final String title;
  final String? subtitle;
  final Widget? action;

  const EmptyView({
    super.key,
    this.icon = Icons.inbox_outlined,
    this.illustration,
    this.accentColor = const Color(0xFF0F52BA),
    required this.title,
    this.subtitle,
    this.action,
  });

  @override
  State<EmptyView> createState() => _EmptyViewState();
}

class _EmptyViewState extends State<EmptyView>
    with SingleTickerProviderStateMixin {
  late final AnimationController _floatCtrl;

  @override
  void initState() {
    super.initState();
    _floatCtrl = AnimationController(
      vsync: this,
      duration: const Duration(seconds: 4),
    )..repeat(reverse: true);
  }

  @override
  void dispose() {
    _floatCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final reduced = AppMotion.reduced(context);
    if (reduced && _floatCtrl.isAnimating) {
      _floatCtrl.stop();
    } else if (!reduced && !_floatCtrl.isAnimating) {
      _floatCtrl.repeat(reverse: true);
    }

    final art = widget.illustration != null
        ? CustomPaint(
            size: const Size(76, 56),
            painter: _EmptyIllustrationPainter(
              type: widget.illustration!,
              baseColor: theme.colorScheme.onSurface.withValues(alpha: 0.2),
              accentColor: widget.accentColor,
            ),
          )
        : Icon(
            widget.icon,
            size: 36,
            color: theme.colorScheme.onSurfaceVariant.withValues(alpha: 0.6),
          );

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(28),
      margin: const EdgeInsets.symmetric(horizontal: 16),
      decoration: BoxDecoration(
        border: Border.all(color: theme.dividerColor, style: BorderStyle.solid),
        borderRadius: BorderRadius.circular(16),
        color: theme.cardColor.withValues(alpha: 0.7),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (reduced)
            art
          else
            AnimatedBuilder(
              animation: _floatCtrl,
              builder: (context, child) {
                final dy = math.sin(_floatCtrl.value * math.pi) * -4.0;
                return Transform.translate(offset: Offset(0, dy), child: child);
              },
              child: art,
            ),
          const SizedBox(height: 14),
          Text(
            widget.title,
            textAlign: TextAlign.center,
            style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w600),
          ),
          if (widget.subtitle != null) ...[
            const SizedBox(height: 6),
            Text(
              widget.subtitle!,
              textAlign: TextAlign.center,
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
          ],
          if (widget.action != null) ...[
            const SizedBox(height: 16),
            widget.action!,
          ],
        ],
      ),
    );
  }
}

class _EmptyIllustrationPainter extends CustomPainter {
  final EmptyIllustrationType type;
  final Color baseColor;
  final Color accentColor;

  _EmptyIllustrationPainter({
    required this.type,
    required this.baseColor,
    required this.accentColor,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final basePaint = Paint()
      ..color = baseColor
      ..strokeWidth = 2
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round
      ..style = PaintingStyle.stroke;

    final accentPaint = Paint()
      ..color = accentColor
      ..strokeWidth = 2.2
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round
      ..style = PaintingStyle.stroke;

    switch (type) {
      case EmptyIllustrationType.ious:
        canvas.drawRRect(
          RRect.fromRectAndRadius(const Rect.fromLTWH(8, 14, 24, 30), const Radius.circular(4)),
          basePaint,
        );
        canvas.drawRRect(
          RRect.fromRectAndRadius(const Rect.fromLTWH(44, 12, 24, 30), const Radius.circular(4)),
          basePaint,
        );
        canvas.drawLine(const Offset(28, 26), const Offset(48, 26), accentPaint);
        canvas.drawLine(const Offset(43, 21), const Offset(48, 26), accentPaint);
        canvas.drawLine(const Offset(43, 31), const Offset(48, 26), accentPaint);
      case EmptyIllustrationType.analytics:
        canvas.drawLine(const Offset(10, 46), const Offset(66, 46), basePaint);
        canvas.drawRRect(
          RRect.fromRectAndRadius(const Rect.fromLTWH(16, 30, 10, 16), const Radius.circular(2)),
          basePaint,
        );
        canvas.drawRRect(
          RRect.fromRectAndRadius(const Rect.fromLTWH(33, 18, 10, 28), const Radius.circular(2)),
          accentPaint,
        );
        canvas.drawRRect(
          RRect.fromRectAndRadius(const Rect.fromLTWH(50, 24, 10, 22), const Radius.circular(2)),
          basePaint,
        );
      case EmptyIllustrationType.search:
        canvas.drawCircle(const Offset(34, 25), 14, basePaint);
        canvas.drawLine(const Offset(44, 35), const Offset(56, 47), accentPaint);
        canvas.drawLine(const Offset(29, 25), const Offset(39, 25), basePaint);
      case EmptyIllustrationType.entries:
        canvas.drawRRect(
          RRect.fromRectAndRadius(const Rect.fromLTWH(20, 8, 36, 40), const Radius.circular(5)),
          basePaint,
        );
        canvas.drawLine(const Offset(28, 20), const Offset(48, 20), accentPaint);
        canvas.drawLine(const Offset(28, 29), const Offset(44, 29), basePaint);
        canvas.drawLine(const Offset(28, 37), const Offset(40, 37), basePaint);
    }
  }

  @override
  bool shouldRepaint(covariant _EmptyIllustrationPainter oldDelegate) =>
      oldDelegate.type != type ||
      oldDelegate.baseColor != baseColor ||
      oldDelegate.accentColor != accentColor;
}

/// Wraps a non-scrolling state view (empty/error) so pull-to-refresh still works.
class RefreshableStateView extends StatelessWidget {
  final Future<void> Function() onRefresh;
  final Widget child;

  const RefreshableStateView({super.key, required this.onRefresh, required this.child});

  @override
  Widget build(BuildContext context) {
    return RefreshIndicator(
      onRefresh: onRefresh,
      child: LayoutBuilder(
        builder: (context, constraints) => SingleChildScrollView(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: const EdgeInsets.only(top: 24, bottom: 160),
          child: ConstrainedBox(
            constraints: BoxConstraints(minHeight: constraints.maxHeight > 184 ? constraints.maxHeight - 184 : 0),
            child: Align(alignment: Alignment.topCenter, child: child),
          ),
        ),
      ),
    );
  }
}
