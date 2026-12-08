import 'dart:async';

import 'package:flutter/material.dart';
import '../network/api_client.dart';

// Messages are drawn in the root navigator's overlay, not the page Scaffold:
// a Scaffold snackbar renders *under* modal bottom sheets, so validation and
// API errors raised inside a sheet were invisible. Top placement also keeps
// them clear of the on-screen keyboard.
OverlayEntry? _current;
Timer? _timer;

void _showToast(BuildContext context, String message, Color? color) {
  if (!context.mounted) return;
  final overlay = Navigator.maybeOf(context, rootNavigator: true)?.overlay;
  if (overlay == null) {
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(
      SnackBar(content: Text(message), backgroundColor: color, behavior: SnackBarBehavior.floating),
    );
    return;
  }
  _timer?.cancel();
  _current?.remove();
  final entry = OverlayEntry(
    builder: (ctx) => Positioned(
      left: 16,
      right: 16,
      top: MediaQuery.of(ctx).padding.top + 12,
      child: Material(
        color: color ?? const Color(0xFF323232),
        elevation: 6,
        borderRadius: BorderRadius.circular(12),
        child: InkWell(
          borderRadius: BorderRadius.circular(12),
          onTap: _dismiss,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
            child: Text(message, style: const TextStyle(color: Colors.white, fontSize: 14)),
          ),
        ),
      ),
    ),
  );
  _current = entry;
  overlay.insert(entry);
  _timer = Timer(const Duration(seconds: 3), _dismiss);
}

void _dismiss() {
  _timer?.cancel();
  _timer = null;
  _current?.remove();
  _current = null;
}

/// Shows a standardized error message, extracting the text from a DioException.
void showApiErrorSnackbar(BuildContext context, dynamic error, {String fallback = 'An error occurred'}) {
  _showToast(context, apiErrorMessage(error, fallback: fallback), Colors.red.shade800);
}

/// Shows a standardized success message.
void showSuccessSnackbar(BuildContext context, String message) {
  _showToast(context, message, const Color(0xFF10B981));
}

/// Shows a standardized information message.
void showInfoSnackbar(BuildContext context, String message) {
  _showToast(context, message, null);
}
