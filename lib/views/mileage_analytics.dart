import 'dart:math' as math;
import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import '../models.dart';
import '../providers.dart';
import 'mileage_view.dart' show computeTripStats;

enum ExpenseChartFilter { fuel, service, combined }

enum MileageTimeRange {
  last30Days('30D'),
  last3Months('3M'),
  last6Months('6M'),
  thisYear('This Year'),
  allTime('All');

  final String label;
  const MileageTimeRange(this.label);
}

class MonthlyExpenseData {
  final int year;
  final int month; // 1..12
  final double fuelAmount;
  final double serviceAmount;

  const MonthlyExpenseData({
    required this.year,
    required this.month,
    required this.fuelAmount,
    required this.serviceAmount,
  });

  double get totalAmount => fuelAmount + serviceAmount;

  double amountFor(ExpenseChartFilter filter) {
    switch (filter) {
      case ExpenseChartFilter.fuel:
        return fuelAmount;
      case ExpenseChartFilter.service:
        return serviceAmount;
      case ExpenseChartFilter.combined:
        return totalAmount;
    }
  }
}

class MileageTrendPoint {
  final DateTime date;
  final String rawDate;
  final double distanceKm;
  final double fuelLiters;
  final double mileage;

  const MileageTrendPoint({
    required this.date,
    required this.rawDate,
    required this.distanceKm,
    required this.fuelLiters,
    required this.mileage,
  });
}

class MileageTrendSummary {
  final double? latest;
  final double? previous;
  final double? weightedAverage;
  final double? highest;
  final double? lowest;
  final double? changePercent;

  const MileageTrendSummary({
    required this.latest,
    required this.previous,
    required this.weightedAverage,
    required this.highest,
    required this.lowest,
    required this.changePercent,
  });
}

/// Chronological comparator matching [FuelNotifier._compareFuel].
int compareFuelChronological(FuelEntry a, FuelEntry b) {
  final byDate = a.date.compareTo(b.date);
  if (byDate != 0) return byDate;
  if (!a.hasOdometer || !b.hasOdometer) return 0;
  return a.odometer.compareTo(b.odometer);
}

/// Returns all distinct years present in [fuel] and [service] (plus [now.year]),
/// sorted descending.
List<int> availableExpenseYears(
  List<FuelEntry> fuel,
  List<ServiceEntry> service, {
  DateTime? now,
}) {
  final current = (now ?? DateTime.now()).year;
  final years = <int>{current};
  for (final e in fuel) {
    final d = DateTime.tryParse(e.date);
    if (d != null) years.add(d.year);
  }
  for (final s in service) {
    final d = DateTime.tryParse(s.date);
    if (d != null) years.add(d.year);
  }
  final sorted = years.toList()..sort((a, b) => b.compareTo(a));
  return sorted;
}

/// Builds 12 [MonthlyExpenseData] entries (Jan..Dec) for [year], including
/// months with zero expenses.
List<MonthlyExpenseData> computeMonthlyExpenses(
  List<FuelEntry> fuel,
  List<ServiceEntry> service,
  int year,
) {
  final fuelByMonth = List<double>.filled(12, 0);
  final serviceByMonth = List<double>.filled(12, 0);

  for (final e in fuel) {
    final d = DateTime.tryParse(e.date);
    if (d != null && d.year == year) {
      fuelByMonth[d.month - 1] += e.rupees;
    }
  }
  for (final s in service) {
    final d = DateTime.tryParse(s.date);
    if (d != null && d.year == year) {
      serviceByMonth[d.month - 1] += s.cost;
    }
  }

  return List<MonthlyExpenseData>.generate(
    12,
    (i) => MonthlyExpenseData(
      year: year,
      month: i + 1,
      fuelAmount: fuelByMonth[i],
      serviceAmount: serviceByMonth[i],
    ),
  );
}

