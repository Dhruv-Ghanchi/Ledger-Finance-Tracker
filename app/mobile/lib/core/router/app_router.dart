import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../providers/auth_provider.dart';
import '../../features/auth/login_screen.dart';
import '../../features/dashboard/dashboard_screen.dart';

/// Bridges Riverpod auth changes to GoRouter so the router is built ONCE.
/// Rebuilding GoRouter on every auth change reset the navigation stack and
/// briefly showed the login screen while auth was still loading.
class _AuthRefresh extends ChangeNotifier {
  _AuthRefresh(Ref ref) {
    ref.listen<AuthState>(authProvider, (prev, next) {
      if (prev?.isLoading != next.isLoading ||
          prev?.firebaseUser?.uid != next.firebaseUser?.uid) {
        notifyListeners();
      }
    });
  }
}

final routerProvider = Provider<GoRouter>((ref) {
  final refresh = _AuthRefresh(ref);
  ref.onDispose(refresh.dispose);

  final router = GoRouter(
    initialLocation: '/',
    refreshListenable: refresh,
    redirect: (context, state) {
      final auth = ref.read(authProvider);
      final loc = state.matchedLocation;
      final onPublic = loc == '/login' || loc == '/register';

      // While auth/profile is loading, stay put ('/' is the splash on cold start).
      if (auth.isLoading) return null;
      final isAuth = auth.firebaseUser != null;
      if (!isAuth) return onPublic ? null : '/login';
      if (onPublic || loc == '/') return '/dashboard';
      return null;
    },
    routes: [
      GoRoute(path: '/', builder: (context, state) => const _Splash()),
      GoRoute(path: '/login', builder: (context, state) => const LoginScreen()),
      GoRoute(path: '/dashboard', builder: (context, state) => const DashboardScreen()),
    ],
  );
  ref.onDispose(router.dispose);
  return router;
});

class _Splash extends StatelessWidget {
  const _Splash();

  @override
  Widget build(BuildContext context) {
    return const Scaffold(body: Center(child: CircularProgressIndicator.adaptive()));
  }
}
