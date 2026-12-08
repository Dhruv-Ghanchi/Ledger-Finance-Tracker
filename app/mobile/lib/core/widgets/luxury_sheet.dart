import 'dart:ui';
import 'package:flutter/material.dart';
import 'package:flutter/physics.dart';
import '../utils/motion.dart';

/// A reusable glassmorphic bottom sheet container with standard margins,
/// blurring, background colors, and the top drag handle.
///
/// Pass [hasUnsavedChanges] on form sheets: a scrim tap, system back or a
/// drag-down then asks before discarding a half-filled form. The header's close
/// button and a successful save use Navigator.pop, which skips this check on
/// purpose.
///
/// Flutter's own drag-to-close calls Navigator.pop and bypasses PopScope, so
/// guarded sheets handle the drag themselves ([_DragToDismiss]) and close via
/// Navigator.maybePop, which runs the PopScope check.
class LuxuryBottomSheet extends StatelessWidget {
  final Widget child;
  final double? height;
  final bool Function()? hasUnsavedChanges;
  final Color? accentEdgeColor;

  const LuxuryBottomSheet({
    super.key,
    required this.child,
    this.height,
    this.hasUnsavedChanges,
    this.accentEdgeColor,
  });

  @override
  Widget build(BuildContext context) {
    final isDirty = hasUnsavedChanges;
    final sheet = _buildSheet(context);
    if (isDirty == null) return sheet;
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, result) async {
        if (didPop) return;
        final navigator = Navigator.of(context);
        if (!isDirty() || await confirmDiscardChanges(context)) {
          navigator.pop(result);
        }
      },
      child: _DragToDismiss(child: sheet),
    );
  }

  Widget _buildSheet(BuildContext context) {
    final reduced = AppMotion.reduced(context);
    final edgeColor = accentEdgeColor;

    final content = Container(
      height: height,
      constraints: BoxConstraints(
        maxHeight: MediaQuery.of(context).size.height * 0.85,
      ),
      padding: EdgeInsets.only(
        bottom: MediaQuery.of(context).viewInsets.bottom,
      ),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: reduced ? 1.0 : 0.92),
        borderRadius: const BorderRadius.vertical(top: Radius.circular(32)),
        border: Border.all(color: Colors.white.withValues(alpha: 0.6), width: 1),
        boxShadow: AppDepth.e3,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (edgeColor != null)
            AnimatedContainer(
              duration: reduced ? Duration.zero : AppMotion.base,
              height: 3,
              margin: const EdgeInsets.symmetric(horizontal: 48),
              decoration: BoxDecoration(
                color: edgeColor,
                borderRadius: BorderRadius.circular(999),
              ),
            ),
          Flexible(
            child: SingleChildScrollView(
              padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    padding: const EdgeInsets.only(bottom: 12),
                    decoration: const BoxDecoration(
                      border: Border(
                        bottom: BorderSide(color: Color(0x0A0F0F10), width: 1),
                      ),
                    ),
                    child: Center(
                      child: Container(
                        width: 48,
                        height: 4,
                        decoration: BoxDecoration(
                          color: const Color(0xFFE2E2E5),
                          borderRadius: BorderRadius.circular(999),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(height: 16),
                  child,
                ],
              ),
            ),
          ),
        ],
      ),
    );

    if (reduced) return content;

    return ClipRRect(
      borderRadius: const BorderRadius.vertical(top: Radius.circular(32)),
      child: BackdropFilter(
        filter: ImageFilter.blur(sigmaX: 8, sigmaY: 8),
        child: content,
      ),
    );
  }
}

/// Follows a downward drag and, past a threshold, asks the route to close via
/// maybePop (so PopScope can confirm). Wins the gesture arena over the modal
/// sheet's own drag detector because it sits deeper in the tree.
class _DragToDismiss extends StatefulWidget {
  final Widget child;
  const _DragToDismiss({required this.child});

  @override
  State<_DragToDismiss> createState() => _DragToDismissState();
}