/// Computes expense totals for a specific (year, month) across all records.
MonthlyExpenseData computeMonthExpense(
  List<FuelEntry> fuel,
  List<ServiceEntry> service,
  int year,
  int month,
) {
  double fuelSum = 0;
  double serviceSum = 0;
  for (final e in fuel) {
    final d = DateTime.tryParse(e.date);
    if (d != null && d.year == year && d.month == month) {
      fuelSum += e.rupees;
    }
  }
  for (final s in service) {
    final d = DateTime.tryParse(s.date);
    if (d != null && d.year == year && d.month == month) {
      serviceSum += s.cost;
    }
  }
  return MonthlyExpenseData(
    year: year,
    month: month,
    fuelAmount: fuelSum,
    serviceAmount: serviceSum,
  );
}

/// Computes completed full-tank mileage points in chronological order, then
/// filters by [range].
List<MileageTrendPoint> computeMileageTrend(
  List<FuelEntry> entries, {
  MileageTimeRange range = MileageTimeRange.allTime,
  DateTime? now,
}) {
  if (entries.isEmpty) return const [];
  final sorted = [...entries]..sort(compareFuelChronological);
  final stats = computeTripStats(sorted);

  final allPoints = <MileageTrendPoint>[];
  for (final e in sorted) {
    final s = stats[e];
    if (s == null || s.petrolUsed == null || s.tripKms == null) continue;
    if (s.petrolUsed! <= 0 || s.tripKms! <= 0) continue;
    final parsed = DateTime.tryParse(e.date);
    if (parsed == null) continue;
    allPoints.add(
      MileageTrendPoint(
        date: parsed,
        rawDate: e.date,
        distanceKm: s.tripKms!,
        fuelLiters: s.petrolUsed!,
        mileage: s.tripKms! / s.petrolUsed!,
      ),
    );
  }

  if (range == MileageTimeRange.allTime) return allPoints;

  final refNow = now ?? DateTime.now();
  final today = DateTime(refNow.year, refNow.month, refNow.day);
  final DateTime cutoff;
  switch (range) {
    case MileageTimeRange.last30Days:
      cutoff = today.subtract(const Duration(days: 30));
    case MileageTimeRange.last3Months:
      cutoff = DateTime(today.year, today.month - 3, today.day);
    case MileageTimeRange.last6Months:
      cutoff = DateTime(today.year, today.month - 6, today.day);
    case MileageTimeRange.thisYear:
      cutoff = DateTime(today.year, 1, 1);
    case MileageTimeRange.allTime:
      cutoff = DateTime(1900);
  }

  return allPoints.where((p) => !p.date.isBefore(cutoff)).toList();
}

/// Computes summary stats from [points], using weighted average
/// (total distance / total fuel) rather than a simple mean of point mileages.
MileageTrendSummary computeMileageSummary(List<MileageTrendPoint> points) {
  if (points.isEmpty) {
    return const MileageTrendSummary(
      latest: null,
      previous: null,
      weightedAverage: null,
      highest: null,
      lowest: null,
      changePercent: null,
    );
  }

  final latest = points.last.mileage;
  final previous = points.length >= 2 ? points[points.length - 2].mileage : null;

  double totalDist = 0;
  double totalFuel = 0;
  double highest = points.first.mileage;
  double lowest = points.first.mileage;

  for (final p in points) {
    totalDist += p.distanceKm;
    totalFuel += p.fuelLiters;
    if (p.mileage > highest) highest = p.mileage;
    if (p.mileage < lowest) lowest = p.mileage;
  }

  final weightedAvg = totalFuel > 0 ? totalDist / totalFuel : null;
  final changePercent = (previous != null && previous > 0)
      ? ((latest - previous) / previous) * 100
      : null;

  return MileageTrendSummary(
    latest: latest,
    previous: previous,
    weightedAverage: weightedAvg,
    highest: highest,
    lowest: lowest,
    changePercent: changePercent,
  );
}

class MileageAnalyticsView extends ConsumerStatefulWidget {
  const MileageAnalyticsView({super.key});

  @override
  ConsumerState<MileageAnalyticsView> createState() => _MileageAnalyticsViewState();
}

class _MileageAnalyticsViewState extends ConsumerState<MileageAnalyticsView> {
  ExpenseChartFilter _expenseFilter = ExpenseChartFilter.combined;
  late int _selectedYear;
  int? _selectedMonthIndex; // 0..11

  MileageTimeRange _timeRange = MileageTimeRange.allTime;
  int? _selectedPointIndex;

