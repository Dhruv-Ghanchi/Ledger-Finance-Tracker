import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import '../../../core/utils/formatters.dart';
import '../../../core/utils/motion.dart';
import '../../../core/network/api_client.dart';
import '../../../core/utils/snackbar_utils.dart';
import '../../../core/providers/data_providers.dart';
import '../../../core/widgets/animated_count.dart';
import '../../../core/widgets/state_views.dart';
import '../../entries/add_debt_sheet.dart';
import '../../entries/settle_debt_sheet.dart';
import '../../../core/widgets/luxury_controls.dart';

class DebtsTab extends ConsumerStatefulWidget {
  /// Case-insensitive filter on person name and note (Activity search bar).
  final String searchQuery;

  const DebtsTab({super.key, this.searchQuery = ''});

  @override
  ConsumerState<DebtsTab> createState() => _DebtsTabState();
}

class _DebtsTabState extends ConsumerState<DebtsTab> {
  int _segmentedIndex = 0; // 0 for To Collect, 1 for To Pay
  final Set<String> _pendingDeleteIds = {};

  // Resolve dio and the provider container up front: the undo timeout can fire
  // after this tab is disposed (user switched tabs), when `ref` is unusable.
  Future<void> _commitDelete(Object id) async {
    final dio = ref.read(apiClientProvider);
    final container = ProviderScope.containerOf(context, listen: false);
    try {
      await dio.delete('/debts/$id');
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
        await dio.delete('/debts/$id');
      } catch (e) {
        if (mounted) showApiErrorSnackbar(context, e, fallback: 'Failed to delete');
      } finally {
        if (mounted) setState(() => _pendingDeleteIds.remove(id.toString()));
        container.read(dataVersionProvider.notifier).bump();
      }
    };
  }

  void _swipeDeleteDebt(Map<String, dynamic> debt) {
    final idStr = debt['id'].toString();
    setState(() => _pendingDeleteIds.add(idStr));
    showUndoSnackbar(
      context,
      'Deleted IOU with ${debt['person_name'] ?? ''}'.trim(),
      onUndo: () {
        if (mounted) {
          setState(() => _pendingDeleteIds.remove(idStr));
          AppHaptics.tap(context);
        }
      },
      onTimeout: _deferredDelete(debt['id']),
    );
  }

  Future<void> _deleteDebt(Map<String, dynamic> debt) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Delete this IOU?'),
        content: Text('${debt['person_name']} · ${formatINR(debt['amount'] as num?)}'),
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
    if (ok != true || !mounted) return;
    await _commitDelete(debt['id']);
    if (mounted) showSuccessSnackbar(context, 'IOU deleted');
  }

  Future<void> _refresh() async {
    AppHaptics.tap(context);
    bumpDataRefresh(ref);
    ref.invalidate(debtsProvider);
    await ref.read(debtsProvider.future);
  }

  void _showAddDebtSheet([Map<String, dynamic>? debt]) {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (context) => AddDebtSheet(editingDebt: debt),
    );
  }

  void _showSettleDebtSheet(Map<String, dynamic> debt) {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (context) => SettleDebtSheet(debt: debt),
    );
  }

  @override
  Widget build(BuildContext context) {
    final debtsAsync = ref.watch(debtsProvider);
    const numberFormat = InrFormat();

    return Scaffold(
      backgroundColor: Colors.transparent,
      floatingActionButton: Padding(
        padding: const EdgeInsets.only(bottom: 96.0),
        child: FloatingActionButton.extended(
          onPressed: () {
            AppHaptics.confirm(context);
            _showAddDebtSheet();
          },
          backgroundColor: const Color(0xFF121316),
          foregroundColor: Colors.white,
          icon: const Icon(Icons.add),
          label: const Text('Add IOU', style: TextStyle(fontWeight: FontWeight.bold)),
        ),
      ),
      body: debtsAsync.when(
        data: (debts) {
          // Compute per-person settlement progress (settled / total)
          final personStats = <String, ({double total, double settled})>{};
          for (final raw in debts) {
            final d = raw as Map;
            final key = (d['person_name'] ?? '').toString().trim().toLowerCase();
            if (key.isEmpty) continue;
            final amt = ((d['amount'] as num?) ?? 0).toDouble();
            final prev = personStats[key] ?? (total: 0.0, settled: 0.0);
            personStats[key] = (
              total: prev.total + amt,
              settled: prev.settled + (d['status'] != 'pending' ? amt : 0.0),
            );
          }

          final q = widget.searchQuery.trim().toLowerCase();
          bool matches(Map d) =>
              q.isEmpty ||
              '${d['person_name'] ?? ''} ${d['note'] ?? ''}'.toLowerCase().contains(q);
          final pending = debts
              .where((d) =>
                  d['status'] == 'pending' &&
                  !_pendingDeleteIds.contains(d['id'].toString()) &&
                  matches(d))
              .toList();
          final toCollect = pending.where((d) => d['type'] == 'to_collect').toList();
          final toPay = pending.where((d) => d['type'] == 'to_pay').toList();

          final activeList = _segmentedIndex == 0 ? toCollect : toPay;

          return Column(
            children: [
              // Segmented Toggle
              Padding(
                padding: const EdgeInsets.all(16.0),
                child: LuxurySegmentedToggle<int>(
                  value: _segmentedIndex,
                  items: [
                    LuxurySegmentItem(value: 0, label: 'To Collect', selectedColor: const Color(0xFF121316)),
                    LuxurySegmentItem(value: 1, label: 'To Pay', selectedColor: const Color(0xFFB45309)),
                  ],
                  onChanged: (val) => setState(() => _segmentedIndex = val),
                ),
              ),

              // List
              Expanded(
                child: activeList.isEmpty
                    ? RefreshableStateView(
                        onRefresh: _refresh,
                        child: EmptyView(
                          illustration: q.isNotEmpty
                              ? EmptyIllustrationType.search
                              : EmptyIllustrationType.ious,
                          accentColor: _segmentedIndex == 0
                              ? const Color(0xFF0F52BA)
                              : const Color(0xFFF59E0B),
                          title: q.isNotEmpty
                              ? "Nothing matches '${widget.searchQuery.trim()}'."
                              : 'Nobody owes anybody. Nice.',
                          subtitle: q.isNotEmpty
                              ? null
                              : (_segmentedIndex == 0
                                  ? 'No pending collections right now.'
                                  : 'No pending payments right now.'),
                          action: q.isNotEmpty
                              ? null
                              : OutlinedButton.icon(
                                  onPressed: () => _showAddDebtSheet(),
                                  icon: const Icon(Icons.add, size: 18),
                                  label: const Text('Add IOU'),
                                ),
                        ),
                      )
                    : RefreshIndicator(
                        onRefresh: _refresh,
                        child: ListView.builder(
                          physics: const AlwaysScrollableScrollPhysics(),
                          padding: const EdgeInsets.only(left: 16, right: 16, bottom: 180),
                          itemCount: activeList.length,
                          itemBuilder: (context, index) {
                            final debt = Map<String, dynamic>.from(activeList[index] as Map);
                            final key = (debt['person_name'] ?? '').toString().trim().toLowerCase();
                            final st = personStats[key];
                            final progress = (st != null && st.total > 0) ? (st.settled / st.total) : 0.0;
                            return _SwipeableDebtCard(
                              key: ValueKey('debt_card_${debt['id']}'),
                              debt: debt,
                              isCollect: _segmentedIndex == 0,
                              progress: progress,
                              nf: numberFormat,
                              onEdit: () => _showAddDebtSheet(debt),
                              onSwipeDelete: () => _swipeDeleteDebt(debt),
                              onTapDelete: () => _deleteDebt(debt),
                              onSettle: () => _showSettleDebtSheet(debt),
                            );
                          },
                        ),
                      ),
              ),
            ],
          );
        },
        loading: () => const LoadingView(variant: SkeletonVariant.cards),
        error: (err, stack) => ErrorView(
          message: apiErrorMessage(err),
          onRetry: () => ref.invalidate(debtsProvider),
        ),
      ),
    );
  }
}

