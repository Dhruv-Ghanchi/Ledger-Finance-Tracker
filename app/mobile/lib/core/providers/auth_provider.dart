import 'package:dio/dio.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../network/api_client.dart';

/// Mirrors the API's rule: only email/password accounts have to confirm their
/// address (Google etc. are verified by the provider). Build with
/// --dart-define=REQUIRE_EMAIL_VERIFICATION=false to switch it off.
const bool kRequireEmailVerification =
    bool.fromEnvironment('REQUIRE_EMAIL_VERIFICATION', defaultValue: true);

bool userNeedsEmailVerification(User? user) {
  if (!kRequireEmailVerification || user == null || user.emailVerified) return false;
  return user.providerData.any((p) => p.providerId == 'password');
}

class AuthState {
  final User? firebaseUser;
  final Map<String, dynamic>? dbUser;
  final bool isLoading;
  /// Snapshot of firebaseUser.emailVerified; the User object is mutated in
  /// place by reload(), so listeners compare this instead.
  final bool emailVerified;

  AuthState({
    this.firebaseUser,
    this.dbUser,
    this.isLoading = true,
    bool? emailVerified,
  }) : emailVerified = emailVerified ?? (firebaseUser?.emailVerified ?? false);

  bool get needsEmailVerification =>
      firebaseUser != null && !emailVerified && userNeedsEmailVerification(firebaseUser);

  AuthState copyWith({
    User? firebaseUser,
    Map<String, dynamic>? dbUser,
    bool? isLoading,
  }) {
    return AuthState(
      firebaseUser: firebaseUser ?? this.firebaseUser,
      dbUser: dbUser ?? this.dbUser,
      isLoading: isLoading ?? this.isLoading,
      emailVerified: firebaseUser?.emailVerified ?? emailVerified,
    );
  }
}

class AuthNotifier extends StateNotifier<AuthState> {
  final Dio apiClient;

  AuthNotifier(this.apiClient, {bool autoInit = true}) : super(AuthState()) {
    if (autoInit) {
      _init();
    }
  }

  // Sign-up fires two /users/sync calls at once: this listener's (no promo) and
  // the sign-up screen's (with the promo). The server serialises them and stamps
  // updated_at, so keep whichever response the server produced last; otherwise
  // a stale response landing second shows a redeemed promo as "trial".
  // _session drops responses that arrive after a logout / account switch.
  int _session = 0;

  bool _isCurrent(int session, Map incoming) {
    if (session != _session) return false;
    final held = state.dbUser;
    if (held == null || held['firebase_uid'] != incoming['firebase_uid']) return true;
    final a = DateTime.tryParse('${held['updated_at']}');
    final b = DateTime.tryParse('${incoming['updated_at']}');
    return a == null || b == null || !b.isBefore(a);
  }

  void _init() {
    FirebaseAuth.instance.authStateChanges().listen((User? user) async {
      if (user != null) {
        final session = _session;
        state = state.copyWith(firebaseUser: user, isLoading: true);
        try {
          // Attempt to sync with backend as done in React AuthContext
          final providerData = user.providerData.isNotEmpty
              ? user.providerData.first
              : null;

          final payload = <String, dynamic>{};

          final name = user.displayName ?? providerData?.displayName;
          if (name != null && name.isNotEmpty) {
            payload['name'] = name;
          }
          final photo = user.photoURL ?? providerData?.photoURL ?? '';
          if (photo.isNotEmpty) {
            payload['profile_picture'] = photo;
          }
          final phone = user.phoneNumber ?? providerData?.phoneNumber ?? '';
          if (phone.isNotEmpty) {
            payload['phone'] = phone;
          }
          payload['provider'] = providerData?.providerId ?? 'email';

          final response = await apiClient.post('/users/sync', data: payload);

          final data = Map<String, dynamic>.from(response.data as Map);
          state = _isCurrent(session, data)
              ? state.copyWith(dbUser: data, isLoading: false)
              : state.copyWith(isLoading: false);
        } catch (e) {
          debugPrint('Failed to sync user with backend: $e');
          if (session == _session) state = state.copyWith(isLoading: false);
        }
      } else {
        _session++;
        state = AuthState(isLoading: false);
      }
    });
  }

  Future<Map<String, dynamic>?> syncWithBackend({
    User? user,
    String? promoCode,
    String? name,
    String? phone,
  }) async {
    final activeUser = user ?? state.firebaseUser ?? FirebaseAuth.instance.currentUser;
    if (activeUser == null) return null;
    final session = _session;

    try {
      final providerData = activeUser.providerData.isNotEmpty
          ? activeUser.providerData.first
          : null;

      final payload = <String, dynamic>{};

      final resolvedName = (name != null && name.trim().isNotEmpty)
          ? name.trim()
          : activeUser.displayName ?? providerData?.displayName;
      if (resolvedName != null && resolvedName.isNotEmpty) {
        payload['name'] = resolvedName;
      }
      final photo = activeUser.photoURL ?? providerData?.photoURL ?? '';
      if (photo.isNotEmpty) {
        payload['profile_picture'] = photo;
      }
      final resolvedPhone = (phone != null && phone.trim().isNotEmpty)
          ? phone.trim()
          : activeUser.phoneNumber ?? providerData?.phoneNumber ?? '';
      if (resolvedPhone.isNotEmpty) {
        payload['phone'] = resolvedPhone;
      }
      payload['provider'] = providerData?.providerId ?? 'email';

      if (promoCode != null && promoCode.isNotEmpty) {
        payload['promo_code'] = promoCode;
      }

      final response = await apiClient.post('/users/sync', data: payload);
      final dbUser = Map<String, dynamic>.from(response.data as Map);
      if (!_isCurrent(session, dbUser)) return dbUser;
      state = state.copyWith(
        firebaseUser: activeUser,
        dbUser: dbUser,
        isLoading: false,
      );
      return dbUser;
    } catch (e) {
      debugPrint('Failed to manual sync: $e');
      return null;
    }
  }

  /// Re-reads the Firebase user (e.g. after they tap the link in the
  /// verification email) and forces a fresh ID token so the API sees
  /// email_verified=true. Returns the refreshed user.
  Future<User?> reloadUser() async {
    final user = FirebaseAuth.instance.currentUser;
    if (user == null) return null;
    await user.reload();
    final fresh = FirebaseAuth.instance.currentUser;
    // Polled every few seconds by the verify screen: only refresh the token
    // and rebuild once the address is actually verified.
    if (fresh == null || (!fresh.emailVerified && !state.emailVerified)) return fresh;
    await fresh.getIdToken(true);
    {
      state = AuthState(
        firebaseUser: fresh,
        dbUser: state.dbUser,
        isLoading: state.isLoading,
        emailVerified: fresh.emailVerified,
      );
      if (!userNeedsEmailVerification(fresh) && state.dbUser == null) {
        await syncWithBackend(user: fresh);
      }
    }
    return fresh;
  }

  Future<void> logout() async {
    await FirebaseAuth.instance.signOut();
  }
}

final authProvider = StateNotifierProvider<AuthNotifier, AuthState>((ref) {
  final dio = ref.watch(apiClientProvider);
  return AuthNotifier(dio);
});
