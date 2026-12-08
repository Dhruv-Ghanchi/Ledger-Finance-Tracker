import 'dart:async';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/providers/auth_provider.dart';
import '../../core/utils/snackbar_utils.dart';

/// Shown instead of the app until an email/password account confirms its
/// address. Google sign-ins never see this. The router moves on by itself
/// once [AuthState.needsEmailVerification] turns false.
class VerifyEmailScreen extends ConsumerStatefulWidget {
  const VerifyEmailScreen({super.key});

  @override
  ConsumerState<VerifyEmailScreen> createState() => _VerifyEmailScreenState();
}

class _VerifyEmailScreenState extends ConsumerState<VerifyEmailScreen>
    with WidgetsBindingObserver {
  static const _cooldownSeconds = 60;
  bool _checking = false;
  int _cooldown = 0;
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _timer?.cancel();
    super.dispose();
  }

  // Coming back from the mail app: pick up the verification silently.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      ref.read(authProvider.notifier).reloadUser().catchError((_) => null);
    }
  }

  void _startCooldown() {
    _timer?.cancel();
    setState(() => _cooldown = _cooldownSeconds);
    _timer = Timer.periodic(const Duration(seconds: 1), (t) {
      if (!mounted) return t.cancel();
      setState(() => _cooldown--);
      if (_cooldown <= 0) t.cancel();
    });
  }

  Future<void> _resend() async {
    try {
      await FirebaseAuth.instance.currentUser?.sendEmailVerification();
      if (mounted) showSuccessSnackbar(context, 'Verification email sent. Check your inbox and spam folder.');
    } catch (_) {
      if (mounted) showErrorSnackbar(context, 'Could not send the email. Try again in a minute.');
    }
    if (mounted) _startCooldown();
  }

  Future<void> _check() async {
    setState(() => _checking = true);
    try {
      final user = await ref.read(authProvider.notifier).reloadUser();
      if (!mounted) return;
      if (user?.emailVerified == true) {
        showSuccessSnackbar(context, 'Email verified. Welcome to Ledger!');
      } else {
        showInfoSnackbar(context, 'Not verified yet. Open the link in the email we sent, then try again.');
      }
    } catch (_) {
      if (mounted) showErrorSnackbar(context, 'Could not check right now. Check your connection and try again.');
    } finally {
      if (mounted) setState(() => _checking = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final email = ref.watch(authProvider.select((s) => s.firebaseUser?.email)) ?? '';
    return Scaffold(
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 32),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 420),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  ExcludeSemantics(
                    child: Icon(Icons.mark_email_read_outlined, size: 56, color: theme.colorScheme.primary),
                  ),
                  const SizedBox(height: 20),
                  Semantics(
                    header: true,
                    child: Text('Verify your email',
                        textAlign: TextAlign.center,
                        style: theme.textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w600)),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    'We sent a link to $email. Open it to confirm this address is yours, then come back here.',
                    textAlign: TextAlign.center,
                    style: theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.onSurfaceVariant),
                  ),
                  const SizedBox(height: 32),
                  FilledButton(
                    key: const Key('verify-check'),
                    onPressed: _checking ? null : _check,
                    child: _checking
                        ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                        : const Text("I've verified my email"),
                  ),
                  const SizedBox(height: 12),
                  OutlinedButton(
                    key: const Key('verify-resend'),
                    onPressed: _cooldown > 0 ? null : _resend,
                    child: Text(_cooldown > 0 ? 'Resend email (${_cooldown}s)' : 'Resend email'),
                  ),
                  const SizedBox(height: 4),
                  TextButton(
                    key: const Key('verify-logout'),
                    onPressed: () => ref.read(authProvider.notifier).logout(),
                    child: const Text('Use a different account'),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
