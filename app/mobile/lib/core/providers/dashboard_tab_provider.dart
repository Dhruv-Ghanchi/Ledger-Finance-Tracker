import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'auth_provider.dart';

/// Which bottom-nav tab is active on [DashboardScreen] (0=Home, 1=Analytics,
/// 2=Activity, 3=More). Lifted out of local widget state so other screens
/// (e.g. Home's "See all" link) can switch tabs without a Navigator route.
/// Resets to Home whenever the signed-in user changes, so after logout the next
/// account doesn't open on the previous user's last tab.
final dashboardTabIndexProvider = StateProvider<int>((ref) {
  ref.watch(authProvider.select((s) => s.firebaseUser?.uid));
  return 0;
});
