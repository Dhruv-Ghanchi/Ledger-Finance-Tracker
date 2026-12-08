import 'dart:async';

import 'package:flutter/material.dart';
import '../network/api_client.dart';

// Messages are drawn in the root navigator's overlay, not the page Scaffold:
// a Scaffold snackbar renders *under* modal bottom sheets, so validation and
// API errors raised inside a sheet were invisible. Top placement also keeps
// them clear of the on-screen keyboard.
OverlayEntry? _current;
Timer? _timer;
VoidCallback? _pendingTimeout;

void _showToast(
  BuildContext context,
  String message,
  Color? color, {
  String? actionLabel,
  VoidCallback? onAction,
  VoidCallback? onTimeout,
  Duration duration = const Duration(seconds: 3),
}) {
  if (!context.mounted) return;
  final overlay = Navigator.maybeOf(context, rootNavigator: true)?.overlay;
  if (overlay == null) {
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(
      SnackBar(
        content: Text(message),
        backgroundColor: color,
        behavior: SnackBarBehavior.floating,
        action: (actionLabel != null && onAction != null)
            ? SnackBarAction(label: actionLabel, onPressed: onAction)
            : null,
      ),
    );
    return;
  }
  // Flush any prior pending timeout before replacing the active toast.
  _pendingTimeout?.call();
  _pendingTimeout = null;
  _timer?.cancel();
  _current?.remove();

  _pendingTimeout = onTimeout;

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
          onTap: () => _dismiss(runTimeout: true),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    message,
                    style: const TextStyle(color: Colors.white, fontSize: 14),
                  ),
                ),
                if (actionLabel != null && onAction != null)
                  TextButton(
                    onPressed: () {
                      _pendingTimeout = null;
                      _dismiss(runTimeout: false);
                      onAction();
                    },
                    style: TextButton.styleFrom(
                      foregroundColor: const Color(0xFFF59E0B),
                      padding: const EdgeInsets.symmetric(horizontal: 12),
                      minimumSize: const Size(48, 36),
                    ),
                    child: Text(
                      actionLabel,
                      style: const TextStyle(fontWeight: FontWeight.bold),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    ),
  );
  _current = entry;
  overlay.insert(entry);
  _timer = Timer(duration, () => _dismiss(runTimeout: true));
}

void _dismiss({bool runTimeout = false}) {
  _timer?.cancel();
  _timer = null;
  _current?.remove();
  _current = null;
  if (runTimeout) {
    final cb = _pendingTimeout;
    _pendingTimeout = null;
    cb?.call();
  } else {
    _pendingTimeout = null;
  }
}

/// Cancels any active toast timer cleanly (useful during dispose/tests).
void dismissToastOverlay({bool flushPending = false}) {
  _dismiss(runTimeout: flushPending);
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

/// Shows a plain error message (already user-friendly text).
void showErrorSnackbar(BuildContext context, String message) {
  _showToast(context, message, Colors.red.shade800);
}

/// Shows a toast with an Undo button. Calls [onTimeout] when it expires without undo.
void showUndoSnackbar(
  BuildContext context,
  String message, {
  required VoidCallback onUndo,
  VoidCallback? onTimeout,
  Duration duration = const Duration(seconds: 4),
}) {
  _showToast(
    context,
    message,
    const Color(0xFF18181B),
    actionLabel: 'Undo',
    onAction: onUndo,
    onTimeout: onTimeout,
    duration: duration,
  );
}
