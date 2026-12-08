import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import '../../../core/utils/formatters.dart';
import '../../../core/utils/motion.dart';
import '../../../core/network/api_client.dart';
import '../../../core/utils/snackbar_utils.dart';
import '../../../core/providers/data_providers.dart';
import '../../../core/providers/workspace_provider.dart';
import '../../../core/widgets/state_views.dart';
import '../../entries/add_entry_sheet.dart';

class DailyEntriesTab extends ConsumerStatefulWidget {
  final int fyStart;
  final String typeFilter; // 'all', 'expense', 'income'
  final String searchQuery;

  const DailyEntriesTab({super.key, required this.fyStart, this.typeFilter = 'all', this.searchQuery = ''});

  @override
  ConsumerState<DailyEntriesTab> createState() => _DailyEntriesTabState();
}

class _DailyEntriesTabState extends ConsumerState<DailyEntriesTab> {
  final Set<String> _pendingDeleteIds = {};

  // Resolve dio and the provider container up front: the undo timeout can fire
  // after this tab is disposed (user switched tabs), when `ref` is unusable.
  Future<void> _commitDelete(Object id) async {
    final dio = ref.read(apiClientProvider);
    final container = ProviderScope.containerOf(context, listen: false);
    try {
      await dio.delete('/entries/$id');
    } catch (e) {
      if (mounted) showApiErrorSnackbar(context, e, fallback: 'Failed to delete');
    } finally {
      if (mounted) {
        setState(() => _pendingDeleteIds.remove(id.toString()));
      }
      container.read(dataVersionProvider.notifier).bump();
    }
  }

  VoidCallback _deferredDelete(Object id) {
    final dio = ref.read(apiClientProvider);
    final container = ProviderScope.containerOf(context, listen: false);
    return () async {
      try {
        await dio.delete('/entries/$id');
      } catch (e) {
        if (mounted) showApiErrorSnackbar(context, e, fallback: 'Failed to delete');
      } finally {
        if (mounted) setState(() => _pendingDeleteIds.remove(id.toString()));
        container.read(dataVersionProvider.notifier).bump();
      }
    };
  }

  void _swipeDelete(Map<String, dynamic> entry) {
    final idStr = entry['id'].toString();
    setState(() => _pendingDeleteIds.add(idStr));
    showUndoSnackbar(
      context,
      'Deleted ${entry['category'] ?? 'entry'}',
      onUndo: () {
        if (mounted) {
          setState(() => _pendingDeleteIds.remove(idStr));
          AppHaptics.tap(context);
        }
      },
      onTimeout: _deferredDelete(entry['id']),
    );
  }

  Future<void> _confirmAndDeleteButton(Map<String, dynamic> e) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Delete this transaction?'),
        content: Text('${e['category']} · ${formatINR(e['amount'] as num?)}'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            style: TextButton.styleFrom(foregroundColor: const Color(0xFFDC2626)),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (ok == true && mounted) {
      await _commitDelete(e['id']);
      if (mounted) showSuccessSnackbar(context, 'Transaction deleted');
    }
  }

  void _editEntry(Map<String, dynamic> entry) => _openAddSheet(entry);

