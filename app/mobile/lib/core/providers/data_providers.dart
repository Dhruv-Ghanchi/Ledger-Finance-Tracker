import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../network/api_client.dart';
import 'auth_provider.dart';
import 'workspace_provider.dart';

/// Central data-version counter. Bumping it invalidates every data provider
/// that depends on it, so the whole dashboard refreshes after a mutation.
class DataVersionNotifier extends StateNotifier<int> {
  DataVersionNotifier() : super(0);

  void bump() => state++;
}

/// Signed-in user's uid. Every data provider watches it: these providers are
/// cached (not autoDispose), so without it the next account on the same phone
/// was shown the previous user's balances and entries until a manual refresh.
final _sessionUid = Provider<String?>(
  (ref) => ref.watch(authProvider.select((s) => s.firebaseUser?.uid)),
);

final dataVersionProvider = StateNotifierProvider<DataVersionNotifier, int>(
  (ref) => DataVersionNotifier(),
);

/// Fired when a Premium-only feature is attempted by a non-premium user.
final premiumRequiredProvider = StateProvider<int>((ref) => 0);

/// Convenience: request a full data refresh.
void bumpDataRefresh(WidgetRef ref) =>
    ref.read(dataVersionProvider.notifier).bump();

/// Convenience: signal a premium-required event so the UI can prompt upgrade.
void requirePremium(WidgetRef ref) {
  ref.read(premiumRequiredProvider.notifier).state++;
}

final categoriesProvider = FutureProvider<List<dynamic>>((ref) async {
  ref.watch(dataVersionProvider);
  ref.watch(_sessionUid);
  final workspace = ref.watch(workspaceProvider);
  final dio = ref.watch(apiClientProvider);
  final response = await dio.get('/categories', queryParameters: {'scope': workspace.id});
  return response.data as List<dynamic>;
});

final debtsProvider = FutureProvider<List<dynamic>>((ref) async {
  ref.watch(dataVersionProvider);
  ref.watch(_sessionUid);
  final workspace = ref.watch(workspaceProvider);
  final dio = ref.watch(apiClientProvider);
  final response = await dio.get('/debts', queryParameters: {'scope': workspace.id});
  return response.data as List<dynamic>;
});

final entriesProvider = FutureProvider.family<List<dynamic>, int>((ref, fyStart) async {
  ref.watch(dataVersionProvider);
  ref.watch(_sessionUid);
  final workspace = ref.watch(workspaceProvider);
  final dio = ref.watch(apiClientProvider);
  final response = await dio.get('/entries', queryParameters: {'fy_start': fyStart, 'scope': workspace.id});
  return response.data as List<dynamic>;
});

final recentEntriesProvider = FutureProvider.family<List<dynamic>, int>((ref, fyStart) async {
  ref.watch(dataVersionProvider);
  ref.watch(_sessionUid);
  final workspace = ref.watch(workspaceProvider);
  final dio = ref.watch(apiClientProvider);
  final response = await dio.get(
    '/entries',
    queryParameters: {
      'fy_start': fyStart,
      'scope': workspace.id,
      'limit': 5,
    },
  );
  return response.data as List<dynamic>;
});

final monthlySummaryProvider = FutureProvider.family<Map<String, dynamic>, ({int year, int month})>((ref, params) async {
  ref.watch(dataVersionProvider);
  ref.watch(_sessionUid);
  final workspace = ref.watch(workspaceProvider);
  final dio = ref.watch(apiClientProvider);
  final response = await dio.get('/summary/monthly', queryParameters: {
    'year': params.year,
    'month': params.month,
    'scope': workspace.id,
  });
  return response.data as Map<String, dynamic>;
});

final yearlySummaryProvider = FutureProvider.family<Map<String, dynamic>, int>((ref, fyStart) async {
  ref.watch(dataVersionProvider);
  ref.watch(_sessionUid);
  final workspace = ref.watch(workspaceProvider);
  final dio = ref.watch(apiClientProvider);
  final response = await dio.get('/summary/yearly', queryParameters: {'fy_start': fyStart, 'scope': workspace.id});
  return response.data as Map<String, dynamic>;
});
