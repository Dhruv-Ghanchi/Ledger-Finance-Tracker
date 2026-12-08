import 'package:flutter/material.dart';

/// A reusable glassmorphic bottom sheet container with standard margins,
/// blurring, background colors, and the top drag handle.
///
/// Pass [hasUnsavedChanges] on form sheets: a scrim tap or system back then
/// asks before discarding a half-filled form. The header's close button and a
/// successful save use Navigator.pop, which skips this check on purpose.
class LuxuryBottomSheet extends StatelessWidget {
  final Widget child;
  final double? height;
  final bool Function()? hasUnsavedChanges;

  const LuxuryBottomSheet({
    super.key,
    required this.child,
    this.height,
    this.hasUnsavedChanges,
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
      child: sheet,
    );
  }

  Widget _buildSheet(BuildContext context) {
    return Container(
      height: height,
      constraints: BoxConstraints(
        maxHeight: MediaQuery.of(context).size.height * 0.8,
      ),
      padding: EdgeInsets.only(
        bottom: MediaQuery.of(context).viewInsets.bottom,
      ),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(32)),
        border: Border.all(color: const Color(0x0F000000), width: 1),
      ),
      child: SingleChildScrollView(
        padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            Center(
              child: Container(
                width: 48,
                height: 4,
                decoration: BoxDecoration(
                  color: const Color(0xFFE2E2E5),
                  borderRadius: BorderRadius.circular(999),
                ),
              ),
            ),
            const SizedBox(height: 24),
            child,
          ],
        ),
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
    return Row(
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
        Semantics(
          button: true,
          label: 'Close',
          child: InkWell(
            onTap: () => Navigator.pop(context),
            child: Container(
              padding: const EdgeInsets.all(8),
              decoration: const BoxDecoration(
                color: Color(0xFFF4F4F5),
                shape: BoxShape.circle,
              ),
              child: const Icon(
                Icons.close,
                size: 18,
                color: Color(0xFF64646A),
              ),
            ),
          ),
        ),
      ],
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
