import 'dart:ui';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'screens/home_screen.dart';
import '../analytics/screens/analytics_screen.dart';
import '../activity/screens/activity_screen.dart';
import '../more/screens/more_hub_screen.dart';
import 'widgets/action_choice_sheet.dart';
import '../entries/add_entry_sheet.dart';
import '../../core/providers/dashboard_tab_provider.dart';
import '../../core/utils/motion.dart';

class DashboardScreen extends ConsumerStatefulWidget {
  const DashboardScreen({super.key});

  @override
  ConsumerState<DashboardScreen> createState() => _DashboardScreenState();
}

class _DashboardScreenState extends ConsumerState<DashboardScreen> {
  bool _actionSheetOpen = false;

  @override
  Widget build(BuildContext context) {
    final currentIndex = ref.watch(dashboardTabIndexProvider);
    final reduced = AppMotion.reduced(context);

    // Android back: return to Home from other tabs; only exit from Home.
    return PopScope(
      canPop: currentIndex == 0,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) ref.read(dashboardTabIndexProvider.notifier).state = 0;
      },
      child: Scaffold(
        extendBody: true, // Content scrolls under the floating nav bar
        body: _buildBody(currentIndex),
        bottomNavigationBar: SafeArea(
          child: Padding(
            padding: const EdgeInsets.only(left: 16, right: 16, bottom: 16),
            child: Container(
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(32),
                boxShadow: AppDepth.e2,
              ),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(32),
                child: BackdropFilter(
                  filter: reduced
                      ? ImageFilter.blur(sigmaX: 0, sigmaY: 0)
                      : ImageFilter.blur(sigmaX: 20, sigmaY: 20),
                  child: Container(
                    constraints: const BoxConstraints(minHeight: 72),
                    decoration: BoxDecoration(
                      color: Colors.white.withValues(alpha: reduced ? 0.98 : 0.82),
                      borderRadius: BorderRadius.circular(32),
                      border: Border.all(
                        color: Colors.white.withValues(alpha: 0.6),
                        width: 1,
                      ),
                    ),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                      children: [
                        _buildTab(context, Icons.home_outlined, Icons.home, 'Home', 0, currentIndex),
                        _buildTab(context, Icons.analytics_outlined, Icons.analytics, 'Analytics', 1, currentIndex),
                        _buildCenterButton(context),
                        _buildTab(context, Icons.list_alt_outlined, Icons.list_alt, 'Activity', 2, currentIndex),
                        _buildTab(context, Icons.more_horiz_outlined, Icons.more_horiz, 'More', 3, currentIndex),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildCenterButton(BuildContext context) {
    final reduced = AppMotion.reduced(context);

    return Semantics(
      button: true,
      label: 'Add entry or IOU',
      hint: 'Long press to add an entry directly',
      onLongPressHint: 'Add entry',
      child: Material(
        color: Colors.transparent,
        shape: const CircleBorder(),
        child: InkResponse(
          radius: 32,
          onTap: () {
            AppHaptics.confirm(context);
            setState(() => _actionSheetOpen = true);
            showModalBottomSheet(
              context: context,
              isScrollControlled: true,
              backgroundColor: Colors.transparent,
              builder: (ctx) => const ActionChoiceSheet(),
            ).whenComplete(() {
              if (mounted) setState(() => _actionSheetOpen = false);
            });
          },
          // Shortcut: long-press skips the choice sheet and opens Add Entry.
          onLongPress: () {
            AppHaptics.confirm(context);
            showModalBottomSheet(
              context: context,
              isScrollControlled: true,
              backgroundColor: Colors.transparent,
              builder: (ctx) => const AddEntrySheet(),
            );
          },
          child: Container(
            width: 56,
            height: 56,
            decoration: BoxDecoration(
              color: const Color(0xFF18181B),
              shape: BoxShape.circle,
              boxShadow: [
                AppDepth.glow(const Color(0xFF18181B), opacity: 0.22, blurRadius: 18, offset: const Offset(0, 8)),
              ],
            ),
            child: AnimatedRotation(
              turns: _actionSheetOpen ? 0.125 : 0.0,
              duration: reduced ? Duration.zero : AppMotion.base,
              curve: AppMotion.easeOut,
              child: const Icon(Icons.add, color: Color(0xFFFAFAFA), size: 28),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildTab(
    BuildContext context,
    IconData unselected,
    IconData selected,
    String label,
    int index,
    int currentIndex,
  ) {
    final isSelected = currentIndex == index;
    final theme = Theme.of(context);
    final reduced = AppMotion.reduced(context);

    return Semantics(
      button: true,
      selected: isSelected,
      label: label,
      excludeSemantics: true,
      child: InkResponse(
        radius: 36,
        onTap: () {
          if (!isSelected) AppHaptics.tap(context);
          ref.read(dashboardTabIndexProvider.notifier).state = index;
        },
        child: SizedBox(
          width: 64,
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 8),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                AnimatedContainer(
                  duration: reduced ? Duration.zero : AppMotion.base,
                  curve: AppMotion.easeOut,
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 4),
                  decoration: BoxDecoration(
                    color: isSelected
                        ? theme.colorScheme.primary.withValues(alpha: 0.10)
                        : Colors.transparent,
                    borderRadius: BorderRadius.circular(999),
                  ),
                  child: AnimatedScale(
                    scale: isSelected ? 1.08 : 1.0,
                    duration: reduced ? Duration.zero : AppMotion.base,
                    curve: reduced ? Curves.linear : AppMotion.pop,
                    child: Icon(
                      isSelected ? selected : unselected,
                      color: isSelected ? theme.colorScheme.primary : const Color(0xFF64646A),
                      size: 24,
                    ),
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 10,
                    color: isSelected ? theme.colorScheme.primary : const Color(0xFF64646A),
                    fontWeight: isSelected ? FontWeight.w700 : FontWeight.w500,
                    letterSpacing: 0.2,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  // Tabs stay alive once visited, so switching back keeps scroll position,
  // search text and filters instead of rebuilding the screen. Unvisited tabs
  // aren't built until first opened.
  final Set<int> _visited = {0};
  static const _tabs = <Widget>[HomeScreen(), AnalyticsScreen(), ActivityScreen(), MoreHubScreen()];

  Widget _buildBody(int currentIndex) {
    final index = (currentIndex >= 0 && currentIndex < _tabs.length) ? currentIndex : 0;
    _visited.add(index);
    return IndexedStack(
      index: index,
      children: [
        for (var i = 0; i < _tabs.length; i++)
          _visited.contains(i) ? TickerMode(enabled: i == index, child: _tabs[i]) : const SizedBox.shrink(),
      ],
    );
  }

}