  void _openAddSheet(Map<String, dynamic>? entry) {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (context) => AddEntrySheet(editingEntry: entry),
    );
  }

  Future<void> _refresh() async {
    AppHaptics.tap(context);
    bumpDataRefresh(ref);
    ref.invalidate(entriesProvider);
    await ref.read(entriesProvider(widget.fyStart).future);
  }

  @override
  Widget build(BuildContext context) {
    final entriesAsync = ref.watch(entriesProvider(widget.fyStart));
    final workspace = ref.watch(workspaceProvider);
    final accentColor = workspace == WorkspaceScope.personal
        ? const Color(0xFF0F52BA)
        : const Color(0xFFF59E0B);
    final theme = Theme.of(context);
    const numberFormat = InrFormat();

    return entriesAsync.when(
      data: (allEntries) {
        // Apply Filters + hide pending-undo deletes
        var entries = allEntries
            .where((e) => !_pendingDeleteIds.contains(e['id'].toString()))
            .toList();
        if (widget.typeFilter != 'all') {
          entries = entries.where((e) => e['type'] == widget.typeFilter).toList();
        }
        final query = widget.searchQuery.trim().toLowerCase();
        if (query.isNotEmpty) {
          entries = entries.where((e) {
            final category = (e['category'] ?? '').toString().toLowerCase();
            final note = (e['note'] ?? '').toString().toLowerCase();
            return category.contains(query) || note.contains(query);
          }).toList();
        }

        if (entries.isEmpty) {
          final filtered = allEntries.isNotEmpty && _pendingDeleteIds.length < allEntries.length;
          return RefreshableStateView(
            onRefresh: _refresh,
            child: EmptyView(
              illustration: filtered ? EmptyIllustrationType.search : EmptyIllustrationType.entries,
              accentColor: accentColor,
              title: query.isNotEmpty
                  ? "Nothing matches '${widget.searchQuery.trim()}'."
                  : filtered
                      ? 'Nothing matches the selected filters.'
                      : 'A clean slate. Log your first expense.',
              subtitle: filtered ? 'Try a different search or filter.' : 'Tap Add entry to get started.',
              action: filtered
                  ? null
                  : OutlinedButton.icon(
                      onPressed: () => _openAddSheet(null),
                      icon: const Icon(Icons.add, size: 18),
                      label: const Text('Add entry'),
                    ),
            ),
          );
        }

        final now = DateTime.now();
        final today = DateTime(now.year, now.month, now.day);
        final yesterday = today.subtract(const Duration(days: 1));

        // A malformed date from the server must not take the whole list down.
        DateTime dateOf(Map<String, dynamic> e) =>
            DateTime.tryParse('${e['date']}') ?? DateTime.fromMillisecondsSinceEpoch(0);
        int byDateDesc(Map<String, dynamic> a, Map<String, dynamic> b) => dateOf(b).compareTo(dateOf(a));
        final sorted = [for (final e in entries) Map<String, dynamic>.from(e as Map)]..sort(byDateDesc);

        final groups = <String, List<Map<String, dynamic>>>{};
        for (final e in sorted) {
          final d = dateOf(e);
          final day = DateTime(d.year, d.month, d.day);
          final String heading;
          if (day.isAfter(today)) {
            heading = 'Upcoming';
          } else if (day == today) {
            heading = 'Today';
          } else if (day == yesterday) {
            heading = 'Yesterday';
          } else if (d.year == today.year && d.month == today.month) {
            heading = 'Earlier this month';
          } else {
            heading = DateFormat('MMMM yyyy').format(d);
          }
          groups.putIfAbsent(heading, () => []).add(e);
        }

        final rows = <({String? heading, Map<String, dynamic>? entry})>[];
        groups.forEach((heading, group) {
          if (rows.isNotEmpty) rows.add((heading: null, entry: null));
          rows.add((heading: heading, entry: null));
          rows.addAll(group.map((entry) => (heading: null, entry: entry)));
        });

        return RefreshIndicator(
          onRefresh: _refresh,
          child: ListView.builder(
            physics: const AlwaysScrollableScrollPhysics(),
            padding: const EdgeInsets.only(bottom: 120, top: 16),
            itemCount: rows.length,
            itemBuilder: (context, index) {
              final row = rows[index];
              if (row.heading != null) {
                return _buildGroupHeader(row.heading!, theme);
              }
              if (row.entry == null) return const SizedBox(height: 8);
              return _SwipeableEntryRow(
                key: ValueKey('row_${row.entry!['id']}'),
                entry: row.entry!,
                theme: theme,
                numberFormat: numberFormat,
                onEdit: () => _editEntry(row.entry!),
                onSwipeDelete: () => _swipeDelete(row.entry!),
                onTapDelete: () => _confirmAndDeleteButton(row.entry!),
              );
            },
          ),
        );
      },
      loading: () => const LoadingView(variant: SkeletonVariant.list),
      error: (err, stack) => ErrorView(
        message: apiErrorMessage(err),
        onRetry: () => ref.invalidate(entriesProvider),
      ),
    );
  }

  Widget _buildGroupHeader(String title, ThemeData theme) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      child: Text(
        title,
        style: theme.textTheme.titleSmall?.copyWith(color: const Color(0xFF64646A), fontWeight: FontWeight.bold),
      ),
    );
  }
}

class _SwipeableEntryRow extends StatefulWidget {
  final Map<String, dynamic> entry;
  final ThemeData theme;
  final InrFormat numberFormat;
  final VoidCallback onEdit;
  final VoidCallback onSwipeDelete;
  final VoidCallback onTapDelete;