class _DragToDismissState extends State<_DragToDismiss>
    with SingleTickerProviderStateMixin {
  late final AnimationController _offsetCtrl;

  @override
  void initState() {
    super.initState();
    _offsetCtrl = AnimationController.unbounded(vsync: this, value: 0);
  }

  @override
  void dispose() {
    _offsetCtrl.dispose();
    super.dispose();
  }

  void _snapBack([double velocity = 0]) {
    if (AppMotion.reduced(context)) {
      _offsetCtrl.value = 0;
      return;
    }
    final sim = SpringSimulation(
      AppMotion.sheetSpring,
      _offsetCtrl.value,
      0,
      velocity,
    );
    _offsetCtrl.animateWith(sim);
  }

  void _onEnd(DragEndDetails details) {
    final height = context.size?.height ?? 1;
    final velocity = details.primaryVelocity ?? 0;
    final shouldClose = velocity > 700 || _offsetCtrl.value > height * 0.3;
    _snapBack();
    if (shouldClose) Navigator.of(context).maybePop();
  }

  /// When the form scrolls (e.g. the keyboard is open), the inner scroll view
  /// wins the drag. Pulling down past its top then arrives as overscroll, which
  /// we turn into the same sheet drag.
  bool _onScroll(ScrollNotification n) {
    if (n.metrics.axis != Axis.vertical) return false;
    if (n is OverscrollNotification && n.dragDetails != null && n.overscroll < 0) {
      _offsetCtrl.stop();
      _offsetCtrl.value = (_offsetCtrl.value - n.overscroll).clamp(0.0, double.infinity);
    } else if (n is ScrollEndNotification && _offsetCtrl.value > 0) {
      _onEnd(n.dragDetails ?? DragEndDetails(primaryVelocity: 0));
    }
    return false;
  }

  @override
  Widget build(BuildContext context) {
    return NotificationListener<ScrollNotification>(
      onNotification: _onScroll,
      child: _gesture(),
    );
  }

  Widget _gesture() {
    return GestureDetector(
      key: const Key('sheet-drag-guard'),
      behavior: HitTestBehavior.translucent,
      onVerticalDragStart: (_) => _offsetCtrl.stop(),
      onVerticalDragUpdate: (d) {
        _offsetCtrl.value = (_offsetCtrl.value + d.delta.dy).clamp(0.0, double.infinity);
      },
      onVerticalDragEnd: _onEnd,
      onVerticalDragCancel: () => _snapBack(),
      child: AnimatedBuilder(
        animation: _offsetCtrl,
        builder: (context, child) => Transform.translate(
          offset: Offset(0, _offsetCtrl.value),
          child: child,
        ),
        child: widget.child,
      ),
    );
  }
}

/// A standard header for LuxuryBottomSheets featuring a Title, Subtitle, and Close button.
class LuxurySheetHeader extends StatelessWidget {
  final String title;
  final String subtitle;
  final Widget? icon;

  const LuxurySheetHeader({
    super.key,
    required this.title,
    required this.subtitle,
    this.icon,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.only(bottom: 14),
      decoration: const BoxDecoration(
        border: Border(
          bottom: BorderSide(color: Color(0x0D0F0F10), width: 1),
        ),
      ),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Expanded(
            child: Row(
              children: [
                if (icon != null) ...[icon!, const SizedBox(width: 12)],
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        title,
                        style: const TextStyle(
                          fontSize: 22,
                          fontWeight: FontWeight.bold,
                          color: Color(0xFF121316),
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        subtitle,
                        style: const TextStyle(
                          fontSize: 12,
                          color: Color(0xFF64646A),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          SizedBox(
            width: 48,
            height: 48,
            child: IconButton(
              tooltip: 'Close',
              onPressed: () {
                AppHaptics.tap(context);
                Navigator.maybePop(context);
              },
              style: IconButton.styleFrom(
                backgroundColor: const Color(0xFFF4F4F5),
                fixedSize: const Size(36, 36),
                minimumSize: const Size(36, 36),
                tapTargetSize: MaterialTapTargetSize.padded,
              ),
              icon: const Icon(Icons.close, size: 18, color: Color(0xFF64646A)),
            ),
          ),
        ],
      ),
    );
  }
}

/// Asks whether to throw away a half-filled form. True means discard.
Future<bool> confirmDiscardChanges(BuildContext context) async {
  final discard = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: const Text('Discard changes?'),
      content: const Text('What you have entered will be lost.'),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(ctx, false),
          child: const Text('Keep editing'),
        ),
        TextButton(
          onPressed: () => Navigator.pop(ctx, true),
          child: const Text('Discard'),
        ),
      ],
    ),
  );
  return discard ?? false;
}