class _SwipeableDebtCard extends StatefulWidget {
  final Map<String, dynamic> debt;
  final bool isCollect;
  final double progress;
  final InrFormat nf;
  final VoidCallback onEdit;
  final VoidCallback onSwipeDelete;
  final VoidCallback onTapDelete;
  final VoidCallback onSettle;

  const _SwipeableDebtCard({
    super.key,
    required this.debt,
    required this.isCollect,
    required this.progress,
    required this.nf,
    required this.onEdit,
    required this.onSwipeDelete,
    required this.onTapDelete,
    required this.onSettle,
  });

  @override
  State<_SwipeableDebtCard> createState() => _SwipeableDebtCardState();
}

class _SwipeableDebtCardState extends State<_SwipeableDebtCard> {
  double _dragProgress = 0.0;
  bool _firedHaptic = false;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final debt = widget.debt;
    final amtColor = widget.isCollect ? const Color(0xFF059669) : const Color(0xFFDC2626);
    final ringColor = widget.isCollect ? const Color(0xFF059669) : const Color(0xFFF59E0B);
    final iconScale = 0.8 + (_dragProgress.clamp(0.0, 1.0) * 0.5);

    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Dismissible(
        key: Key('debt_${debt['id']}'),
        background: Container(
          decoration: BoxDecoration(
            color: const Color(0xFF0F52BA),
            borderRadius: BorderRadius.circular(16),
          ),
          alignment: Alignment.centerLeft,
          padding: const EdgeInsets.only(left: 20),
          child: const Icon(Icons.edit, color: Colors.white),
        ),
        secondaryBackground: Container(
          decoration: BoxDecoration(
            color: const Color(0xFFDC2626),
            borderRadius: BorderRadius.circular(16),
          ),
          alignment: Alignment.centerRight,
          padding: const EdgeInsets.only(right: 20),
          child: Transform.scale(
            scale: iconScale,
            child: const Icon(Icons.delete, color: Colors.white),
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
        child: Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: const Color(0xFFE2E2E5)),
            boxShadow: AppDepth.e1,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Expanded(
                    child: Row(
                      children: [
                        LedgerProgressRing(
                          progress: widget.progress,
                          size: 36,
                          strokeWidth: 3,
                          color: ringColor,
                          center: Icon(
                            widget.isCollect ? Icons.arrow_downward : Icons.arrow_upward,
                            color: amtColor,
                            size: 15,
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Text(
                            debt['person_name'],
                            style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.bold),
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 8),
                  Text(
                    '${widget.isCollect ? '+' : '-'}${widget.nf.format(debt['amount'])}',
                    style: theme.textTheme.titleMedium?.copyWith(
                      color: amtColor,
                      fontWeight: FontWeight.bold,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                    decoration: BoxDecoration(
                      color: const Color(0xFFF4F4F5),
                      borderRadius: BorderRadius.circular(4),
                    ),
                    child: Text(
                      'Expected: ${DateFormat('dd MMM yyyy').format(DateTime.parse(debt['expected_date']))}',
                      style: const TextStyle(fontSize: 10, color: Color(0xFF64646A), fontWeight: FontWeight.bold),
                    ),
                  ),
                  if (debt['note'] != null && debt['note'].toString().isNotEmpty) ...[
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        debt['note'],
                        style: const TextStyle(fontSize: 11, color: Color(0xFF64646A)),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ],
                ],
              ),
              const SizedBox(height: 14),
              const Divider(height: 1, color: Color(0xFFF4F4F5)),
              const SizedBox(height: 8),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Row(
                    children: [
                      IconButton(
                        onPressed: widget.onTapDelete,
                        tooltip: 'Delete IOU',
                        constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
                        icon: const Icon(Icons.delete_outline, size: 20, color: Color(0xFF64646A)),
                      ),
                      IconButton(
                        onPressed: widget.onEdit,
                        tooltip: 'Edit IOU',
                        constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
                        icon: const Icon(Icons.edit_outlined, size: 20, color: Color(0xFF64646A)),
                      ),
                    ],
                  ),
                  ElevatedButton(
                    onPressed: widget.onSettle,
                    style: ElevatedButton.styleFrom(
                      backgroundColor: const Color(0xFF121316),
                      foregroundColor: Colors.white,
                      elevation: 0,
                      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(999)),
                    ),
                    child: const Text('Settle Debt', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 12)),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
