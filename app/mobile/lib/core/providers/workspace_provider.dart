import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'auth_provider.dart';

enum WorkspaceScope {
  personal('personal', 'Personal'),
  business('business', 'Business');

  final String id;
  final String label;

  const WorkspaceScope(this.id, this.label);
}

/// Provides the globally active workspace (Personal or Business).
/// Defaults to Personal, and resets to it when the signed-in user changes.
final workspaceProvider = StateProvider<WorkspaceScope>((ref) {
  ref.watch(authProvider.select((s) => s.firebaseUser?.uid));
  return WorkspaceScope.personal;
});
