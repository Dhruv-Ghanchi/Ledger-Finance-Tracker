import 'package:flutter/material.dart';
import 'package:fl_chart/fl_chart.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import '../../../core/utils/formatters.dart';
import '../../../core/utils/motion.dart';
import '../../../core/providers/workspace_provider.dart';
import '../../../core/providers/data_providers.dart';
import '../../../core/utils/fy.dart';
import '../../../core/widgets/animated_count.dart';
import '../../../core/widgets/state_views.dart';
import '../../entries/add_entry_sheet.dart';

class AnalyticsScreen extends ConsumerStatefulWidget {
  const AnalyticsScreen({super.key});

  @override
  ConsumerState<AnalyticsScreen> createState() => _AnalyticsScreenState();
}

class _AnalyticsScreenState extends ConsumerState<AnalyticsScreen> {
  int _selectedMonth = DateTime.now().month;
  // Financial year being viewed (Apr..Mar). The calendar year of the selected
  // month follows from it, so Jan-Mar land in the FY's second year.
  int _fyStart = currentFYStart();
  int get _selectedYear => _selectedMonth >= 4 ? _fyStart : _fyStart + 1;

  int _touchedBarGroupIndex = -1;
  int _touchedPieIndex = -1;
  int _touchedDailySpotIndex = -1;

  final nf = const InrFormat();

