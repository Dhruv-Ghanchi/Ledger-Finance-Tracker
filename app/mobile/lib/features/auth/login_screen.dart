import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';
import '../../core/config/app_config.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:firebase_auth/firebase_auth.dart';
import '../../core/providers/auth_provider.dart';
import '../../core/utils/snackbar_utils.dart';

/// Sign-up checks done before calling Firebase (mirrors web Register.jsx).
/// Returns an error message, or null when the form is valid.
String? validateSignUp({
  required String firstName,
  String phone = '',
  required String password,
  required String confirmPassword,
  required bool agreedToTerms,
}) {
  if (firstName.trim().isEmpty) return 'Enter your first name.';
  if (phone.trim().isNotEmpty && !_phonePattern.hasMatch(phone.trim())) {
    return 'Enter a valid phone number, or leave it blank.';
  }
  if (password != confirmPassword) return 'Passwords do not match.';
  if (!agreedToTerms) {
    return 'You must agree to the Terms and Privacy Policy to register.';
  }
  return null;
}

/// Digits with optional +, spaces, dashes, dots and brackets (7-25 chars).
final _phonePattern = RegExp(r'^\+?[0-9 ()\-.]{7,25}$');

/// Opens a page of the web app (Terms, Privacy) in the browser.
Future<void> openWebPage(BuildContext context, String path) async {
  final ok = await launchUrl(
    Uri.parse('${AppConfig.webUrl}$path'),
    mode: LaunchMode.externalApplication,
  );
  if (!ok && context.mounted) {
    showErrorSnackbar(context, 'Could not open ${AppConfig.webUrl}$path');
  }
}

/// Plain-language text for Firebase sign-in failures (raw messages leak internals).
String authErrorMessage(FirebaseAuthException e) {
  switch (e.code) {
    case 'invalid-credential':
    case 'wrong-password':
    case 'user-not-found':
    case 'INVALID_LOGIN_CREDENTIALS':
      return 'Email or password is incorrect.';
    case 'invalid-email':
      return 'Enter a valid email address.';
    case 'email-already-in-use':
      return 'An account with this email already exists. Sign in instead.';
    case 'weak-password':
      return 'Choose a stronger password (at least 6 characters).';
    case 'user-disabled':
      return 'This account has been disabled. Contact support.';
    case 'too-many-requests':
      return 'Too many attempts. Wait a minute and try again.';
    case 'network-request-failed':
      return 'No connection. Check your internet and try again.';
    default:
      return 'Sign-in failed. Please try again.';
  }
}

class LoginScreen extends ConsumerStatefulWidget {
  const LoginScreen({super.key});

