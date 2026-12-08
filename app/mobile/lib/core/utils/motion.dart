import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

/// Shared motion durations, curves, and spring physics for Ledger mobile.
class AppMotion {
  AppMotion._();

  static const Duration fast = Duration(milliseconds: 120);
  static const Duration base = Duration(milliseconds: 200);
  static const Duration slow = Duration(milliseconds: 320);
  static const Duration count = Duration(milliseconds: 450);

  static const Curve easeOut = Curves.easeOutCubic;
  static const Curve pop = Curves.easeOutBack;

  static const SpringDescription snappySpring = SpringDescription(
    mass: 1,
    stiffness: 500,
    damping: 30,
  );

  static const SpringDescription gentleSpring = SpringDescription(
    mass: 1,
    stiffness: 260,
    damping: 26,
  );

  static const SpringDescription sheetSpring = SpringDescription(
    mass: 1,
    stiffness: 320,
    damping: 34,
  );

  static bool reduced(BuildContext context) =>
      MediaQuery.disableAnimationsOf(context);
}

/// Tactile haptic feedback helpers that honour disabled animations.
class AppHaptics {
  AppHaptics._();

  static void tap(BuildContext context) {
    if (AppMotion.reduced(context)) return;
    HapticFeedback.selectionClick();
  }

  static void confirm(BuildContext context) {
    if (AppMotion.reduced(context)) return;
    HapticFeedback.lightImpact();
  }

  static void success(BuildContext context) {
    if (AppMotion.reduced(context)) return;
    HapticFeedback.mediumImpact();
  }

  static void destructive(BuildContext context) {
    if (AppMotion.reduced(context)) return;
    HapticFeedback.heavyImpact();
  }
}

/// Depth and elevation shadows derived from the existing foreground/scope hues.
class AppDepth {
  AppDepth._();

  static const Color _ink = Color(0xFF0F0F10);

  static const List<BoxShadow> e0 = [];

  static final List<BoxShadow> e1 = [
    BoxShadow(
      color: _ink.withValues(alpha: 0.04),
      blurRadius: 4,
      offset: const Offset(0, 1),
    ),
    BoxShadow(
      color: _ink.withValues(alpha: 0.05),
      blurRadius: 12,
      offset: const Offset(0, 4),
    ),
  ];

  static final List<BoxShadow> e2 = [
    BoxShadow(
      color: _ink.withValues(alpha: 0.05),
      blurRadius: 6,
      offset: const Offset(0, 2),
    ),
    BoxShadow(
      color: _ink.withValues(alpha: 0.08),
      blurRadius: 24,
      offset: const Offset(0, 10),
    ),
  ];

  static final List<BoxShadow> e3 = [
    BoxShadow(
      color: _ink.withValues(alpha: 0.06),
      blurRadius: 10,
      offset: const Offset(0, 4),
    ),
    BoxShadow(
      color: _ink.withValues(alpha: 0.10),
      blurRadius: 40,
      offset: const Offset(0, 20),
    ),
  ];

  static BoxShadow glow(
    Color hue, {
    double opacity = 0.16,
    double blurRadius = 32,
    Offset offset = const Offset(0, 10),
  }) {
    return BoxShadow(
      color: hue.withValues(alpha: opacity),
      blurRadius: blurRadius,
      offset: offset,
    );
  }

  static BoxDecoration glass({
    double radius = 24,
    Color? borderColor,
    List<BoxShadow>? shadows,
  }) {
    return BoxDecoration(
      color: Colors.white.withValues(alpha: 0.72),
      borderRadius: BorderRadius.circular(radius),
      border: Border.all(
        color: borderColor ?? Colors.white.withValues(alpha: 0.6),
        width: 1,
      ),
      boxShadow: shadows ?? e2,
    );
  }
}