  const _SwipeableEntryRow({
    super.key,
    required this.entry,
    required this.theme,
    required this.numberFormat,
    required this.onEdit,
    required this.onSwipeDelete,
    required this.onTapDelete,
  });

  @override
  State<_SwipeableEntryRow> createState() => _SwipeableEntryRowState();
}

class _SwipeableEntryRowState extends State<_SwipeableEntryRow> {
  double _dragProgress = 0.0;
  bool _firedHaptic = false;

  @override
  Widget build(BuildContext context) {
    final e = widget.entry;
    final isIncome = e['type'] == 'income';
    final isPersonal = e['scope'] == 'personal';
    final iconScale = 0.8 + (_dragProgress.clamp(0.0, 1.0) * 0.5);

    return Dismissible(
      key: Key(e['id'].toString()),
      background: Container(
        color: const Color(0xFF0F52BA),
        alignment: Alignment.centerLeft,
        padding: const EdgeInsets.only(left: 20),
        child: const Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.edit, color: Colors.white),
            SizedBox(width: 8),
            Text('Edit', style: TextStyle(color: Colors.white, fontWeight: FontWeight.w600)),
          ],
        ),
      ),
      secondaryBackground: Container(
        color: const Color(0xFFDC2626),
        alignment: Alignment.centerRight,
        padding: const EdgeInsets.only(right: 20),
        child: Transform.scale(
          scale: iconScale,
          child: const Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text('Delete', style: TextStyle(color: Colors.white, fontWeight: FontWeight.w600)),
              SizedBox(width: 8),
              Icon(Icons.delete, color: Colors.white),
            ],
          ),
        ),
      ),
      onUpdate: (details) {
        if (details.direction == DismissDirection.endToStart) {
          if (details.reached && !_firedHaptic) {
            _firedHaptic = true;
            AppHaptics.destructive(context);
          } else if (!details.reached) {
            _firedHaptic = false;
          }
          if ((details.progress - _dragProgress).abs() > 0.02) {
            setState(() => _dragProgress = details.progress);
          }
        }
      },
      confirmDismiss: (direction) async {
        if (direction == DismissDirection.startToEnd) {
          AppHaptics.tap(context);
          widget.onEdit();
          return false;
        }
        return true;
      },
      onDismissed: (direction) {
        if (direction == DismissDirection.endToStart) {
          widget.onSwipeDelete();
        }
      },
      child: InkWell(
        onTap: widget.onEdit,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
          decoration: const BoxDecoration(
            border: Border(bottom: BorderSide(color: Color(0xFFF4F4F5))),
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              Container(
                width: 40,
                height: 40,
                decoration: BoxDecoration(
                  color: isPersonal
                      ? const Color(0xFF0F52BA).withValues(alpha: 0.1)
                      : const Color(0xFFF59E0B).withValues(alpha: 0.1),
                  shape: BoxShape.circle,
                ),
                child: Icon(
                  isIncome ? Icons.arrow_downward : Icons.arrow_upward,
                  color: isPersonal ? const Color(0xFF0F52BA) : const Color(0xFFF59E0B),
                  size: 20,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      e['category'],
                      style: widget.theme.textTheme.bodyLarge?.copyWith(fontWeight: FontWeight.w600),
                      overflow: TextOverflow.ellipsis,
                    ),
                    if (e['note'] != null && e['note'].toString().isNotEmpty) ...[
                      const SizedBox(height: 2),
                      Text(
                        e['note'],
                        style: widget.theme.textTheme.bodySmall?.copyWith(
                          color: widget.theme.colorScheme.onSurfaceVariant,
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ],
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Column(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Text(
                    '${isIncome ? '+' : '-'}${widget.numberFormat.format(e['amount'])}',
                    style: widget.theme.textTheme.bodyLarge?.copyWith(
                      color: isIncome ? const Color(0xFF059669) : widget.theme.colorScheme.onSurface,
                      fontWeight: FontWeight.bold,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    shortDate('${e['date']}'),
                    style: widget.theme.textTheme.bodySmall?.copyWith(
                      color: widget.theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
              IconButton(
                tooltip: 'Delete entry',
                onPressed: widget.onTapDelete,
                constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
                icon: Icon(
                  Icons.delete_outline,
                  size: 18,
                  color: widget.theme.colorScheme.onSurfaceVariant,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