  @override
  ConsumerState<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends ConsumerState<LoginScreen> {
  final _emailController = TextEditingController();
  final _passwordController = TextEditingController();
  final _confirmPasswordController = TextEditingController();
  final _firstNameController = TextEditingController();
  final _lastNameController = TextEditingController();
  final _promoCodeController = TextEditingController();
  final _phoneController = TextEditingController();
  late final TapGestureRecognizer _termsTap = TapGestureRecognizer()
    ..onTap = () => openWebPage(context, '/terms');
  late final TapGestureRecognizer _privacyTap = TapGestureRecognizer()
    ..onTap = () => openWebPage(context, '/privacy');
  bool _agreedToTerms = false;
  bool _isLoading = false;
  bool _isLogin = true;
  bool _obscurePassword = true;
  final _formKey = GlobalKey<FormState>();

  void _showPromoStatus(String? status) {
    final message = switch (status) {
      'applied' => 'Promo code applied.',
      'exhausted' => 'This promo offer has ended.',
      'already_used' => "You've already redeemed a promo code.",
      _ => 'Your account is ready, but the promo code was not valid.',
    };
    showInfoSnackbar(context, message);
  }

  String get _fullName =>
      '${_firstNameController.text.trim()} ${_lastNameController.text.trim()}'
          .trim();

  Future<void> _handleAuth() async {
    if (!(_formKey.currentState?.validate() ?? true)) return;
    if (!_isLogin) {
      final error = validateSignUp(
        firstName: _firstNameController.text,
        phone: _phoneController.text,
        password: _passwordController.text,
        confirmPassword: _confirmPasswordController.text,
        agreedToTerms: _agreedToTerms,
      );
      if (error != null) {
        showErrorSnackbar(context, error);
        return;
      }
    }
    setState(() => _isLoading = true);
    try {
      if (_isLogin) {
        await FirebaseAuth.instance.signInWithEmailAndPassword(
          email: _emailController.text.trim(),
          password: _passwordController.text,
        );
      } else {
        final credential = await FirebaseAuth.instance
            .createUserWithEmailAndPassword(
              email: _emailController.text.trim(),
              password: _passwordController.text,
            );
        final fullName = _fullName;
        // Best effort: keeps Firebase's profile in step with Ledger's.
        try {
          await credential.user?.updateDisplayName(fullName);
        } catch (_) {}
        // Email/password accounts must confirm their address before using Ledger.
        try {
          await credential.user?.sendEmailVerification();
        } catch (_) {}

        final promo = _promoCodeController.text.trim();
        final synced = await ref
            .read(authProvider.notifier)
            .syncWithBackend(
              user: credential.user,
              promoCode: promo.isEmpty ? null : promo,
              name: fullName,
              phone: _phoneController.text.trim(),
            );
        if (synced == null) {
          if (mounted) {
            showErrorSnackbar(context, 'Account created, but Ledger could not finish setup. Check your connection and try again.');
          }
        } else if (promo.isNotEmpty) {
          _showPromoStatus(synced['promo_status'] as String?);
        }
      }
      // GoRouter redirect handles navigation to /dashboard automatically
    } on FirebaseAuthException catch (e) {
      if (mounted) {
        showErrorSnackbar(context, authErrorMessage(e));
      }
    } catch (_) {
      if (mounted) {
        showErrorSnackbar(context, 'Something went wrong. Please try again.');
      }
    } finally {
      if (mounted) setState(() => _isLoading = false);
    }
  }

  Future<void> _handleForgotPassword() async {
    final email = _emailController.text.trim();
    if (_emailError(email) != null) {
      showErrorSnackbar(context, 'Enter your email above, then tap "Forgot password?".');
      return;
    }
    try {
      await FirebaseAuth.instance.sendPasswordResetEmail(email: email);
    } on FirebaseAuthException catch (e) {
      // Do not reveal whether an account exists for this email.
      if (e.code != 'user-not-found' && mounted) {
        showErrorSnackbar(context, authErrorMessage(e));
        return;
      }
    } catch (_) {
      if (mounted) showErrorSnackbar(context, 'Could not send the reset email. Please try again.');
      return;
    }
    if (mounted) showInfoSnackbar(context, 'If an account exists for $email, a reset link is on its way.');
  }

  static String? _emailError(String? v) {
    final t = (v ?? '').trim();
    if (t.isEmpty) return 'Enter your email.';
    if (!RegExp(r'^[^@\s]+@[^@\s]+\.[^@\s]+$').hasMatch(t)) return 'Enter a valid email address.';
    return null;
  }

  Widget _visibilityToggle() => IconButton(
        tooltip: _obscurePassword ? 'Show password' : 'Hide password',
        icon: Icon(_obscurePassword ? Icons.visibility_outlined : Icons.visibility_off_outlined, size: 20),
        onPressed: () => setState(() => _obscurePassword = !_obscurePassword),
      );

  Future<void> _handleGoogleAuth() async {
    setState(() => _isLoading = true);
    try {
      final provider = GoogleAuthProvider();
      final credential = await FirebaseAuth.instance.signInWithProvider(
        provider,
      );

      if (!_isLogin) {
        final promo = _promoCodeController.text.trim();
        final synced = await ref
            .read(authProvider.notifier)
            .syncWithBackend(
              user: credential.user,
              promoCode: promo.isEmpty ? null : promo,
            );
        if (synced == null) {
          if (mounted) {
            showErrorSnackbar(context, 'Account created, but Ledger could not finish setup. Check your connection and try again.');
          }
        } else if (promo.isNotEmpty) {
          _showPromoStatus(synced['promo_status'] as String?);
        }
      }
    } on FirebaseAuthException catch (e) {
      if (mounted) {
        showErrorSnackbar(context, authErrorMessage(e));
      }
    } catch (_) {
      if (mounted) {
        showErrorSnackbar(context, 'Google sign-in failed. Please try again.');
      }
    } finally {
      if (mounted) setState(() => _isLoading = false);
    }
  }

  @override
  void dispose() {
    _emailController.dispose();
    _passwordController.dispose();
    _confirmPasswordController.dispose();
    _firstNameController.dispose();
    _lastNameController.dispose();
    _promoCodeController.dispose();
    _phoneController.dispose();
    _termsTap.dispose();
    _privacyTap.dispose();
    super.dispose();
  }

  Widget _field(
    ThemeData theme,
    String label,
    TextEditingController controller, {
    bool obscure = false,
    Key? key,
    TextInputType? keyboardType,
    List<TextInputFormatter>? inputFormatters,
    Iterable<String>? autofillHints,
    TextInputAction textInputAction = TextInputAction.next,
    Widget? suffixIcon,
    String? Function(String?)? validator,
  }) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          label,
          style: theme.textTheme.labelSmall?.copyWith(
            letterSpacing: 1.2,
            fontWeight: FontWeight.w600,
            color: Colors.grey.shade600,
          ),
        ),
        const SizedBox(height: 8),
        TextFormField(
          key: key,
          controller: controller,
          obscureText: obscure,
          keyboardType: keyboardType,
          inputFormatters: inputFormatters,
          textCapitalization: obscure || keyboardType != null
              ? TextCapitalization.none
              : TextCapitalization.words,
          autofillHints: autofillHints,
          textInputAction: textInputAction,
          validator: validator,
          decoration: InputDecoration(suffixIcon: suffixIcon),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return Scaffold(
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.symmetric(horizontal: 24),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 440),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  // Logo mimicking the web app
                  Row(
                    children: [
                      Container(
                        width: 32,
                        height: 32,
                        decoration: BoxDecoration(
                          color: theme.colorScheme.primary,
                          borderRadius: BorderRadius.circular(6),
                        ),
                        alignment: Alignment.center,
                        child: Text(
                          '₹',
                          style: TextStyle(
                            color: theme.colorScheme.surface,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Ledger',
                            style: theme.textTheme.titleLarge?.copyWith(
                              fontWeight: FontWeight.w600,
                              letterSpacing: -0.5,
                            ),
                          ),
                          Text(
                            'PERSONAL · BUSINESS',
                            style: theme.textTheme.bodySmall?.copyWith(
                              fontSize: 10,
                              letterSpacing: 1.5,
                              fontWeight: FontWeight.w600,
                              color: Colors.grey.shade600,
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                  const SizedBox(height: 56),

                  // Login Card
                  Card(
                    child: Padding(
                      padding: const EdgeInsets.all(32.0),
                      child: Form(
                        key: _formKey,
                        child: AutofillGroup(
                        child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Text(
                            _isLogin ? 'Sign In' : 'Create Account',
                            style: theme.textTheme.headlineMedium,
                          ),
                          const SizedBox(height: 8),
                          Text(
                            _isLogin
                                ? 'Access your personal ledger.'
                                : 'Start tracking your expenses.',
                            style: theme.textTheme.bodyMedium?.copyWith(
                              color: Colors.grey.shade600,
                            ),
                          ),
                          const SizedBox(height: 32),

                          // Form
                          if (!_isLogin) ...[
                            Row(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Expanded(
                                  child: _field(
                                    theme,
                                    'FIRST NAME',
                                    _firstNameController,
                                    key: const Key('signup-first-name'),
                                    autofillHints: const [AutofillHints.givenName],
                                  ),
                                ),
                                const SizedBox(width: 12),
                                Expanded(
                                  child: _field(
                                    theme,
                                    'LAST NAME',
                                    _lastNameController,
                                    key: const Key('signup-last-name'),
                                    autofillHints: const [AutofillHints.familyName],
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 24),
                          ],
                          Text(
                            'EMAIL',
                            style: theme.textTheme.labelSmall?.copyWith(
                              letterSpacing: 1.2,
                              fontWeight: FontWeight.w600,
                              color: Colors.grey.shade600,
                            ),
                          ),
                          const SizedBox(height: 8),
                          TextFormField(
                            controller: _emailController,
                            keyboardType: TextInputType.emailAddress,
                            autofillHints: const [AutofillHints.email],
                            textInputAction: TextInputAction.next,
                            validator: _emailError,
                            decoration: const InputDecoration(),
                          ),
                          const SizedBox(height: 24),

                          if (!_isLogin) ...[
                            _field(
                              theme,
                              'PHONE (Optional)',
                              _phoneController,
                              key: const Key('signup-phone'),
                              keyboardType: TextInputType.phone,
                              autofillHints: const [AutofillHints.telephoneNumber],
                              inputFormatters: [
                                FilteringTextInputFormatter.allow(
                                  RegExp(r'[0-9+ ()\-.]'),
                                ),
                                LengthLimitingTextInputFormatter(25),
                              ],
                            ),
                            const SizedBox(height: 24),
                            Text(
                              'PROMO CODE (Optional)',
                              style: theme.textTheme.labelSmall?.copyWith(
                                letterSpacing: 1.2,
                                fontWeight: FontWeight.w600,
                                color: Colors.grey.shade600,
                              ),
                            ),
                            const SizedBox(height: 8),
                            TextFormField(
                              controller: _promoCodeController,
                              keyboardType: TextInputType.text,
                              decoration: const InputDecoration(),
                            ),
                            const SizedBox(height: 24),
                          ],

                          Text(
                            'PASSWORD',
                            style: theme.textTheme.labelSmall?.copyWith(
                              letterSpacing: 1.2,
                              fontWeight: FontWeight.w600,
                              color: Colors.grey.shade600,
                            ),
                          ),
                          const SizedBox(height: 8),
                          TextFormField(
                            controller: _passwordController,
                            obscureText: _obscurePassword,
                            autofillHints: [_isLogin ? AutofillHints.password : AutofillHints.newPassword],
                            textInputAction: _isLogin ? TextInputAction.done : TextInputAction.next,
                            onFieldSubmitted: (_) {
                              if (_isLogin && !_isLoading) _handleAuth();
                            },
                            validator: (v) {
                              if ((v ?? '').isEmpty) return 'Enter your password.';
                              if (!_isLogin && v!.length < 6) return 'Use at least 6 characters.';
                              return null;
                            },
                            decoration: InputDecoration(suffixIcon: _visibilityToggle()),
                          ),
                          if (_isLogin)
                            Align(
                              alignment: Alignment.centerRight,
                              child: TextButton(
                                onPressed: _isLoading ? null : _handleForgotPassword,
                                child: const Text('Forgot password?'),
                              ),
                            ),
                          if (!_isLogin) ...[
                            const SizedBox(height: 24),
                            _field(
                              theme,
                              'CONFIRM PASSWORD',
                              _confirmPasswordController,
                              obscure: _obscurePassword,
                              key: const Key('signup-confirm-password'),
                              autofillHints: const [AutofillHints.newPassword],
                              textInputAction: TextInputAction.done,
                              suffixIcon: _visibilityToggle(),
                            ),
                            const SizedBox(height: 16),
                            InkWell(
                              key: const Key('signup-terms'),
                              onTap: () => setState(
                                () => _agreedToTerms = !_agreedToTerms,
                              ),
                              child: Row(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Checkbox(
                                    value: _agreedToTerms,
                                    onChanged: (v) => setState(
                                      () => _agreedToTerms = v ?? false,
                                    ),
                                  ),
                                  Expanded(
                                    child: Padding(
                                      padding: const EdgeInsets.only(top: 12),
                                      child: Text.rich(
                                        TextSpan(
                                          style: theme.textTheme.bodySmall
                                              ?.copyWith(
                                                color: Colors.grey.shade700,
                                              ),
                                          children: [
                                            const TextSpan(
                                              text: 'I have read and agree to the ',
                                            ),
                                            TextSpan(
                                              text: 'Terms',
                                              recognizer: _termsTap,
                                              style: const TextStyle(
                                                decoration: TextDecoration.underline,
                                                fontWeight: FontWeight.w600,
                                              ),
                                            ),
                                            const TextSpan(text: ' and '),
                                            TextSpan(
                                              text: 'Privacy Policy',
                                              recognizer: _privacyTap,
                                              style: const TextStyle(
                                                decoration: TextDecoration.underline,
                                                fontWeight: FontWeight.w600,
                                              ),
                                            ),
                                            const TextSpan(text: '.'),
                                          ],
                                        ),
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ],
                          const SizedBox(height: 32),

                          ElevatedButton(
                            onPressed: _isLoading ? null : _handleAuth,
                            style: ElevatedButton.styleFrom(
                              padding: const EdgeInsets.symmetric(vertical: 16),
                            ),
                            child: _isLoading
                                ? const SizedBox(
                                    height: 20,
                                    width: 20,
                                    child: CircularProgressIndicator(
                                      strokeWidth: 2,
                                      color: Colors.white,
                                    ),
                                  )
                                : Text(_isLogin ? 'Sign In' : 'Create Account'),
                          ),

                          const SizedBox(height: 24),
                          Row(
                            children: [
                              const Expanded(child: Divider()),
                              Padding(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 16,
                                ),
                                child: Text(
                                  'OR',
                                  style: TextStyle(
                                    color: Colors.grey.shade600,
                                    fontSize: 12,
                                  ),
                                ),
                              ),
                              const Expanded(child: Divider()),
                            ],
                          ),
                          const SizedBox(height: 24),

                          OutlinedButton(
                            onPressed: _isLoading ? null : _handleGoogleAuth,
                            style: OutlinedButton.styleFrom(
                              backgroundColor: Colors.white,
                              padding: const EdgeInsets.symmetric(vertical: 12),
                              side: BorderSide(color: Colors.grey.shade300),
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(4),
                              ),
                            ),
                            child: Row(
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                Image.network(
                                  'https://upload.wikimedia.org/wikipedia/commons/5/53/Google_%22G%22_Logo.svg',
                                  width: 24,
                                  height: 24,
                                  errorBuilder: (context, error, stackTrace) =>
                                      const Icon(
                                        Icons.g_mobiledata,
                                        color: Colors.black,
                                        size: 28,
                                      ),
                                ),
                                const SizedBox(width: 12),
                                const Text(
                                  'Sign in with Google',
                                  style: TextStyle(
                                    color: Colors.black87,
                                    fontSize: 16,
                                    fontWeight: FontWeight.w500,
                                  ),
                                ),
                              ],
                            ),
                          ),

                          const SizedBox(height: 24),
                          TextButton(
                            onPressed: () {
                              setState(() => _isLogin = !_isLogin);
                            },
                            child: Text(
                              _isLogin
                                  ? "Don't have an account? Sign up"
                                  : "Already have an account? Sign in",
                            ),
                          ),

                          const SizedBox(height: 16),
                          const Center(
                            child: Text(
                              'Ledger SaaS Platform',
                              style: TextStyle(
                                fontSize: 10,
                                letterSpacing: 1.5,
                                color: Colors.grey,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                        ],
                      ))),
                    ),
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