  @override
  Widget build(BuildContext context) {
    final workspace = ref.watch(workspaceProvider);
    final isPersonal = workspace == WorkspaceScope.personal;
    final accentColor = isPersonal ? const Color(0xFF0F52BA) : const Color(0xFFF59E0B);
    final theme = Theme.of(context);
    final fyStart = _fyStart;

    final monthlyAsync = ref.watch(monthlySummaryProvider((year: _selectedYear, month: _selectedMonth)));
    final yearlyAsync = ref.watch(yearlySummaryProvider(fyStart));
    final debtsAsync = ref.watch(debtsProvider);
    final entriesAsync = ref.watch(entriesProvider(fyStart));

    return Scaffold(
      backgroundColor: theme.scaffoldBackgroundColor,
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        elevation: 0,
        title: Text(
          'Analytics',
          style: theme.textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.bold),
        ),
        actions: [
          // Month Selector
          InkWell(
            onTap: () {
              AppHaptics.tap(context);
              showModalBottomSheet(
                context: context,
                backgroundColor: Colors.transparent,
                builder: (context) {
                  var sheetFy = _fyStart;
                  return StatefulBuilder(
                    builder: (context, setSheet) => Container(
                      height: 440,
                      decoration: const BoxDecoration(
                        color: Colors.white,
                        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
                      ),
                      child: Column(
                        children: [
                          const SizedBox(height: 16),
                          Container(
                            width: 40,
                            height: 4,
                            decoration: BoxDecoration(
                              color: const Color(0xFFE2E2E5),
                              borderRadius: BorderRadius.circular(2),
                            ),
                          ),
                          const SizedBox(height: 24),
                          const Text('Select Month', style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
                          const SizedBox(height: 12),
                          SizedBox(
                            height: 48,
                            child: ListView(
                              scrollDirection: Axis.horizontal,
                              padding: const EdgeInsets.symmetric(horizontal: 24),
                              children: [
                                for (final fy in recentFYs())
                                  Padding(
                                    padding: const EdgeInsets.only(right: 8),
                                    child: ChoiceChip(
                                      label: Text(fyLabel(fy)),
                                      selected: fy == sheetFy,
                                      onSelected: (_) {
                                        AppHaptics.tap(context);
                                        setSheet(() => sheetFy = fy);
                                      },
                                    ),
                                  ),
                              ],
                            ),
                          ),
                          const SizedBox(height: 12),
                          Expanded(
                            child: GridView.builder(
                              padding: const EdgeInsets.symmetric(horizontal: 24),
                              gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                                crossAxisCount: 3,
                                childAspectRatio: 2.5,
                                crossAxisSpacing: 12,
                                mainAxisSpacing: 12,
                              ),
                              itemCount: 12,
                              itemBuilder: (context, index) {
                                final m = fyMonths(sheetFy)[index];
                                final isSelected = sheetFy == _fyStart && m.month == _selectedMonth;
                                return Semantics(
                                  button: true,
                                  selected: isSelected,
                                  child: InkWell(
                                    borderRadius: BorderRadius.circular(12),
                                    onTap: () {
                                      AppHaptics.tap(context);
                                      setState(() {
                                        _fyStart = sheetFy;
                                        _selectedMonth = m.month;
                                        _touchedPieIndex = -1;
                                        _touchedDailySpotIndex = -1;
                                        _touchedBarGroupIndex = -1;
                                      });
                                      Navigator.pop(context);
                                    },
                                    child: Container(
                                      alignment: Alignment.center,
                                      decoration: BoxDecoration(
                                        color: isSelected ? const Color(0xFF121316) : const Color(0xFFF4F4F5),
                                        borderRadius: BorderRadius.circular(12),
                                      ),
                                      child: Text(
                                        DateFormat("MMM ''yy").format(DateTime(m.year, m.month)),
                                        style: TextStyle(
                                          fontWeight: isSelected ? FontWeight.bold : FontWeight.w500,
                                          color: isSelected ? Colors.white : const Color(0xFF18181B),
                                        ),
                                      ),
                                    ),
                                  ),
                                );
                              },
                            ),
                          ),
                        ],
                      ),
                    ),
                  );
                },
              );
            },
            borderRadius: BorderRadius.circular(8),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8.0, vertical: 4.0),
              child: Row(
                children: [
                  Text(
                    DateFormat("MMM ''yy").format(DateTime(_selectedYear, _selectedMonth)),
                    style: theme.textTheme.bodyMedium?.copyWith(fontWeight: FontWeight.w600),
                  ),
                  const Icon(Icons.arrow_drop_down, color: Color(0xFF64646A)),
                ],
              ),
            ),
          ),
          const SizedBox(width: 16),
        ],
      ),
      body: monthlyAsync.when(
        loading: () => const LoadingView(variant: SkeletonVariant.analytics),
        error: (err, stack) => ErrorView(
          message: 'Unable to connect to the backend. Please check your internet connection.',
          onRetry: () => ref.invalidate(monthlySummaryProvider),
        ),
        data: (monthly) {
          return yearlyAsync.when(
            loading: () => const LoadingView(variant: SkeletonVariant.analytics),
            error: (err, stack) => ErrorView(
              message: 'Failed to load yearly trends.',
              onRetry: () => ref.invalidate(yearlySummaryProvider),
            ),
            data: (yearly) {
              return debtsAsync.when(
                loading: () => const LoadingView(variant: SkeletonVariant.analytics),
                error: (err, stack) => ErrorView(
                  message: 'Failed to load debts.',
                  onRetry: () => ref.invalidate(debtsProvider),
                ),
                data: (debtsList) {
                  final entries = entriesAsync.valueOrNull ?? const <dynamic>[];
                  return _buildDashboard(
                    context,
                    monthly,
                    yearly,
                    debtsList,
                    entries,
                    accentColor,
                    isPersonal,
                  );
                },
              );
            },
          );
        },
      ),
    );
  }

  Widget _buildDashboard(
    BuildContext context,
    Map<String, dynamic> monthly,
    Map<String, dynamic> yearly,
    List<dynamic> debtsList,
    List<dynamic> entries,
    Color accentColor,
    bool isPersonal,
  ) {
    final reduced = AppMotion.reduced(context);
    final fyStart = _fyStart;
    final fyMonthList = fyMonths(fyStart);
    final fyIdx = fyMonthList.indexWhere((m) => m.year == _selectedYear && m.month == _selectedMonth);
    final fyProgress = fyIdx >= 0 ? (fyIdx + 1) / 12.0 : 1.0;

    // 1. Compute KPIs
    final totals = monthly['totals'] ?? {'income': 0, 'expense': 0, 'net': 0};
    final personal = monthly['personal'] ?? {'income': 0, 'expense': 0, 'net': 0};
    final business = monthly['business'] ?? {'income': 0, 'expense': 0, 'net': 0};
    final yearlyTotals = yearly['totals'] ?? {'total_income': 0, 'total_expense': 0, 'total_net': 0, 'personal_net': 0, 'business_net': 0};

    final pendingDebts = debtsList.where((d) => d['status'] == 'pending').toList();
    final totalToPay = pendingDebts.where((d) => d['type'] == 'to_pay').fold(0.0, (sum, item) => sum + (item['amount'] ?? 0.0));
    final totalToCollect = pendingDebts.where((d) => d['type'] == 'to_collect').fold(0.0, (sum, item) => sum + (item['amount'] ?? 0.0));

    // 2. Bar Data (Monthly Income vs Expense)
    final rows = (yearly['rows'] as List<dynamic>?) ?? [];
    final barGroups = <BarChartGroupData>[];
    double maxBarValue = 0;

    for (int i = 0; i < rows.length; i++) {
      final r = rows[i];
      final inc = (r['total_income'] ?? 0).toDouble();
      final exp = (r['total_expense'] ?? 0).toDouble();
      if (inc > maxBarValue) maxBarValue = inc;
      if (exp > maxBarValue) maxBarValue = exp;

      final isTouched = _touchedBarGroupIndex == i;
      final dimOthers = _touchedBarGroupIndex != -1 && !isTouched;
      final rodAlpha = dimOthers ? 0.4 : 1.0;

      barGroups.add(
        BarChartGroupData(
          x: i,
          barRods: [
            BarChartRodData(
              toY: inc,
              color: const Color(0xFF059669).withValues(alpha: rodAlpha),
              width: isTouched ? 11 : 8,
              borderRadius: const BorderRadius.only(topLeft: Radius.circular(2), topRight: Radius.circular(2)),
            ),
            BarChartRodData(
              toY: exp,
              color: const Color(0xFFDC2626).withValues(alpha: rodAlpha),
              width: isTouched ? 11 : 8,
              borderRadius: const BorderRadius.only(topLeft: Radius.circular(2), topRight: Radius.circular(2)),
            ),
          ],
        ),
      );
    }

    // 3. Pie Data
    final catMap = <String, double>{};
    void pushCat(Map<String, dynamic>? obj) {
      if (obj == null) return;
      obj.forEach((k, v) {
        final exp = (v['expense'] ?? 0).toDouble();
        if (exp > 0) catMap[k] = (catMap[k] ?? 0) + exp;
      });
    }
    pushCat(monthly['personal']?['by_category']);
    pushCat(monthly['business']?['by_category']);

    final sortedCats = catMap.entries.toList()..sort((a, b) => b.value.compareTo(a.value));
    final topCats = sortedCats.take(8).toList();
    final totalPieSpend = topCats.fold(0.0, (acc, e) => acc + e.value);
    const pieColors = [
      Color(0xFF0F52BA),
      Color(0xFF059669),
      Color(0xFFF59E0B),
      Color(0xFFDC2626),
      Color(0xFF7C3AED),
      Color(0xFF0891B2),
      Color(0xFFDB2777),
      Color(0xFF65A30D),
    ];

    final pieSections = <PieChartSectionData>[];
    for (int i = 0; i < topCats.length; i++) {
      final isTouched = i == _touchedPieIndex;
      pieSections.add(
        PieChartSectionData(
          color: pieColors[i % pieColors.length],
          value: topCats[i].value,
          title: '',
          radius: isTouched ? 43 : 35,
        ),
      );
    }

    final safePieIndex = (_touchedPieIndex >= 0 && _touchedPieIndex < topCats.length) ? _touchedPieIndex : -1;
    final pieCenterValue = safePieIndex >= 0 ? topCats[safePieIndex].value : totalPieSpend;
    final pieCenterTitle = safePieIndex >= 0 ? topCats[safePieIndex].key : 'Total';
    final pieCenterShare = totalPieSpend > 0
        ? '${((pieCenterValue / totalPieSpend) * 100).round()}%'
        : '0%';

    // 4. Daily Net spots for selected month
    final daysInMonth = DateUtils.getDaysInMonth(_selectedYear, _selectedMonth);
    final dailyTotals = List<double>.filled(daysInMonth, 0.0);
    for (final raw in entries) {
      final m = raw as Map;
      final dateStr = (m['date'] ?? '').toString();
      final dt = DateTime.tryParse(dateStr);
      if (dt != null && dt.year == _selectedYear && dt.month == _selectedMonth) {
        final amt = ((m['amount'] as num?) ?? 0).toDouble();
        final signed = m['type'] == 'income' ? amt : -amt;
        dailyTotals[dt.day - 1] += signed;
      }
    }
    final dailySpots = <FlSpot>[];
    double minDaily = 0;
    double maxDaily = 0;
    for (int d = 0; d < daysInMonth; d++) {
      final val = dailyTotals[d];
      if (val < minDaily) minDaily = val;
      if (val > maxDaily) maxDaily = val;
      dailySpots.add(FlSpot((d + 1).toDouble(), val));
    }

    final activeDailyIndex = (_touchedDailySpotIndex >= 0 && _touchedDailySpotIndex < daysInMonth)
        ? _touchedDailySpotIndex
        : daysInMonth - 1;
    final activeDailyVal = dailyTotals[activeDailyIndex];

    // 5. Yearly Net Trend spots
    final lineSpots = <FlSpot>[];
    double minNet = 0;
    double maxNet = 0;
    for (int i = 0; i < rows.length; i++) {
      final net = (rows[i]['total_net'] ?? 0).toDouble();
      if (net < minNet) minNet = net;
      if (net > maxNet) maxNet = net;
      lineSpots.add(FlSpot(i.toDouble(), net));
    }

    return RefreshIndicator(
      onRefresh: () async {
        AppHaptics.tap(context);
        bumpDataRefresh(ref);
        ref.invalidate(monthlySummaryProvider);
        ref.invalidate(yearlySummaryProvider);
        ref.invalidate(debtsProvider);
        ref.invalidate(entriesProvider);
        await ref.read(yearlySummaryProvider(fyStart).future);
      },
      child: SingleChildScrollView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.only(left: 16, right: 16, bottom: 120),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // KPI Carousel
            SizedBox(
              height: 112,
              child: ListView(
                scrollDirection: Axis.horizontal,
                clipBehavior: Clip.none,
                children: [
                  _buildKpiCard('Total Income', totals['income'], 'Month · all', context),
                  _buildKpiCard('Total Expense', totals['expense'], 'Month · all', context),
                  _buildKpiCard('Net · Personal', personal['net'], 'FY: ${nf.format(yearlyTotals['personal_net'])}', context, tone: const Color(0xFF0F52BA)),
                  _buildKpiCard('Net · Business', business['net'], 'FY: ${nf.format(yearlyTotals['business_net'])}', context, tone: const Color(0xFFB45309)),
                  _buildKpiCard('To Collect', totalToCollect, 'Pending IOUs', context, tone: const Color(0xFF0F52BA)),
                  _buildKpiCard('To Pay', totalToPay, 'Pending IOUs', context, tone: const Color(0xFFB45309)),
                ],
              ),
            ),
            const SizedBox(height: 28),

            // Daily Net Scrubbable Area Chart (Selected Month)
            _buildChartContainer(
              title: 'Daily Net Flow',
              subtitle: '${DateFormat('MMMM').format(DateTime(_selectedYear, _selectedMonth))} $_selectedYear',
              trailing: Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                decoration: BoxDecoration(
                  color: const Color(0xFFF4F4F5),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Text(
                  'Day ${activeDailyIndex + 1}: ${formatINR(activeDailyVal, sign: true)}',
                  style: const TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w700,
                    fontFeatures: [FontFeature.tabularFigures()],
                  ),
                ),
              ),
              height: 200,
              child: LineChart(
                LineChartData(
                  minX: 1,
                  maxX: daysInMonth.toDouble(),
                  minY: minDaily < 0 ? -niceAxisMax(-minDaily * 1.1) : 0,
                  maxY: maxDaily > 0 ? niceAxisMax(maxDaily * 1.1) : 1000,
                  lineTouchData: LineTouchData(
                    enabled: true,
                    handleBuiltInTouches: true,
                    touchCallback: (event, response) {
                      final idx = response?.lineBarSpots?.firstOrNull?.spotIndex ?? -1;
                      if (idx != -1 && idx != _touchedDailySpotIndex) {
                        AppHaptics.tap(context);
                        setState(() => _touchedDailySpotIndex = idx);
                      } else if (event is FlTapUpEvent || event is FlPanEndEvent) {
                        setState(() => _touchedDailySpotIndex = -1);
                      }
                    },
                    getTouchedSpotIndicator: (barData, spotIndexes) {
                      return spotIndexes.map((idx) {
                        return TouchedSpotIndicatorData(
                          FlLine(color: accentColor.withValues(alpha: 0.45), strokeWidth: 1.5, dashArray: [4, 4]),
                          FlDotData(
                            show: true,
                            getDotPainter: (spot, percent, bar, index) => FlDotCirclePainter(
                              radius: 6,
                              color: accentColor,
                              strokeWidth: 3,
                              strokeColor: accentColor.withValues(alpha: 0.28),
                            ),
                          ),
                        );
                      }).toList();
                    },
                    touchTooltipData: LineTouchTooltipData(
                      getTooltipColor: (_) => const Color(0xFF18181B),
                      getTooltipItems: (spots) => spots.map((s) {
                        return LineTooltipItem(
                          'Day ${s.x.toInt()}\n${formatINR(s.y, sign: true)}',
                          const TextStyle(color: Colors.white, fontSize: 11, fontWeight: FontWeight.w600),
                        );
                      }).toList(),
                    ),
                  ),
                  gridData: FlGridData(
                    show: true,
                    drawVerticalLine: false,
                    horizontalInterval: ((maxDaily - minDaily) / 3) > 0 ? ((maxDaily - minDaily) / 3) : 500,
                    getDrawingHorizontalLine: (value) => const FlLine(color: Color(0xFFE4E4E7), strokeWidth: 1, dashArray: [4, 4]),
                  ),
                  titlesData: FlTitlesData(
                    bottomTitles: AxisTitles(
                      sideTitles: SideTitles(
                        showTitles: true,
                        interval: 7,
                        getTitlesWidget: (v, _) => Padding(
                          padding: const EdgeInsets.only(top: 6),
                          child: Text('${v.toInt()}', style: const TextStyle(fontSize: 10, color: Color(0xFF71717A))),
                        ),
                      ),
                    ),
                    leftTitles: AxisTitles(
                      sideTitles: SideTitles(
                        showTitles: true,
                        reservedSize: 40,
                        getTitlesWidget: (v, _) => v == 0
                            ? const SizedBox()
                            : Text(axisTick(v), style: const TextStyle(fontSize: 10, color: Color(0xFF71717A))),
                      ),
                    ),
                    topTitles: const AxisTitles(sideTitles: SideTitles(showTitles: false)),
                    rightTitles: const AxisTitles(sideTitles: SideTitles(showTitles: false)),
                  ),
                  borderData: FlBorderData(show: false),
                  lineBarsData: [
                    LineChartBarData(
                      spots: dailySpots,
                      isCurved: true,
                      preventCurveOverShooting: true,
                      color: accentColor,
                      barWidth: 2,
                      dotData: const FlDotData(show: false),
                      belowBarData: BarAreaData(
                        show: true,
                        gradient: LinearGradient(
                          begin: Alignment.topCenter,
                          end: Alignment.bottomCenter,
                          colors: [
                            accentColor.withValues(alpha: 0.22),
                            accentColor.withValues(alpha: 0.0),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
                duration: reduced ? Duration.zero : AppMotion.slow,
                curve: AppMotion.easeOut,
              ),
            ),
            const SizedBox(height: 24),

            // Bar Chart: Income vs Expense
            _buildChartContainer(
              title: 'Monthly Income vs Expense',
              subtitle: fyLabel(fyStart),
              height: 250,
              child: BarChart(
                BarChartData(
                  alignment: BarChartAlignment.spaceAround,
                  maxY: niceAxisMax(maxBarValue * 1.1),
                  barTouchData: BarTouchData(
                    enabled: true,
                    touchCallback: (event, response) {
                      final idx = response?.spot?.touchedBarGroupIndex ?? -1;
                      if (!event.isInterestedForInteractions) {
                        if (_touchedBarGroupIndex != -1) {
                          setState(() => _touchedBarGroupIndex = -1);
                        }
                        return;
                      }
                      if (idx != -1 && idx != _touchedBarGroupIndex) {
                        AppHaptics.tap(context);
                        setState(() => _touchedBarGroupIndex = idx);
                      }
                    },
                    touchTooltipData: BarTouchTooltipData(
                      getTooltipColor: (_) => const Color(0xFF18181B),
                      getTooltipItem: (group, groupIndex, rod, rodIndex) {
                        final label = rodIndex == 0 ? 'Income' : 'Expense';
                        return BarTooltipItem(
                          '$label\n${nf.format(rod.toY)}',
                          const TextStyle(color: Colors.white, fontSize: 11, fontWeight: FontWeight.w600),
                        );
                      },
                    ),
                  ),
                  titlesData: FlTitlesData(
                    show: true,
                    bottomTitles: AxisTitles(
                      sideTitles: SideTitles(
                        showTitles: true,
                        getTitlesWidget: (value, meta) {
                          if (value < 0 || value >= rows.length) return const SizedBox();
                          final m = rows[value.toInt()]['month'] as int;
                          final date = DateTime(2024, m);
                          return Padding(
                            padding: const EdgeInsets.only(top: 8),
                            child: Text(DateFormat('MMM').format(date), style: const TextStyle(fontSize: 10, color: Color(0xFF71717A))),
                          );
                        },
                        reservedSize: 28,
                      ),
                    ),
                    leftTitles: AxisTitles(
                      sideTitles: SideTitles(
                        showTitles: true,
                        reservedSize: 40,
                        getTitlesWidget: (value, meta) {
                          if (value == 0) return const SizedBox();
                          return Text(axisTick(value), style: const TextStyle(fontSize: 10, color: Color(0xFF71717A)));
                        },
                      ),
                    ),
                    topTitles: const AxisTitles(sideTitles: SideTitles(showTitles: false)),
                    rightTitles: const AxisTitles(sideTitles: SideTitles(showTitles: false)),
                  ),
                  gridData: FlGridData(
                    show: true,
                    drawVerticalLine: false,
                    horizontalInterval: maxBarValue / 4 > 0 ? maxBarValue / 4 : 1,
                    getDrawingHorizontalLine: (value) => const FlLine(color: Color(0xFFE4E4E7), strokeWidth: 1, dashArray: [4, 4]),
                  ),
                  borderData: FlBorderData(show: false),
                  barGroups: barGroups,
                ),
                duration: reduced ? Duration.zero : AppMotion.slow,
                curve: AppMotion.easeOut,
              ),
            ),
            const SizedBox(height: 24),

            // Pie Chart: Categories with Stack center animated count
            _buildChartContainer(
              title: 'Expense by Category',
              subtitle: '${DateFormat('MMMM').format(DateTime(2024, _selectedMonth))} $_selectedYear',
              height: topCats.isEmpty ? 220 : 370,
              child: topCats.isEmpty
                  ? EmptyView(
                      illustration: EmptyIllustrationType.analytics,
                      accentColor: accentColor,
                      title: 'Charts need a few entries to draw.',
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
                    )
                  : Column(
                      children: [
                        SizedBox(
                          height: 196,
                          child: Stack(
                            alignment: Alignment.center,
                            children: [
                              PieChart(
                                PieChartData(
                                  sectionsSpace: 2,
                                  centerSpaceRadius: 54,
                                  sections: pieSections,
                                  pieTouchData: PieTouchData(
                                    enabled: true,
                                    touchCallback: (event, response) {
                                      if (!event.isInterestedForInteractions || response == null || response.touchedSection == null) {
                                        if (_touchedPieIndex != -1) {
                                          setState(() => _touchedPieIndex = -1);
                                        }
                                        return;
                                      }
                                      final idx = response.touchedSection!.touchedSectionIndex;
                                      if (idx != _touchedPieIndex && idx >= 0) {
                                        AppHaptics.tap(context);
                                        setState(() => _touchedPieIndex = idx);
                                      }
                                    },
                                  ),
                                ),
                                duration: reduced ? Duration.zero : AppMotion.base,
                                curve: AppMotion.easeOut,
                              ),
                              IgnorePointer(
                                child: SizedBox(
                                  width: 94,
                                  child: Column(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Text(
                                        pieCenterTitle,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: const TextStyle(fontSize: 10, color: Color(0xFF64646A), fontWeight: FontWeight.w600),
                                      ),
                                      const SizedBox(height: 2),
                                      FittedBox(
                                        fit: BoxFit.scaleDown,
                                        child: AnimatedCount(
                                          value: pieCenterValue,
                                          compact: true,
                                          style: const TextStyle(fontSize: 13, fontWeight: FontWeight.bold),
                                        ),
                                      ),
                                      Text(
                                        pieCenterShare,
                                        style: const TextStyle(fontSize: 10, color: Color(0xFF64646A)),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(height: 16),
                        ...List.generate(topCats.length, (i) {
                          final active = i == safePieIndex;
                          return Padding(
                            padding: const EdgeInsets.only(bottom: 8.0),
                            child: Row(
                              children: [
                                Container(
                                  width: 8,
                                  height: 8,
                                  decoration: BoxDecoration(
                                    color: pieColors[i % pieColors.length],
                                    borderRadius: BorderRadius.circular(2),
                                  ),
                                ),
                                const SizedBox(width: 8),
                                Expanded(
                                  child: Text(
                                    topCats[i].key,
                                    style: TextStyle(
                                      fontSize: 13,
                                      fontWeight: active ? FontWeight.w700 : FontWeight.normal,
                                    ),
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ),
                                Text(
                                  nf.format(topCats[i].value),
                                  style: const TextStyle(
                                    fontSize: 13,
                                    fontWeight: FontWeight.w600,
                                    fontFeatures: [FontFeature.tabularFigures()],
                                  ),
                                ),
                              ],
                            ),
                          );
                        }),
                      ],
                    ),
            ),
            const SizedBox(height: 24),

            // Spline Area Chart: Yearly Net Trend + FY progress ring
            _buildChartContainer(
              title: 'Net Trend',
              subtitle: fyLabel(fyStart),
              trailing: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  LedgerProgressRing(
                    progress: fyProgress,
                    size: 34,
                    strokeWidth: 3,
                    color: accentColor,
                    center: Text(
                      '${(fyProgress * 12).round()}',
                      style: const TextStyle(fontSize: 10, fontWeight: FontWeight.bold),
                    ),
                  ),
                  const SizedBox(width: 6),
                  const Text('FY mo', style: TextStyle(fontSize: 10, color: Color(0xFF64646A))),
                ],
              ),
              height: 220,
              child: LineChart(
                LineChartData(
                  lineTouchData: LineTouchData(
                    enabled: true,
                    touchTooltipData: LineTouchTooltipData(
                      getTooltipColor: (_) => const Color(0xFF18181B),
                      getTooltipItems: (spots) => spots.map((s) {
                        final idx = s.x.toInt();
                        final lbl = (idx >= 0 && idx < rows.length)
                            ? DateFormat('MMM').format(DateTime(2024, rows[idx]['month'] as int))
                            : '';
                        return LineTooltipItem(
                          '$lbl: ${formatINR(s.y, sign: true)}',
                          const TextStyle(color: Colors.white, fontSize: 11, fontWeight: FontWeight.w600),
                        );
                      }).toList(),
                    ),
                  ),
                  gridData: FlGridData(
                    show: true,
                    drawVerticalLine: false,
                    horizontalInterval: ((maxNet - minNet) / 4) > 0 ? ((maxNet - minNet) / 4) : 1,
                    getDrawingHorizontalLine: (value) => const FlLine(color: Color(0xFFE4E4E7), strokeWidth: 1, dashArray: [4, 4]),
                  ),
                  titlesData: FlTitlesData(
                    show: true,
                    bottomTitles: AxisTitles(
                      sideTitles: SideTitles(
                        showTitles: true,
                        getTitlesWidget: (value, meta) {
                          if (value < 0 || value >= rows.length) return const SizedBox();
                          final m = rows[value.toInt()]['month'] as int;
                          final date = DateTime(2024, m);
                          return Padding(
                            padding: const EdgeInsets.only(top: 8),
                            child: Text(DateFormat('MMM').format(date), style: const TextStyle(fontSize: 10, color: Color(0xFF71717A))),
                          );
                        },
                        reservedSize: 28,
                      ),
                    ),
                    leftTitles: AxisTitles(
                      sideTitles: SideTitles(
                        showTitles: true,
                        reservedSize: 40,
                        getTitlesWidget: (value, meta) {
                          if (value == 0) return const SizedBox();
                          return Text(axisTick(value), style: const TextStyle(fontSize: 10, color: Color(0xFF71717A)));
                        },
                      ),
                    ),
                    topTitles: const AxisTitles(sideTitles: SideTitles(showTitles: false)),
                    rightTitles: const AxisTitles(sideTitles: SideTitles(showTitles: false)),
                  ),
                  borderData: FlBorderData(show: false),
                  minX: 0,
                  maxX: rows.isNotEmpty ? (rows.length - 1).toDouble() : 0,
                  minY: minNet < 0 ? -niceAxisMax(-minNet * 1.1) : 0,
                  maxY: maxNet > 0 ? niceAxisMax(maxNet * 1.1) : 0,
                  lineBarsData: [
                    LineChartBarData(
                      spots: lineSpots,
                      isCurved: true,
                      color: const Color(0xFF09090B),
                      barWidth: 2,
                      isStrokeCapRound: true,
                      dotData: FlDotData(
                        show: true,
                        getDotPainter: (spot, percent, barData, index) => FlDotCirclePainter(
                          radius: 3,
                          color: const Color(0xFF09090B),
                          strokeWidth: 0,
                        ),
                      ),
                      belowBarData: BarAreaData(
                        show: true,
                        gradient: LinearGradient(
                          begin: Alignment.topCenter,
                          end: Alignment.bottomCenter,
                          colors: [
                            accentColor.withValues(alpha: 0.2),
                            accentColor.withValues(alpha: 0.0),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
                duration: reduced ? Duration.zero : AppMotion.slow,
                curve: AppMotion.easeOut,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildKpiCard(String label, dynamic value, String sub, BuildContext context, {Color? tone}) {
    final valNum = (value is num) ? value : double.tryParse(value?.toString() ?? '0') ?? 0;
    return Container(
      width: 148,
      margin: const EdgeInsets.only(right: 12),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Theme.of(context).cardColor,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: const Color(0xFFE2E2E5)),
        boxShadow: AppDepth.e1,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            label,
            style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w600, color: Color(0xFF71717A), letterSpacing: 0.5),
          ),
          const Spacer(),
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: AnimatedCount(
              value: valNum,
              style: TextStyle(
                fontSize: 20,
                fontWeight: FontWeight.bold,
                color: tone ?? Theme.of(context).textTheme.bodyLarge?.color,
              ),
            ),
          ),
          const SizedBox(height: 4),
          Text(
            sub,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontSize: 10, color: Color(0xFFA1A1AA), fontFamily: 'JetBrains Mono'),
          ),
        ],
      ),
    );
  }

  Widget _buildChartContainer({
    required String title,
    required String subtitle,
    required double height,
    required Widget child,
    Widget? trailing,
  }) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: Theme.of(context).cardColor,
        borderRadius: BorderRadius.circular(20),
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
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(title, style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w600, color: Color(0xFF71717A), letterSpacing: 0.5)),
                    const SizedBox(height: 4),
                    Text(subtitle, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
                  ],
                ),
              ),
              ?trailing,
            ],
          ),
          const SizedBox(height: 20),
          SizedBox(height: height, child: child),
        ],
      ),
    );
  }
}
