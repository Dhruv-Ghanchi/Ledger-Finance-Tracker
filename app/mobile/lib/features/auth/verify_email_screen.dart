import 'dart:async';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/providers/auth_provider.dart';
import '../../core/utils/snackbar_utils.dart';

/// Shown instead of the app until an email/password account confirms its
/// address. Google sign-ins never see this. Nothing to press: the screen
/// re-checks every few seconds (and on returning from the mail app), and the
/// router moves on by itself once [AuthState.needsEmailVerification] turns
/// false.
/// How often the verify screen re-checks (exposed for tests).
abstract final class VerifyEmailScreenPoll {
  static const interval = Duration(seconds: 3);
}

class VerifyEmailScreen extends ConsumerStatefulWidget {
  const VerifyEmailScreen({super.key});

  @override
  ConsumerState<VerifyEmailScreen> createState() => _VerifyEmailScreenState();
}

class _VerifyEmailScreenState extends ConsumerState<VerifyEmailScreen>
    with WidgetsBindingObserver {
  static const _cooldownSeconds = 60;
  int _cooldown = 0;
  Timer? _timer;
  Timer? _poll;
  bool _busy = false;
  bool _foreground = true;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _poll = Timer.periodic(VerifyEmailScreenPoll.interval, (_) => _checkSilently());
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _timer?.cancel();
    _poll?.cancel();
    super.dispose();
  }

  // Coming back from the mail app: check straight away.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _foreground = state == AppLifecycleState.resumed;
    if (_foreground) _checkSilently();
  }

  Future<void> _checkSilently() async {
    if (_busy || !_foreground || !mounted) return;
    _busy = true;
    try {
      final user = await ref.read(authProvider.notifier).reloadUser();
      if (user?.emailVerified == true) {
        _poll?.cancel();
        if (mounted) showSuccessSnackbar(context, 'Email verified. Welcome to Ledger!');
      }
    } catch (_) {
      // Offline or rate-limited: the next tick tries again.
    } finally {
      _busy = false;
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
                    'We sent an email to $email. Open the link in it and Ledger continues by itself.',
                    textAlign: TextAlign.center,
                    style: theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.onSurfaceVariant),
                  ),
                  const SizedBox(height: 20),
                  Semantics(
                    key: const Key('verify-waiting'),
                    liveRegion: true,
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        const SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2)),
                        const SizedBox(width: 10),
                        Flexible(
                          child: Text('Waiting for you to open the link…',
                              style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 32),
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
