import 'package:flutter/material.dart';
import 'package:flutter/physics.dart';
import '../utils/motion.dart';

/// A generic, reusable pill-shaped segmented control with a sliding thumb.
class LuxurySegmentedToggle<T> extends StatelessWidget {
  final T value;
  final List<LuxurySegmentItem<T>> items;
  final ValueChanged<T> onChanged;

  const LuxurySegmentedToggle({
    super.key,
    required this.value,
    required this.items,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) {
    final reduced = AppMotion.reduced(context);
    final selectedIndex = items.indexWhere((item) => item.value == value);
    final safeIndex = selectedIndex < 0 ? 0 : selectedIndex;
    final count = items.isEmpty ? 1 : items.length;
    final alignX = count <= 1 ? 0.0 : -1.0 + (2.0 * safeIndex / (count - 1));

    return Container(
      height: 48,
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(
        color: const Color(0xFFF4F4F5),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Stack(
        children: [
          if (items.isNotEmpty)
            AnimatedAlign(
              alignment: Alignment(alignX, 0),
              duration: reduced ? Duration.zero : AppMotion.base,
              curve: AppMotion.easeOut,
              child: FractionallySizedBox(
                widthFactor: 1 / count,
                heightFactor: 1,
                child: Container(
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(8),
                    boxShadow: AppDepth.e1,
                  ),
                ),
              ),
            ),
          Row(
            children: items.map((item) {
              final selected = value == item.value;
              return Expanded(
                child: Semantics(
                  button: true,
                  selected: selected,
                  inMutuallyExclusiveGroup: true,
                  child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: () {
                    if (!selected) {
                      AppHaptics.tap(context);
                      onChanged(item.value);
                    }
                  },
                  child: Center(
                    child: AnimatedDefaultTextStyle(
                      duration: reduced ? Duration.zero : AppMotion.fast,
                      style: TextStyle(
                        fontWeight: FontWeight.bold,
                        fontSize: 14,
                        color: selected
                            ? (item.selectedColor ?? const Color(0xFF121316))
                            : const Color(0xFF64646A),
                      ),
                      // Large font scales shrink the label instead of wrapping/clipping.
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 6),
                        child: FittedBox(
                          fit: BoxFit.scaleDown,
                          child: Text(item.label, maxLines: 1, softWrap: false),
                        ),
                      ),
                    ),
                  ),
                ),
                ),
              );
            }).toList(),
          ),
        ],
      ),
    );
  }
}

class LuxurySegmentItem<T> {
  final T value;
  final String label;
  final Color? selectedColor;

  LuxurySegmentItem({
    required this.value,
    required this.label,
    this.selectedColor,
  });
}

/// A tactile button with 0.97 press scale, spring release, haptics, and
/// animated busy / success morphing.
class LuxuryPrimaryButton extends StatefulWidget {
  final VoidCallback? onPressed;
  final bool isBusy;
  final bool isSuccess;
  final String text;
  final Color? backgroundColor;

  const LuxuryPrimaryButton({
    super.key,
    required this.onPressed,
    this.isBusy = false,
    this.isSuccess = false,
    required this.text,
    this.backgroundColor,
  });

  @override
  State<LuxuryPrimaryButton> createState() => _LuxuryPrimaryButtonState();
}

class _LuxuryPrimaryButtonState extends State<LuxuryPrimaryButton>
    with SingleTickerProviderStateMixin {
  late final AnimationController _scaleCtrl;

  @override
  void initState() {
    super.initState();
    _scaleCtrl = AnimationController.unbounded(vsync: this, value: 1.0);
  }

  @override
  void dispose() {
    _scaleCtrl.dispose();
    super.dispose();
  }

  void _pressDown() {
    if (widget.isBusy || widget.onPressed == null || AppMotion.reduced(context)) {
      return;
    }
    _scaleCtrl.value = 0.97;
  }

  void _releaseSpring() {
    if (AppMotion.reduced(context)) {
      _scaleCtrl.value = 1.0;
      return;
    }
    final sim = SpringSimulation(
      AppMotion.snappySpring,
      _scaleCtrl.value,
      1.0,
      0,
    );
    _scaleCtrl.animateWith(sim);
  }

  @override
  Widget build(BuildContext context) {
    final reduced = AppMotion.reduced(context);
    final disabled = widget.isBusy || widget.onPressed == null;

    return Listener(
      onPointerDown: (_) => _pressDown(),
      onPointerUp: (_) => _releaseSpring(),
      onPointerCancel: (_) => _releaseSpring(),
      child: AnimatedBuilder(
        animation: _scaleCtrl,
        builder: (context, child) {
          return Transform.scale(
            scale: _scaleCtrl.value.clamp(0.92, 1.04),
            child: child,
          );
        },
        child: SizedBox(
          width: double.infinity,
          child: ElevatedButton(
            onPressed: disabled
                ? null
                : () {
                    AppHaptics.confirm(context);
                    widget.onPressed?.call();
                  },
            style: ElevatedButton.styleFrom(
              backgroundColor: widget.backgroundColor ?? const Color(0xFF121316),
              foregroundColor: Colors.white,
              padding: const EdgeInsets.symmetric(vertical: 16),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(12),
              ),
              elevation: 0,
            ),
            child: AnimatedSwitcher(
              duration: reduced ? Duration.zero : AppMotion.fast,
              child: widget.isBusy
                  ? const SizedBox(
                      key: ValueKey('busy'),
                      width: 20,
                      height: 20,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: Colors.white,
                      ),
                    )
                  : widget.isSuccess
                      ? const Icon(
                          Icons.check_rounded,
                          key: ValueKey('success'),
                          color: Colors.white,
                          size: 22,
                        )
                      : Text(
                          widget.text,
                          key: ValueKey('label_${widget.text}'),
                          style: const TextStyle(
                            fontWeight: FontWeight.bold,
                            fontSize: 16,
                          ),
                        ),
            ),
          ),
        ),
      ),
    );
  }
}