  @override
  void initState() {
    super.initState();
    _selectedYear = DateTime.now().year;
  }

  @override
  Widget build(BuildContext context) {
    final fuel = ref.watch(fuelEntriesProvider);
    final service = ref.watch(serviceEntriesProvider);
    final isDark = Theme.of(context).brightness == Brightness.dark ||
        Theme.of(context).scaffoldBackgroundColor.computeLuminance() < 0.2;

    final years = availableExpenseYears(fuel, service);
    if (!years.contains(_selectedYear)) {
      _selectedYear = years.first;
    }

    // Each card is exactly as tall as the space under the tabs, so a whole chart
    // is seen at once. The floor keeps very small screens from overflowing.
    return LayoutBuilder(builder: (context, constraints) {
      final cardHeight = math.max(300.0, constraints.maxHeight - 16);
      return ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
        children: [
          SizedBox(height: cardHeight, child: _buildMonthlyExpensesCard(fuel, service, years, isDark)),
          const SizedBox(height: 8),
          SizedBox(height: cardHeight, child: _buildMileageTrendCard(fuel, isDark)),
        ],
      );
    });
  }

  Color _cardBg(bool isDark) => isDark ? const Color(0xFF0F1530) : Colors.white;
  Color _textPrimary(bool isDark) => isDark ? Colors.white : Colors.black87;
  Color _textSecondary(bool isDark) => isDark ? Colors.white70 : Colors.black54;

  Widget _buildMonthlyExpensesCard(
    List<FuelEntry> fuel,
    List<ServiceEntry> service,
    List<int> years,
    bool isDark,
  ) {
    final monthly = computeMonthlyExpenses(fuel, service, _selectedYear);
    final now = DateTime.now();
    final prevMonthDate = DateTime(now.year, now.month - 1, 1);
    final currMonthData = computeMonthExpense(fuel, service, now.year, now.month);
    final prevMonthData = computeMonthExpense(
      fuel,
      service,
      prevMonthDate.year,
      prevMonthDate.month,
    );

    final hasAnyData = monthly.any((m) => m.amountFor(_expenseFilter) > 0);
    final maxVal = monthly.fold<double>(
      0,
      (prev, m) => math.max(prev, m.amountFor(_expenseFilter)),
    );
    final yMax = maxVal <= 0 ? 1000.0 : _niceMaxY(maxVal);

    final Color barColor;
    switch (_expenseFilter) {
      case ExpenseChartFilter.fuel:
        barColor = Colors.teal;
      case ExpenseChartFilter.service:
        barColor = Colors.amber;
      case ExpenseChartFilter.combined:
        barColor = Colors.deepPurpleAccent;
    }

    final selectedData = (_selectedMonthIndex != null &&
            _selectedMonthIndex! >= 0 &&
            _selectedMonthIndex! < monthly.length)
        ? monthly[_selectedMonthIndex!]
        : null;

    return Container(
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: _cardBg(isDark),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: isDark ? Colors.white12 : Colors.black12),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  'Monthly Expenses',
                  style: TextStyle(
                    color: _textPrimary(isDark),
                    fontSize: 16,
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 2),
                decoration: BoxDecoration(
                  color: isDark ? Colors.white10 : Colors.black.withValues(alpha: 0.05),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: DropdownButtonHideUnderline(
                  child: DropdownButton<int>(
                    value: _selectedYear,
                    isDense: true,
                    dropdownColor: isDark ? const Color(0xFF161E42) : Colors.white,
                    style: TextStyle(
                      color: _textPrimary(isDark),
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                    ),
                    items: years
                        .map((y) => DropdownMenuItem(value: y, child: Text('$y')))
                        .toList(),
                    onChanged: (y) {
                      if (y != null) {
                        setState(() {
                          _selectedYear = y;
                          _selectedMonthIndex = null;
                        });
                      }
                    },
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          // Expense filter chips
          Wrap(
            spacing: 8,
            children: [
              _filterChip(
                label: 'Combined',
                selected: _expenseFilter == ExpenseChartFilter.combined,
                color: Colors.deepPurpleAccent,
                isDark: isDark,
                onTap: () => setState(() => _expenseFilter = ExpenseChartFilter.combined),
              ),
              _filterChip(
                label: 'Fuel',
                selected: _expenseFilter == ExpenseChartFilter.fuel,
                color: Colors.teal,
                isDark: isDark,
                onTap: () => setState(() => _expenseFilter = ExpenseChartFilter.fuel),
              ),
              _filterChip(
                label: 'Service',
                selected: _expenseFilter == ExpenseChartFilter.service,
                color: Colors.amber,
                isDark: isDark,
                onTap: () => setState(() => _expenseFilter = ExpenseChartFilter.service),
              ),
            ],
          ),
          const SizedBox(height: 8),
          // Current month & previous month summary
          Row(
            children: [
              Expanded(
                child: _miniMetric(
                  'This Month (${DateFormat('MMM').format(now)})',
                  '₹${currMonthData.amountFor(_expenseFilter).toStringAsFixed(0)}',
                  Colors.teal,
                  isDark,
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: _miniMetric(
                  'Prev Month (${DateFormat('MMM').format(prevMonthDate)})',
                  '₹${prevMonthData.amountFor(_expenseFilter).toStringAsFixed(0)}',
                  Colors.amber,
                  isDark,
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          if (!hasAnyData)
            Expanded(
              child: Center(
                child: Text(
                  'No expenses recorded for $_selectedYear.',
                  style: TextStyle(color: _textSecondary(isDark), fontSize: 13),
                ),
              ),
            )
          else
            Expanded(
              child: BarChart(
                BarChartData(
                  maxY: yMax,
                  minY: 0,
                  gridData: FlGridData(
                    show: true,
                    drawVerticalLine: false,
                    horizontalInterval: yMax / 4,
                    getDrawingHorizontalLine: (v) => FlLine(
                      color: isDark ? Colors.white12 : Colors.black12,
                      strokeWidth: 1,
                    ),
                  ),
                  borderData: FlBorderData(show: false),
                  barTouchData: BarTouchData(
                    enabled: true,
                    touchCallback: (event, response) {
                      if (event.isInterestedForInteractions &&
                          response != null &&
                          response.spot != null) {
                        final idx = response.spot!.touchedBarGroupIndex;
                        if (_selectedMonthIndex != idx) {
                          setState(() => _selectedMonthIndex = idx);
                        }
                      }
                    },
                    touchTooltipData: BarTouchTooltipData(
                      getTooltipColor: (_) =>
                          isDark ? const Color(0xFF1D264F) : Colors.blueGrey.shade900,
                      getTooltipItem: (group, groupIndex, rod, rodIndex) {
                        final m = monthly[group.x];
                        final monthName = DateFormat('MMM yyyy').format(DateTime(m.year, m.month));
                        return BarTooltipItem(
                          '$monthName\n'
                          'Fuel: ₹${m.fuelAmount.toStringAsFixed(0)}\n'
                          'Service: ₹${m.serviceAmount.toStringAsFixed(0)}\n'
                          'Total: ₹${m.totalAmount.toStringAsFixed(0)}',
                          const TextStyle(
                            color: Colors.white,
                            fontSize: 11.5,
                            fontWeight: FontWeight.w600,
                          ),
                        );
                      },
                    ),
                  ),
                  titlesData: FlTitlesData(
                    topTitles: const AxisTitles(sideTitles: SideTitles(showTitles: false)),
                    rightTitles: const AxisTitles(sideTitles: SideTitles(showTitles: false)),
                    leftTitles: AxisTitles(
                      sideTitles: SideTitles(
                        showTitles: true,
                        reservedSize: 44,
                        interval: yMax / 4,
                        getTitlesWidget: (value, meta) => Text(
                          _formatRupeesCompact(value),
                          style: TextStyle(color: _textSecondary(isDark), fontSize: 10),
                        ),
                      ),
                    ),
                    bottomTitles: AxisTitles(
                      sideTitles: SideTitles(
                        showTitles: true,
                        reservedSize: 28,
                        getTitlesWidget: (value, meta) {
                          final idx = value.toInt();
                          if (idx < 0 || idx >= 12) return const SizedBox.shrink();
                          final dt = DateTime(_selectedYear, idx + 1);
                          return Padding(
                            padding: const EdgeInsets.only(top: 4),
                            child: Text(
                              '${DateFormat('MMM').format(dt)}\n${DateFormat('yy').format(dt)}',
                              textAlign: TextAlign.center,
                              style: TextStyle(
                                color: _selectedMonthIndex == idx
                                    ? barColor
                                    : _textSecondary(isDark),
                                fontSize: 9,
                                height: 1.1,
                                fontWeight: _selectedMonthIndex == idx
                                    ? FontWeight.bold
                                    : FontWeight.normal,
                              ),
                            ),
                          );
                        },
                      ),
                    ),
                  ),
                  barGroups: [
                    for (int i = 0; i < monthly.length; i++)
                      BarChartGroupData(
                        x: i,
                        barRods: [
                          BarChartRodData(
                            toY: monthly[i].amountFor(_expenseFilter),
                            width: 14,
                            borderRadius: const BorderRadius.vertical(top: Radius.circular(4)),
                            color: _selectedMonthIndex == i
                                ? barColor
                                : barColor.withValues(alpha: 0.75),
                          ),
                        ],
                      ),
                  ],
                ),
                duration: const Duration(milliseconds: 350),
                curve: Curves.easeOutCubic,
              ),
            ),
          if (selectedData != null) ...[
            const SizedBox(height: 6),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              decoration: BoxDecoration(
                color: barColor.withValues(alpha: 0.12),
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: barColor.withValues(alpha: 0.35)),
              ),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(
                    DateFormat('MMMM yyyy').format(DateTime(selectedData.year, selectedData.month)),
                    style: TextStyle(
                      color: _textPrimary(isDark),
                      fontWeight: FontWeight.bold,
                      fontSize: 13,
                    ),
                  ),
                  Flexible(
                    child: Text(
                      'Fuel: ₹${selectedData.fuelAmount.toStringAsFixed(0)}  ·  '
                      'Service: ₹${selectedData.serviceAmount.toStringAsFixed(0)}  ·  '
                      'Total: ₹${selectedData.totalAmount.toStringAsFixed(0)}',
                      textAlign: TextAlign.end,
                      style: TextStyle(
                        color: _textPrimary(isDark),
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildMileageTrendCard(List<FuelEntry> fuel, bool isDark) {
    final points = computeMileageTrend(fuel, range: _timeRange);
    final summary = computeMileageSummary(points);

    final selectedPoint = (_selectedPointIndex != null &&
            _selectedPointIndex! >= 0 &&
            _selectedPointIndex! < points.length)
        ? points[_selectedPointIndex!]
        : null;

    double minY = 0;
    double maxY = 60;
    if (points.isNotEmpty) {
      final low = summary.lowest ?? 0;
      final high = summary.highest ?? 50;
      minY = math.max(0, (low - 5).floorToDouble());
      maxY = (high + 5).ceilToDouble();
      if (maxY - minY < 10) maxY = minY + 10;
    }

    final change = summary.changePercent;
    final Color? changeColor = change == null
        ? null
        : (change >= 0 ? Colors.greenAccent : Colors.redAccent);

    return Container(
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: _cardBg(isDark),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: isDark ? Colors.white12 : Colors.black12),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Mileage Trend',
            style: TextStyle(
              color: _textPrimary(isDark),
              fontSize: 16,
              fontWeight: FontWeight.bold,
            ),
          ),
          const SizedBox(height: 6),
          // Time-range filter chips
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: [
                for (final r in MileageTimeRange.values) ...[
                  _filterChip(
                    label: r.label,
                    selected: _timeRange == r,
                    color: Colors.lightBlueAccent,
                    isDark: isDark,
                    onTap: () => setState(() {
                      _timeRange = r;
                      _selectedPointIndex = null;
                    }),
                  ),
                  const SizedBox(width: 6),
                ],
              ],
            ),
          ),
          const SizedBox(height: 8),
          // Summary values grid
          Row(
            children: [
              Expanded(
                child: _miniMetric(
                  'Latest',
                  summary.latest != null ? '${summary.latest!.toStringAsFixed(1)} km/l' : 'N/A',
                  Colors.lightBlueAccent,
                  isDark,
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: _miniMetric(
                  'Previous',
                  summary.previous != null ? '${summary.previous!.toStringAsFixed(1)} km/l' : 'N/A',
                  Colors.teal,
                  isDark,
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: _miniMetric(
                  'Change',
                  change != null
                      ? '${change >= 0 ? '+' : ''}${change.toStringAsFixed(1)}%'
                      : 'N/A',
                  changeColor ?? Colors.grey,
                  isDark,
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Row(
            children: [
              Expanded(
                child: _miniMetric(
                  'Weighted Avg',
                  summary.weightedAverage != null
                      ? '${summary.weightedAverage!.toStringAsFixed(1)} km/l'
                      : 'N/A',
                  Colors.deepPurpleAccent,
                  isDark,
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: _miniMetric(
                  'Highest',
                  summary.highest != null ? '${summary.highest!.toStringAsFixed(1)} km/l' : 'N/A',
                  Colors.greenAccent,
                  isDark,
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: _miniMetric(
                  'Lowest',
                  summary.lowest != null ? '${summary.lowest!.toStringAsFixed(1)} km/l' : 'N/A',
                  Colors.orangeAccent,
                  isDark,
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          if (points.isEmpty)
            Expanded(
              child: Center(
                child: Text(
                  'Complete at least two full-tank refills with odometer readings to view the mileage trend.',
                  textAlign: TextAlign.center,
                  style: TextStyle(color: _textSecondary(isDark), fontSize: 13),
                ),
              ),
            )
          else
            Expanded(
              // room on the right for the last date under the axis
              child: Padding(padding: const EdgeInsets.only(right: 14), child: LineChart(
                LineChartData(
                  minY: minY,
                  maxY: maxY,
                  minX: 0,
                  maxX: math.max(1, points.length - 1).toDouble(),
                  gridData: FlGridData(
                    show: true,
                    drawVerticalLine: false,
                    horizontalInterval: (maxY - minY) / 4,
                    getDrawingHorizontalLine: (v) => FlLine(
                      color: isDark ? Colors.white12 : Colors.black12,
                      strokeWidth: 1,
                    ),
                  ),
                  borderData: FlBorderData(show: false),
                  lineTouchData: LineTouchData(
                    enabled: true,
                    touchCallback: (event, response) {
                      if (event.isInterestedForInteractions &&
                          response != null &&
                          response.lineBarSpots != null &&
                          response.lineBarSpots!.isNotEmpty) {
                        final idx = response.lineBarSpots!.first.spotIndex;
                        if (_selectedPointIndex != idx) {
                          setState(() => _selectedPointIndex = idx);
                        }
                      }
                    },
                    touchTooltipData: LineTouchTooltipData(
                      getTooltipColor: (_) =>
                          isDark ? const Color(0xFF1D264F) : Colors.blueGrey.shade900,
                      getTooltipItems: (touchedSpots) => touchedSpots.map((spot) {
                        final p = points[spot.spotIndex];
                        return LineTooltipItem(
                          '${DateFormat('d MMM yyyy').format(p.date)}\n'
                          '${p.mileage.toStringAsFixed(1)} km/L\n'
                          '${p.distanceKm.toStringAsFixed(0)} km / ${p.fuelLiters.toStringAsFixed(2)} L',
                          const TextStyle(
                            color: Colors.white,
                            fontSize: 11.5,
                            fontWeight: FontWeight.w600,
                          ),
                        );
                      }).toList(),
                    ),
                  ),
                  titlesData: FlTitlesData(
                    topTitles: const AxisTitles(sideTitles: SideTitles(showTitles: false)),
                    rightTitles: const AxisTitles(sideTitles: SideTitles(showTitles: false)),
                    leftTitles: AxisTitles(
                      sideTitles: SideTitles(
                        showTitles: true,
                        reservedSize: 40,
                        interval: (maxY - minY) / 4,
                        getTitlesWidget: (value, meta) => Text(
                          value.toStringAsFixed(0),
                          style: TextStyle(color: _textSecondary(isDark), fontSize: 10),
                        ),
                      ),
                    ),
                    bottomTitles: AxisTitles(
                      sideTitles: SideTitles(
                        showTitles: true,
                        reservedSize: 26,
                        interval: math.max(1, (points.length / 4).ceil()).toDouble(),
                        getTitlesWidget: (value, meta) {
                          final idx = value.toInt();
                          if (idx < 0 || idx >= points.length) {
                            return const SizedBox.shrink();
                          }
                          return Padding(
                            padding: const EdgeInsets.only(top: 6),
                            child: Text(
                              DateFormat('d MMM').format(points[idx].date),
                              style: TextStyle(color: _textSecondary(isDark), fontSize: 9.5),
                            ),
                          );
                        },
                      ),
                    ),
                  ),
                  lineBarsData: [
                    LineChartBarData(
                      spots: [
                        for (int i = 0; i < points.length; i++)
                          FlSpot(i.toDouble(), points[i].mileage),
                      ],
                      isCurved: true,
                      preventCurveOverShooting: true,
                      color: Colors.lightBlueAccent,
                      barWidth: 3,
                      dotData: FlDotData(
                        show: true,
                        getDotPainter: (spot, percent, barData, index) {
                          final isSelected = _selectedPointIndex == index;
                          return FlDotCirclePainter(
                            radius: isSelected ? 5.5 : 3.5,
                            color: isSelected ? Colors.amber : Colors.lightBlueAccent,
                            strokeWidth: 1.5,
                            strokeColor: Colors.white,
                          );
                        },
                      ),
                      belowBarData: BarAreaData(
                        show: true,
                        color: Colors.lightBlueAccent.withValues(alpha: 0.14),
                      ),
                    ),
                  ],
                ),
                duration: const Duration(milliseconds: 350),
                curve: Curves.easeOutCubic,
              ),)
            ),
          if (selectedPoint != null) ...[
            const SizedBox(height: 6),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              decoration: BoxDecoration(
                color: Colors.lightBlueAccent.withValues(alpha: 0.12),
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: Colors.lightBlueAccent.withValues(alpha: 0.35)),
              ),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(
                    DateFormat('d MMM yyyy').format(selectedPoint.date),
                    style: TextStyle(
                      color: _textPrimary(isDark),
                      fontWeight: FontWeight.bold,
                      fontSize: 13,
                    ),
                  ),
                  Flexible(
                    child: Text(
                      '${selectedPoint.distanceKm.toStringAsFixed(0)} km  ·  '
                      '${selectedPoint.fuelLiters.toStringAsFixed(2)} L  ·  '
                      '${selectedPoint.mileage.toStringAsFixed(1)} km/L',
                      textAlign: TextAlign.end,
                      style: TextStyle(
                        color: _textPrimary(isDark),
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _filterChip({
    required String label,
    required bool selected,
    required Color color,
    required bool isDark,
    required VoidCallback onTap,
  }) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
        decoration: BoxDecoration(
          color: selected
              ? color.withValues(alpha: 0.25)
              : (isDark ? Colors.white10 : Colors.black.withValues(alpha: 0.05)),
          borderRadius: BorderRadius.circular(16),
          border: Border.all(
            color: selected ? color : Colors.transparent,
          ),
        ),
        child: Text(
          label,
          style: TextStyle(
            color: selected ? (isDark ? Colors.white : color) : _textSecondary(isDark),
            fontSize: 12,
            fontWeight: selected ? FontWeight.bold : FontWeight.w500,
          ),
        ),
      ),
    );
  }

  Widget _miniMetric(String label, String value, Color color, bool isDark) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.09),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(color: color, fontSize: 10.5, fontWeight: FontWeight.w700),
          ),
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Text(
              value,
              style: TextStyle(
                color: _textPrimary(isDark),
                fontSize: 13.5,
                fontWeight: FontWeight.w800,
              ),
            ),
          ),
        ],
      ),
    );
  }

  double _niceMaxY(double maxVal) {
    if (maxVal <= 500) return 500;
    final step = maxVal <= 2000 ? 500.0 : 1000.0;
    return (maxVal / step).ceil() * step;
  }

  String _formatRupeesCompact(double value) {
    if (value >= 1000) {
      final k = value / 1000;
      return '₹${k == k.roundToDouble() ? k.toStringAsFixed(0) : k.toStringAsFixed(1)}k';
    }
    return '₹${value.toStringAsFixed(0)}';
  }
}
