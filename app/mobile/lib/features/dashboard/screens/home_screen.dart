import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import '../../../core/utils/formatters.dart';
import '../../../core/utils/motion.dart';
import '../../../core/providers/workspace_provider.dart';
import '../../../core/providers/data_providers.dart';
import '../../../core/providers/auth_provider.dart';
import '../../../core/providers/dashboard_tab_provider.dart';
import '../../../core/utils/fy.dart';
import '../../../core/utils/premium.dart';
import '../../chat/ai_chat_sheet.dart';
import '../../entries/add_entry_sheet.dart';
import '../../../core/widgets/animated_count.dart';
import '../../../core/widgets/state_views.dart';
import '../../settings/profile_settings_screen.dart';
import '../../settings/premium_upgrade_sheet.dart';

class HomeScreen extends ConsumerStatefulWidget {
  const HomeScreen({super.key});

  @override
  ConsumerState<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends ConsumerState<HomeScreen> {
  bool _isObscured = false;
  late int _selectedYear;
  late int _selectedMonth;

  @override
  void initState() {
    super.initState();
    _selectedYear = DateTime.now().year;
    _selectedMonth = DateTime.now().month;
  }

  void _prevMonth() {
    AppHaptics.tap(context);
    setState(() {
      if (_selectedMonth == 1) {
        _selectedMonth = 12;
        _selectedYear--;
      } else {
        _selectedMonth--;
      }
    });
  }

  void _nextMonth() {
    AppHaptics.tap(context);
    setState(() {
      if (_selectedMonth == 12) {
        _selectedMonth = 1;
        _selectedYear++;
      } else {
        _selectedMonth++;
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final workspace = ref.watch(workspaceProvider);
    final isPersonal = workspace == WorkspaceScope.personal;
    final scopeColor = isPersonal ? const Color(0xFF0F52BA) : const Color(0xFFF59E0B);
    final reduced = AppMotion.reduced(context);

    final fyStart = currentFYStart();
    final monthlyAsync = ref.watch(monthlySummaryProvider((year: _selectedYear, month: _selectedMonth)));
    final entriesAsync = ref.watch(recentEntriesProvider(fyStart));
    const nf = InrFormat();

    final authState = ref.watch(authProvider);
    final dbUser = authState.dbUser;
    final firebaseUser = authState.firebaseUser;
    final onPaidPlan = isPaidPlan(dbUser);
    final onTrial = isTrialActive(dbUser);
    final trialDays = trialDaysRemaining(dbUser);
    final String trialStatusText;
    if (onPaidPlan) {
      trialStatusText = planLabel(dbUser) == 'LIFETIME'
          ? 'Lifetime access'
          : 'Active — renews ${planExpiry(dbUser)}';
    } else if (onTrial) {
      trialStatusText = trialDays > 0
          ? '$trialDays day${trialDays == 1 ? '' : 's'} remaining on trial'
          : 'Trial ending today';
    } else {
      trialStatusText = 'Trial ended — upgrade to keep premium features';
    }

    return Scaffold(
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        elevation: 0,
        leadingWidth: 64,
        leading: Padding(
          padding: const EdgeInsets.only(left: 16.0),
          child: Center(
            child: InkWell(
              onTap: () {
                Navigator.of(context).push(
                  MaterialPageRoute(builder: (_) => const ProfileSettingsScreen()),
                );
              },
              borderRadius: BorderRadius.circular(999),
              child: _buildHeaderAvatar(dbUser, firebaseUser),
            ),
          ),
        ),
        title: Center(
          child: InkWell(
            onTap: () {
              AppHaptics.tap(context);
              ref.read(workspaceProvider.notifier).state =
                  isPersonal ? WorkspaceScope.business : WorkspaceScope.personal;
            },
            borderRadius: BorderRadius.circular(999),
            child: AnimatedContainer(
              duration: reduced ? Duration.zero : AppMotion.base,
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
              decoration: BoxDecoration(
                color: scopeColor.withValues(alpha: 0.1),
                borderRadius: BorderRadius.circular(999),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    width: 12,
                    height: 12,
                    decoration: BoxDecoration(
                      color: scopeColor,
                      borderRadius: BorderRadius.circular(3),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Text(
                    isPersonal ? 'Personal' : 'Business',
                    style: TextStyle(
                      color: isPersonal ? const Color(0xFF0F52BA) : const Color(0xFFB45309),
                      fontWeight: FontWeight.bold,
                      fontSize: 14,
                    ),
                  ),
                  const SizedBox(width: 4),
                  Icon(
                    Icons.keyboard_arrow_down,
                    size: 16,
                    color: isPersonal ? const Color(0xFF0F52BA) : const Color(0xFFB45309),
                  ),
                ],
              ),
            ),
          ),
        ),
        actions: [
          Padding(
            padding: const EdgeInsets.only(right: 16.0),
            child: Center(
              child: InkWell(
                onTap: () {
                  AppHaptics.tap(context);
                  showModalBottomSheet(
                    context: context,
                    isScrollControlled: true,
                    backgroundColor: Colors.transparent,
                    builder: (ctx) => const AiChatSheet(),
                  );
                },
                borderRadius: BorderRadius.circular(999),
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(999),
                    border: Border.all(color: const Color(0xFFE2E2E5)),
                  ),
                  child: const Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(Icons.auto_awesome, size: 14, color: Color(0xFF7C3AED)),
                      SizedBox(width: 4),
                      Text('KOIN', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 12, color: Color(0xFF0F0F10))),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
      body: monthlyAsync.when(
        data: (monthly) {
          final workspaceData = monthly[isPersonal ? 'personal' : 'business'] ?? {'income': 0, 'expense': 0, 'net': 0};
          final net = (workspaceData['net'] as num?) ?? 0;
          final income = (workspaceData['income'] as num?) ?? 0;
          final expense = (workspaceData['expense'] as num?) ?? 0;

          // Top spend categories for this scope & month
          final byCat = (workspaceData['by_category'] as Map?) ?? {};
          final topCategories = byCat.entries
              .map((e) => (
                    name: e.key.toString(),
                    expense: ((e.value as Map)['expense'] as num? ?? 0).toDouble(),
                  ))
              .where((e) => e.expense > 0)
              .toList()
            ..sort((a, b) => b.expense.compareTo(a.expense));
          final top3 = topCategories.take(3).toList();
          final totalScopeExpense = expense.toDouble();

          return RefreshIndicator(
            onRefresh: () async {
              AppHaptics.tap(context);
              bumpDataRefresh(ref);
              ref.invalidate(monthlySummaryProvider);
              ref.invalidate(recentEntriesProvider);
              await ref.read(monthlySummaryProvider((year: _selectedYear, month: _selectedMonth)).future);
            },
            child: ListView(
              physics: const AlwaysScrollableScrollPhysics(),
              padding: const EdgeInsets.symmetric(horizontal: 16.0, vertical: 8.0),
              children: [
                // 1. Hero Net Balance Card (e2 + single subtle radial glow in scope hue)
                AnimatedContainer(
                  duration: reduced ? Duration.zero : AppMotion.slow,
                  padding: const EdgeInsets.all(24),
                  decoration: BoxDecoration(
                    gradient: RadialGradient(
                      center: Alignment.topLeft,
                      radius: 1.8,
                      colors: [
                        // Pre-blended so the surface stays opaque: a translucent stop
                        // let the coloured glow shadow bleed through the card.
                        Color.alphaBlend(scopeColor.withValues(alpha: 0.08), const Color(0xFFFFFFFF)),
                        const Color(0xFFFFFFFF),
                      ],
                    ),
                    borderRadius: BorderRadius.circular(24),
                    border: Border.all(
                      color: scopeColor.withValues(alpha: 0.28),
                      width: 1,
                    ),
                    boxShadow: [
                      ...AppDepth.e2,
                      AppDepth.glow(scopeColor, opacity: 0.16, blurRadius: 28, offset: const Offset(0, 10)),
                    ],
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Text(
                            'Net Balance',
                            style: theme.textTheme.titleMedium?.copyWith(color: const Color(0xFF64646A)),
                          ),
                          Semantics(
                            button: true,
                            label: _isObscured ? 'Show balance' : 'Hide balance',
                            child: InkWell(
                              onTap: () {
                                AppHaptics.tap(context);
                                setState(() => _isObscured = !_isObscured);
                              },
                              borderRadius: BorderRadius.circular(999),
                              child: Padding(
                                padding: const EdgeInsets.all(14),
                                child: Icon(
                                  _isObscured ? Icons.visibility_off : Icons.visibility,
                                  color: const Color(0xFF64646A),
                                  size: 20,
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 6),
                      AnimatedCount(
                        value: net,
                        obscuredText: _isObscured ? nf.format(net).replaceAll(RegExp(r'\d'), '•') : null,
                        style: theme.textTheme.headlineLarge?.copyWith(
                          fontWeight: FontWeight.bold,
                          color: const Color(0xFF0F0F10),
                        ),
                      ),
                      const SizedBox(height: 16),
                      Row(
                        children: [
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                            decoration: BoxDecoration(
                              color: const Color(0xFF059669).withValues(alpha: 0.1),
                              borderRadius: BorderRadius.circular(999),
                            ),
                            child: Row(
                              children: [
                                const Icon(Icons.arrow_upward, color: Color(0xFF059669), size: 14),
                                const SizedBox(width: 4),
                                AnimatedCount(
                                  value: income,
                                  obscuredText: _isObscured ? nf.format(income).replaceAll(RegExp(r'\d'), '•') : null,
                                  style: const TextStyle(
                                    color: Color(0xFF059669),
                                    fontWeight: FontWeight.w600,
                                    fontSize: 12,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(width: 12),
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                            decoration: BoxDecoration(
                              color: const Color(0xFFDC2626).withValues(alpha: 0.1),
                              borderRadius: BorderRadius.circular(999),
                            ),
                            child: Row(
                              children: [
                                const Icon(Icons.arrow_downward, color: Color(0xFFDC2626), size: 14),
                                const SizedBox(width: 4),
                                AnimatedCount(
                                  value: expense,
                                  obscuredText: _isObscured ? nf.format(expense).replaceAll(RegExp(r'\d'), '•') : null,
                                  style: const TextStyle(
                                    color: Color(0xFFDC2626),
                                    fontWeight: FontWeight.w600,
                                    fontSize: 12,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 20),

                // 2. Month Selector
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text(
                      DateFormat('MMMM yyyy').format(DateTime(_selectedYear, _selectedMonth)),
                      style: theme.textTheme.titleMedium,
                    ),
                    Row(
                      children: [
                        IconButton(icon: const Icon(Icons.chevron_left), onPressed: _prevMonth),
                        IconButton(icon: const Icon(Icons.chevron_right), onPressed: _nextMonth),
                      ],
                    ),
                  ],
                ),

                // Top Categories Progress Rings (when expenses exist)
                if (top3.isNotEmpty && totalScopeExpense > 0) ...[
                  const SizedBox(height: 12),
                  Container(
                    padding: const EdgeInsets.all(16),
                    decoration: BoxDecoration(
                      color: theme.cardColor,
                      borderRadius: BorderRadius.circular(18),
                      border: Border.all(color: const Color(0xFFE2E2E5)),
                      boxShadow: AppDepth.e1,
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Top Spend Share',
                          style: theme.textTheme.labelMedium?.copyWith(
                            color: const Color(0xFF64646A),
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        const SizedBox(height: 12),
                        Row(
                          children: top3.map((c) {
                            final share = (c.expense / totalScopeExpense).clamp(0.0, 1.0);
                            return Expanded(
                              child: Column(
                                children: [
                                  LedgerProgressRing(
                                    progress: share,
                                    size: 46,
                                    strokeWidth: 4,
                                    color: scopeColor,
                                    center: Text(
                                      '${(share * 100).round()}%',
                                      style: const TextStyle(
                                        fontSize: 10,
                                        fontWeight: FontWeight.w700,
                                        fontFeatures: [FontFeature.tabularFigures()],
                                      ),
                                    ),
                                  ),
                                  const SizedBox(height: 6),
                                  Text(
                                    c.name,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w600),
                                  ),
                                  Text(
                                    nf.format(c.expense),
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                      fontSize: 10,
                                      color: Color(0xFF64646A),
                                      fontFeatures: [FontFeature.tabularFigures()],
                                    ),
                                  ),
                                ],
                              ),
                            );
                          }).toList(),
                        ),
                      ],
                    ),
                  ),
                ],
                const SizedBox(height: 16),

                // 4. Trial Status (tap to upgrade unless already on a paid plan)
                Semantics(
                  button: !onPaidPlan,
                  hint: onPaidPlan ? null : 'Opens Ledger Premium plans',
                  child: GestureDetector(
                  onTap: onPaidPlan
                      ? null
                      : () {
                          AppHaptics.tap(context);
                          showModalBottomSheet(
                            context: context,
                            isScrollControlled: true,
                            backgroundColor: Colors.transparent,
                            builder: (ctx) => const PremiumUpgradeSheet(),
                          );
                        },
                  child: Container(
                  padding: const EdgeInsets.all(16),
                  decoration: BoxDecoration(
                    color: theme.cardColor,
                    border: Border.all(color: theme.colorScheme.primary.withValues(alpha: 0.25)),
                    borderRadius: BorderRadius.circular(16),
                    boxShadow: AppDepth.e1,
                  ),
                  child: Row(
                    children: [
                      Icon(Icons.workspace_premium, color: theme.colorScheme.primary),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text('Ledger Premium', style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.bold)),
                            Text(trialStatusText, style: theme.textTheme.bodySmall),
                          ],
                        ),
                      ),
                      if (!onPaidPlan) const Icon(Icons.chevron_right, color: Color(0xFF64646A)),
                    ],
                  ),
                ),
                  ),
                ),
                const SizedBox(height: 24),

                // 5. Recent Transactions
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text('Recent Transactions', style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.bold)),
                    TextButton(
                      onPressed: () {
                        AppHaptics.tap(context);
                        ref.read(dashboardTabIndexProvider.notifier).state = 2;
                      },
                      child: const Text('See all'),
                    ),
                  ],
                ),
                const SizedBox(height: 8),

                entriesAsync.when(
                  data: (entries) {
                    final recent = entries;

                    if (recent.isEmpty) {
                      return EmptyView(
                        illustration: EmptyIllustrationType.entries,
                        accentColor: scopeColor,
                        title: 'A clean slate. Log your first expense.',
                        subtitle: 'Your recent transactions will show here.',
                        action: OutlinedButton.icon(
                          onPressed: () => showModalBottomSheet(
                            context: context,
                            isScrollControlled: true,
                            backgroundColor: Colors.transparent,
                            builder: (_) => const AddEntrySheet(),
                          ),
                          icon: const Icon(Icons.add, size: 18),
                          label: const Text('Add entry'),
                        ),
                      );
                    }

                    return Column(
                      children: recent.map((e) {
                        final isIncome = e['type'] == 'income';
                        return ListTile(
                          onTap: () => showModalBottomSheet(
                            context: context,
                            isScrollControlled: true,
                            backgroundColor: Colors.transparent,
                            builder: (_) => AddEntrySheet(editingEntry: Map<String, dynamic>.from(e as Map)),
                          ),
                          leading: CircleAvatar(
                            backgroundColor: theme.colorScheme.surfaceContainerHighest,
                            child: Text(
                              ((e['category'] as String?)?.trim().isNotEmpty ?? false)
                                  ? (e['category'] as String).trim().substring(0, 1).toUpperCase()
                                  : '?',
                            ),
                          ),
                          title: Text((e['category'] ?? '').toString()),
                          subtitle: Text(e['note'] ?? ''),
                          trailing: Text(
                            '${isIncome ? '+' : '-'}${nf.format(e['amount'])}',
                            style: TextStyle(
                              color: isIncome ? const Color(0xFF059669) : const Color(0xFFDC2626),
                              fontWeight: FontWeight.bold,
                              fontFeatures: const [FontFeature.tabularFigures()],
                            ),
                          ),
                        );
                      }).toList(),
                    );
                  },
                  loading: () => const SizedBox(
                    height: 200,
                    child: LoadingView(variant: SkeletonVariant.list, itemCount: 3),
                  ),
                  error: (err, stack) => ErrorView(
                    message: 'Could not fetch recent transactions.',
                    onRetry: () => ref.invalidate(recentEntriesProvider),
                  ),
                ),
                const SizedBox(height: 100), // padding for bottom nav
              ],
            ),
          );
        },
        loading: () => const LoadingView(variant: SkeletonVariant.home),
        error: (err, stack) => ErrorView(
          message: 'Unable to connect to the backend. Please check your internet connection.',
          onRetry: () => ref.invalidate(monthlySummaryProvider),
        ),
      ),
    );
  }

  /// Header avatar: the user's photo if we have one, else their initial,
  /// else a generic fallback icon.
  Widget _buildHeaderAvatar(Map<String, dynamic>? dbUser, dynamic firebaseUser) {
    final photo = (dbUser?['profile_picture'] as String?)?.trim();
    final fallbackPhoto = firebaseUser?.photoURL as String?;
    final picture = (photo != null && photo.isNotEmpty) ? photo : fallbackPhoto;

    ImageProvider? image;
    if (picture != null && picture.isNotEmpty) {
      if (picture.startsWith('data:image')) {
        try {
          final base64Str = picture.substring(picture.indexOf(',') + 1);
          image = MemoryImage(base64Decode(base64Str));
        } catch (_) {
          image = null;
        }
      } else if (picture.startsWith('http')) {
        image = NetworkImage(picture);
      }
    }

    final name = (dbUser?['name'] as String?)?.trim().isNotEmpty == true
        ? dbUser!['name'] as String
        : (firebaseUser?.displayName as String?)?.trim();
    final email = (dbUser?['email'] as String?) ?? (firebaseUser?.email as String?);
    final initial = (name != null && name.isNotEmpty)
        ? name[0].toUpperCase()
        : (email != null && email.isNotEmpty ? email[0].toUpperCase() : null);

    return Container(
      width: 44,
      height: 44,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        border: Border.all(color: const Color(0xFFE2E2E5), width: 2),
        color: const Color(0xFFEFF3FB),
        image: image != null ? DecorationImage(image: image, fit: BoxFit.cover) : null,
      ),
      alignment: Alignment.center,
      child: image == null
          ? Text(
              initial ?? '',
              style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 18, color: Color(0xFF0F52BA)),
            )
          : null,
    );
  }
}
