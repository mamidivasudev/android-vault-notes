import 'package:flutter/foundation.dart' show kReleaseMode;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:flutter_animate/flutter_animate.dart';
import 'package:flutter/services.dart';
import '../models.dart';
import '../providers.dart';
import '../widgets/category_chip_bar.dart';
import '../widgets/expense_card.dart';
import '../widgets/empty_state.dart';
import '../dialogs/expense_dialog.dart';
import '../main_helpers.dart';
import '../services/sms_debit_service.dart';

class ExpensesView extends ConsumerStatefulWidget {
  const ExpensesView({super.key});

  @override
  ConsumerState<ExpensesView> createState() => _ExpensesViewState();
}

class _ExpensesViewState extends ConsumerState<ExpensesView> {
  late PageController _expenseCategoryPageController;
  final Map<String, GlobalKey> _expenseChipKeys = {};
  final Set<String> _expandedDates = {};
  bool _showBreakdown = false;

  static const List<Color> _chartColors = [
    Color(0xFF6366F1), // Indigo
    Color(0xFF3B82F6), // Blue
    Color(0xFF10B981), // Emerald
    Color(0xFFF59E0B), // Amber
    Color(0xFFEC4899), // Pink
    Color(0xFF8B5CF6), // Purple
    Color(0xFFEF4444), // Red
    Color(0xFF14B8A6), // Teal
    Color(0xFFF97316), // Orange
    Color(0xFF06B6D4), // Cyan
  ];


  @override
  void initState() {
    super.initState();
    _expenseCategoryPageController = PageController();
  }

  // The EMI list of a loan's category, scrolled by its Paid / Unpaid buttons.
  static const double _emiListEnd = 150;
  final Map<String, ScrollController> _emiScroll = {};
  final Map<String, GlobalKey> _firstPaidEmiKeys = {};

  @override
  void dispose() {
    for (final c in _emiScroll.values) {
      c.dispose();
    }
    _expenseCategoryPageController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final categories = ref.watch(expenseCategoriesProvider);
    final selectedCat = ref.watch(selectedExpenseCategoryProvider);
    final allExpenses = ref.watch(expensesProvider);
    final selectedExpenses = ref.watch(selectedExpensesProvider);
    final isSelectionMode = selectedExpenses.isNotEmpty || ref.watch(isSelectionModeProvider);

    final fullCategories = categories;

    final currentSelectedCat = (categories.isNotEmpty && (selectedCat.isEmpty || !categories.contains(selectedCat))) 
        ? categories.first 
        : selectedCat;

    // Sync PageController and ensure the chip is visible after build
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final cat = ref.read(selectedExpenseCategoryProvider);
      if (cat.isEmpty) return;

      final index = fullCategories.indexOf(cat);
      if (index != -1 && _expenseCategoryPageController.hasClients && _expenseCategoryPageController.page?.round() != index) {
        _expenseCategoryPageController.jumpToPage(index);
      }
      
      final key = _expenseChipKeys[cat];
      if (key != null && key.currentContext != null) {
        Scrollable.ensureVisible(key.currentContext!, duration: const Duration(milliseconds: 300), curve: Curves.easeInOut, alignment: 0.5);
      }
    });

    // The summary uses exactly what the list shows (category, favourites, search).
    final summaryQuery = ref.watch(searchQueryProvider).toLowerCase();
    final summaryFavs = ref.watch(showFavoritesOnlyProvider);
    final categoryExpenses = allExpenses.where((e) {
      if (currentSelectedCat != 'All' && e.category != currentSelectedCat) return false;
      if (summaryFavs && !e.isFavorite) return false;
      if (summaryQuery.isEmpty) return true;
      return e.title.toLowerCase().contains(summaryQuery) || e.amount.toString().contains(summaryQuery);
    }).toList();
    // Budgets are monthly: compare against this month's spending in the category.
    final now = DateTime.now();
    final monthOut = allExpenses
        .where((e) => e.type == 'Out' &&
            (currentSelectedCat == 'All' || e.category == currentSelectedCat) &&
            e.date.year == now.year && e.date.month == now.month)
        .fold<double>(0, (sum, e) => sum + e.amount);

    return Column(
      children: [
        CategoryChipBar(
          categories: fullCategories,
          selectedCategory: currentSelectedCat,
          focusedCategory: ref.watch(focusedExpenseCategoryProvider),
          onFocusChanged: (cat) =>
              ref.read(focusedExpenseCategoryProvider.notifier).setFocus(cat),
          onSelected: (cat) => ref.read(selectedExpenseCategoryProvider.notifier).state = cat,
          onLongPress: (cat) => showExpenseCategoryOptions(context, ref, cat),
          onAddPressed: () => addExpenseCategory(context, ref),
          onManagePressed: () => manageExpenseCategoriesDialog(context, ref),
          chipKeys: _expenseChipKeys,
          showFavoritesOnly: ref.watch(showFavoritesOnlyProvider),
          onFavoriteToggle: () {
            ref.read(showFavoritesOnlyProvider.notifier).state = !ref.read(showFavoritesOnlyProvider);
          },
          itemCount: allExpenses.where((e) {
            final matchCat = currentSelectedCat == 'All' ? e.type != kUnpaidEmi : e.category == currentSelectedCat;
            final matchFav = !ref.watch(showFavoritesOnlyProvider) || e.isFavorite;
            final query = ref.watch(searchQueryProvider).toLowerCase();
            if (query.isEmpty) return matchCat && matchFav;
            return matchCat && matchFav && (e.title.toLowerCase().contains(query) || e.amount.toString().contains(query));
          }).length,
          trailingActions: [
            PopupMenuButton<String>(
              icon: Icon(Icons.more_vert, size: 19, color: Theme.of(context).colorScheme.primary),
              padding: EdgeInsets.zero,
              constraints: const BoxConstraints(minWidth: 30, minHeight: 34),
              tooltip: 'Options',
              onSelected: (val) async {
                final filtered = currentSelectedCat == 'All'
                    ? allExpenses
                    : allExpenses.where((e) => e.category == currentSelectedCat).toList();
                
                if (val == 'csv') {
                  exportExpensesToCSV(context, filtered, currentSelectedCat);
                } else if (val == 'txt') {
                  exportExpensesToTXT(context, filtered, currentSelectedCat);
                } else if (val == 'breakdown') {
                  setState(() => _showBreakdown = !_showBreakdown);
                } else if (val == 'sort') {
                  _showSortOptions(context, ref);
                } else if (val == 'group') {
                  ref.read(showGroupedExpensesProvider.notifier).state = !ref.read(showGroupedExpensesProvider);
                } else if (val == 'test_debit') {
                  await SmsDebitService.triggerTestDebit(ref);
                }
              },
              itemBuilder: (context) => [
                const PopupMenuItem(value: 'csv', child: Text('Export CSV', style: TextStyle(fontSize: 13))),
                const PopupMenuItem(value: 'txt', child: Text('Export TXT', style: TextStyle(fontSize: 13))),
                PopupMenuItem(value: 'breakdown', child: Text(_showBreakdown ? 'Hide Breakdown' : 'Show Breakdown', style: const TextStyle(fontSize: 13))),
                const PopupMenuItem(value: 'sort', child: Text('Sort', style: TextStyle(fontSize: 13))),
                PopupMenuItem(value: 'group', child: Text(ref.watch(showGroupedExpensesProvider) ? 'Show Flat List' : 'Group by Date', style: const TextStyle(fontSize: 13))),
                if (!kReleaseMode) const PopupMenuItem(value: 'test_debit', child: Text('Test Debit Alert', style: TextStyle(fontSize: 13))),
              ],
            ),
          ],
        ),
        _buildFocusAndSmsBar(currentSelectedCat),
        _buildSummaryBar(categoryExpenses, currentSelectedCat, monthOut),
        if (_showBreakdown)
          ConstrainedBox(
            constraints: BoxConstraints(
              maxHeight: MediaQuery.sizeOf(context).height * 0.42,
            ),
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
              child: _buildSpendingBreakdown(ref.watch(expensesProvider)),
            ),
          ),
        const Divider(height: 1),
        Expanded(
          child: PageView.builder(
            controller: _expenseCategoryPageController,
            physics: const ClampingScrollPhysics(),
            itemCount: fullCategories.length,
            onPageChanged: (index) {
              ref.read(selectedExpenseCategoryProvider.notifier).state = fullCategories[index];
            },
            itemBuilder: (context, catIndex) {
              return _buildExpensesPage(fullCategories[catIndex], allExpenses, selectedExpenses, isSelectionMode);
            },
          ),
        ),
      ],
    );
  }

  Widget _buildFocusAndSmsBar(String currentSelectedCat) {
    final hasSmsPerm = ref.watch(smsPermissionProvider);
    final hasNotifPerm = ref.watch(notificationPermissionProvider);
    final pendingDebits = ref.watch(pendingDebitsProvider);

    if (hasSmsPerm && hasNotifPerm && pendingDebits.isEmpty) {
      return const SizedBox.shrink();
    }

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 2),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (!hasSmsPerm || !hasNotifPerm)
            Row(
              children: [
                if (!hasSmsPerm)
                  ActionChip(
                    avatar: const Icon(Icons.sms_outlined, size: 15),
                    label: const Text('Enable SMS', style: TextStyle(fontSize: 11.5)),
                    visualDensity: VisualDensity.compact,
                    onPressed: () async {
                      final granted = await ref.read(smsPermissionProvider.notifier).request();
                      if (mounted && !granted) {
                        ScaffoldMessenger.of(context).showSnackBar(
                          const SnackBar(
                            content: Text('Allow SMS permission to auto-detect bank debits'),
                          ),
                        );
                      }
                    },
                  ),
                if (!hasSmsPerm && !hasNotifPerm) const SizedBox(width: 8),
                if (!hasNotifPerm)
                  ActionChip(
                    avatar: const Icon(Icons.notifications_off_outlined, size: 15),
                    label: const Text('Enable Alerts', style: TextStyle(fontSize: 11.5)),
                    visualDensity: VisualDensity.compact,
                    onPressed: () async {
                      final granted =
                          await ref.read(notificationPermissionProvider.notifier).request();
                      if (mounted && !granted) {
                        ScaffoldMessenger.of(context).showSnackBar(
                          const SnackBar(
                            content: Text('Enable Notifications in App Settings for debit alerts'),
                          ),
                        );
                      }
                    },
                  ),
              ],
            ),
          if (pendingDebits.length == 1)
            Container(
              margin: const EdgeInsets.only(top: 6),
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              decoration: BoxDecoration(
                color: Colors.amber.withValues(alpha: 0.14),
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: Colors.amber.withValues(alpha: 0.45)),
              ),
              child: Row(
                children: [
                  const Icon(Icons.notifications_active_outlined, size: 16, color: Colors.amber),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      '₹${pendingDebits.first.amount % 1 == 0 ? pendingDebits.first.amount.toInt() : pendingDebits.first.amount.toStringAsFixed(2)} debited',
                      style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600),
                    ),
                  ),
                  TextButton(
                    style: TextButton.styleFrom(
                      padding: const EdgeInsets.symmetric(horizontal: 8),
                      minimumSize: const Size(0, 28),
                    ),
                    onPressed: () =>
                        showQuickSaveDebitDialog(context, ref, pendingDebits.first),
                    child: const Text('Save', style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold)),
                  ),
                  TextButton(
                    style: TextButton.styleFrom(
                      padding: const EdgeInsets.symmetric(horizontal: 6),
                      minimumSize: const Size(0, 28),
                    ),
                    onPressed: () async {
                      final confirm = await confirmDiscardDebitDialog(context);
                      if (confirm) {
                        await SmsDebitService.removePendingDebit(
                            ref, pendingDebits.first.id);
                      }
                    },
                    child: const Text('Cancel', style: TextStyle(fontSize: 12, color: Colors.redAccent)),
                  ),
                ],
              ),
            )
          else if (pendingDebits.length > 1)
            InkWell(
              borderRadius: BorderRadius.circular(10),
              onTap: () => _showPendingDebitsSheet(context),
              child: Container(
                margin: const EdgeInsets.only(top: 6),
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
                decoration: BoxDecoration(
                  color: Colors.amber.withValues(alpha: 0.14),
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: Colors.amber.withValues(alpha: 0.45)),
                ),
                child: Row(
                  children: [
                    const Icon(Icons.notifications_active_outlined, size: 16, color: Colors.amber),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        '${pendingDebits.length} pending bank debits — Tap to open',
                        style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700),
                      ),
                    ),
                    const Icon(Icons.chevron_right, size: 18),
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }

  void _showPendingDebitsSheet(BuildContext context) {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (sheetCtx) => Consumer(
        builder: (ctx, sheetRef, _) {
          final items = sheetRef.watch(pendingDebitsProvider);
          if (items.isEmpty) {
            WidgetsBinding.instance.addPostFrameCallback((_) {
              if (Navigator.canPop(sheetCtx)) Navigator.pop(sheetCtx);
            });
            return const SizedBox.shrink();
          }
          return SafeArea(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 14, 16, 16),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      const Icon(Icons.notifications_active_outlined, color: Colors.amber),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          'Pending Bank Debits (${items.length})',
                          style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
                        ),
                      ),
                      IconButton(
                        icon: const Icon(Icons.close),
                        onPressed: () => Navigator.pop(sheetCtx),
                      ),
                    ],
                  ),
                  const Divider(height: 1),
                  const SizedBox(height: 8),
                  ConstrainedBox(
                    constraints: BoxConstraints(
                      maxHeight: MediaQuery.sizeOf(ctx).height * 0.55,
                    ),
                    child: ListView.separated(
                      shrinkWrap: true,
                      itemCount: items.length,
                      separatorBuilder: (_, __) => const Divider(height: 1),
                      itemBuilder: (_, i) {
                        final d = items[i];
                        final amt = d.amount % 1 == 0
                            ? d.amount.toInt().toString()
                            : d.amount.toStringAsFixed(2);
                        final dt = DateFormat('d MMM, h:mm a').format(
                          DateTime.fromMillisecondsSinceEpoch(d.timestamp),
                        );
                        return ListTile(
                          contentPadding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
                          title: Text(
                            '₹$amt debited',
                            style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 14.5),
                          ),
                          subtitle: Text(
                            d.hint != null && d.hint!.isNotEmpty ? '$dt · ${d.hint}' : dt,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(fontSize: 12),
                          ),
                          trailing: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              TextButton(
                                onPressed: () =>
                                    showQuickSaveDebitDialog(sheetCtx, sheetRef, d),
                                child: const Text('Save', style: TextStyle(fontWeight: FontWeight.bold)),
                              ),
                              TextButton(
                                onPressed: () async {
                                  final confirm = await confirmDiscardDebitDialog(sheetCtx);
                                  if (confirm) {
                                    await SmsDebitService.removePendingDebit(sheetRef, d.id);
                                  }
                                },
                                child: const Text('Cancel', style: TextStyle(color: Colors.redAccent)),
                              ),
                            ],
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
      ),
    );
  }

  Widget _buildSummaryBar(List<Expense> expenses, String selectedCat, double monthSpent) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final sortOrder = ref.watch(expenseSortOrderProvider);
    double income = 0;
    double expense = 0;
    for (var e in expenses) {
      if (e.type == 'In') {
        income += e.amount;
      } else if (e.type == 'Out') expense += e.amount;
    }
    final balance = income - expense;
    final emi = EmiTotals.forCategory(selectedCat, expenses, ref.watch(billsProvider));

    final budgets = ref.watch(expenseBudgetProvider);
    final budgetLimit = budgets[selectedCat];
    final hasBudget = budgetLimit != null && budgetLimit > 0;
    final budgetRatio = hasBudget ? (monthSpent / budgetLimit).clamp(0.0, 1.0) : 0.0;
    final budgetColor = hasBudget
        ? (monthSpent > budgetLimit
            ? const Color(0xFFEF4444)
            : monthSpent >= budgetLimit * 0.8
                ? const Color(0xFFF97316)
                : const Color(0xFF10B981))
        : Colors.transparent;

    final formatter = NumberFormat.decimalPattern('en_IN');
    final cardBg = isDark ? const Color(0xFF0F172A) : Colors.white;
    final cardBorder = isDark ? const Color(0xFF1E293B) : const Color(0xFFE2E8F0);
    final dividerColor = isDark ? const Color(0xFF1E293B) : const Color(0xFFF1F5F9);
    final budgetTrackColor = isDark ? const Color(0xFF1E293B) : const Color(0xFFF1F5F9);

    return Container(
      padding: EdgeInsets.symmetric(vertical: emi != null ? 8 : 20, horizontal: emi != null ? 12 : 16),
      margin: emi != null ? const EdgeInsets.fromLTRB(16, 4, 16, 8) : const EdgeInsets.fromLTRB(16, 8, 16, 12),
      decoration: BoxDecoration(
        color: cardBg,
        gradient: emi == null
            ? null
            : LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: isDark
                    ? const [Color(0xFF172554), Color(0xFF0F172A)]
                    : const [Color(0xFFDBEAFE), Colors.white],
              ),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: cardBorder),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withOpacity(isDark ? 0.2 : 0.04),
            blurRadius: 12,
            offset: const Offset(0, 4),
          )
        ],
      ),
      child: Column(
        children: [
          // A loan's EMI category shows how the EMIs split, not In / Out.
          if (emi != null)
            _buildEmiTotals(emi)
          else
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceAround,
              children: [
                _buildSummaryColumn(context, 'In', income, const Color(0xFF10B981)),
                _buildSummaryColumn(context, 'Out', expense, const Color(0xFFEF4444)),
                _buildSummaryColumn(
                  context,
                  'Balance',
                  balance,
                  balance >= 0 ? const Color(0xFF10B981) : const Color(0xFFEF4444),
                ),
              ],
            ),
          if (hasBudget) ...[
            const SizedBox(height: 12),
            Divider(height: 1, color: dividerColor),
            const SizedBox(height: 10),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text(
                  'This month: ₹${formatter.format(monthSpent)} of ₹${formatter.format(budgetLimit)}',
                  style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold, color: budgetColor),
                ),
                Text(
                  monthSpent > budgetLimit
                      ? 'Over by ₹${formatter.format(monthSpent - budgetLimit)}'
                      : '₹${formatter.format(budgetLimit - monthSpent)} left',
                  style: TextStyle(fontSize: 11, color: budgetColor, fontWeight: FontWeight.w600),
                ),
              ],
            ),
            const SizedBox(height: 6),
            ClipRRect(
              borderRadius: BorderRadius.circular(6),
              child: LinearProgressIndicator(
                value: budgetRatio,
                backgroundColor: budgetTrackColor,
                valueColor: AlwaysStoppedAnimation<Color>(budgetColor),
                minHeight: 8,
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildSpendingBreakdown(List<Expense> allExpenses) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    double totalExpense = 0;
    for (var e in allExpenses) {
      if (e.type == 'Out') totalExpense += e.amount;
    }
    if (totalExpense <= 0) return const SizedBox.shrink();

    final categoryTotals = <String, double>{};
    for (var e in allExpenses) {
      if (e.type == 'Out') {
        categoryTotals[e.category] = (categoryTotals[e.category] ?? 0) + e.amount;
      }
    }
    if (categoryTotals.isEmpty) return const SizedBox.shrink();

    final sortedCategories = categoryTotals.entries.toList()
      ..sort((a, b) => b.value.compareTo(a.value));

    final formatter = NumberFormat.decimalPattern('en_IN');
    final titleColor = isDark ? const Color(0xFF94A3B8) : const Color(0xFF334155);
    final labelColor = isDark ? const Color(0xFF94A3B8) : const Color(0xFF475569);
    final amountColor = isDark ? Colors.white : const Color(0xFF1E293B);
    final trackColor = isDark ? const Color(0xFF1E293B) : const Color(0xFFF1F5F9);

    return Container(
      margin: const EdgeInsets.only(top: 16),
      padding: const EdgeInsets.only(top: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Spending Breakdown',
            style: TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.bold,
              color: titleColor,
            ),
          ),
          const SizedBox(height: 12),
          ...sortedCategories.map((entry) {
            final category = entry.key;
            final amount = entry.value;
            final percentage = (amount / totalExpense) * 100;
            final index = sortedCategories.indexOf(entry);
            final color = _chartColors[index % _chartColors.length];

            return Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Container(
                        width: 10,
                        height: 10,
                        decoration: BoxDecoration(color: color, shape: BoxShape.circle),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          category,
                          style: TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w600,
                            color: labelColor,
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      const SizedBox(width: 8),
                      Text(
                        '₹${formatter.format(amount)} (${percentage.toStringAsFixed(1)}%)',
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.bold,
                          color: amountColor,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  ClipRRect(
                    borderRadius: BorderRadius.circular(6),
                    child: LinearProgressIndicator(
                      value: amount / totalExpense,
                      backgroundColor: trackColor,
                      valueColor: AlwaysStoppedAnimation<Color>(color),
                      minHeight: 6,
                    ),
                  ),
                ],
              ),
            );
          }),
        ],
      ),
    );
  }

  void _showSortOptions(BuildContext context, WidgetRef ref) {
    final currentSort = ref.read(expenseSortOrderProvider);
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final bgColor = isDark ? const Color(0xFF1E293B) : Colors.white;

    showModalBottomSheet(
      context: context,
      backgroundColor: bgColor,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (context) {
        return SafeArea(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Padding(
                padding: EdgeInsets.all(16.0),
                child: Text(
                  'Sort Expenses',
                  style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
                ),
              ),
              _buildSortOption(context, ref, 'Newest First', ExpenseSortOrder.dateNewest, currentSort, Icons.arrow_downward),
              _buildSortOption(context, ref, 'Oldest First', ExpenseSortOrder.dateOldest, currentSort, Icons.arrow_upward),
              _buildSortOption(context, ref, 'Highest Amount', ExpenseSortOrder.amountHighest, currentSort, Icons.attach_money),
              _buildSortOption(context, ref, 'Lowest Amount', ExpenseSortOrder.amountLowest, currentSort, Icons.money_off),
              _buildSortOption(context, ref, 'A to Z', ExpenseSortOrder.atoz, currentSort, Icons.sort_by_alpha),
              _buildSortOption(context, ref, 'Z to A', ExpenseSortOrder.ztoa, currentSort, Icons.sort_by_alpha),
              const SizedBox(height: 16),
            ],
          ),
        );
      },
    );
  }

  Widget _buildSortOption(BuildContext context, WidgetRef ref, String title, ExpenseSortOrder order, ExpenseSortOrder currentSort, IconData icon) {
    final isSelected = order == currentSort;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    
    return ListTile(
      leading: Icon(icon, color: isSelected ? const Color(0xFF6366F1) : (isDark ? Colors.grey[400] : Colors.grey[600])),
      title: Text(
        title,
        style: TextStyle(
          color: isSelected ? const Color(0xFF6366F1) : (isDark ? Colors.white : Colors.black),
          fontWeight: isSelected ? FontWeight.bold : FontWeight.normal,
        ),
      ),
      trailing: isSelected ? const Icon(Icons.check, color: Color(0xFF6366F1)) : null,
      onTap: () {
        ref.read(expenseSortOrderProvider.notifier).state = order;
        Navigator.pop(context);
      },
    );
  }


  /// Top of a loan's EMI category: total loan and loan left with a progress
  /// bar, then how the EMIs paid so far split into loan and interest.
  Widget _buildEmiTotals(EmiTotals emi) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final trackColor = isDark ? const Color(0xFF1E293B) : const Color(0xFFE2E8F0);
    const green = Color(0xFF10B981);
    const red = Color(0xFFEF4444);
    String money(double v) => '₹${NumberFormat.decimalPattern('en_IN').format(v)}';
    final progress = emi.totalLoan > 0 ? (emi.principal / emi.totalLoan).clamp(0.0, 1.0) : 0.0;

    final nameSize = ref.watch(fontSizeProvider);
    final nameColor = isDark ? Colors.white : const Color(0xFF1E293B);
    Widget top(String label, double amount, Color color) => Flexible(
          child: FittedBox(
            fit: BoxFit.scaleDown,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // Same look as an entry's name ("EMI 1") in the list below.
                Text(label, style: TextStyle(fontSize: nameSize, fontWeight: FontWeight.bold, color: nameColor)),
                Text(money(amount), style: TextStyle(fontSize: 17, fontWeight: FontWeight.bold, color: color)),
              ],
            ),
          ),
        );
    Widget tile(IconData icon, String label, double amount, Color color) => Expanded(
          child: Container(
            height: 42,
            alignment: Alignment.center,
            padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 3),
            decoration: BoxDecoration(
              color: color.withValues(alpha: isDark ? 0.18 : 0.10),
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: color.withValues(alpha: 0.25)),
            ),
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: Column(
                children: [
                  Row(
                    children: [
                      Icon(icon, size: 13, color: color),
                      const SizedBox(width: 3),
                      Text(label, style: TextStyle(fontSize: 11, fontWeight: FontWeight.bold, color: nameColor)),
                    ],
                  ),
                  Text(money(amount), style: TextStyle(fontSize: 14, fontWeight: FontWeight.bold, color: color)),
                ],
              ),
            ),
          ),
        );
    Widget pill(String text) => Container(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
          decoration: BoxDecoration(color: green.withValues(alpha: 0.14), borderRadius: BorderRadius.circular(12)),
          child: Text(text, style: TextStyle(fontSize: 11, fontWeight: FontWeight.bold, color: isDark ? green : const Color(0xFF047857))),
        );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            top('Total loan', emi.totalLoan, nameColor),
            top('Loan left', emi.loanLeft, red),
          ],
        ),
        const SizedBox(height: 5),
        Row(
          children: [
            Expanded(
              child: ClipRRect(
                borderRadius: BorderRadius.circular(6),
                child: LinearProgressIndicator(
                  value: progress,
                  minHeight: 6,
                  backgroundColor: trackColor,
                  valueColor: const AlwaysStoppedAnimation<Color>(green),
                ),
              ),
            ),
            const SizedBox(width: 10),
            pill('${(progress * 100).toStringAsFixed(1)}% paid'),
          ],
        ),
        const SizedBox(height: 6),
        Row(
          children: [
            tile(Icons.payments_outlined, 'Total paid', emi.totalPaid, isDark ? Colors.blue.shade300 : const Color(0xFF1D63D2)),
            const SizedBox(width: 8),
            tile(Icons.savings_outlined, 'Only loan paid', emi.principal, green),
            const SizedBox(width: 8),
            tile(Icons.percent, 'Interest paid', emi.interest, const Color(0xFFF97316)),
          ],
        ),
      ],
    );
  }

  /// Scrolls the EMI list of [category] to the entry at [index] of [count].
  Future<void> _scrollToEmi(String category, int index, int count, {bool paid = false}) async {
    final controller = _emiScroll[category];
    if (index < 0 || controller == null || !controller.hasClients) return;
    final position = controller.position;
    // Rows are built only when on screen, so go near the row first...
    final rowHeight = (position.maxScrollExtent + position.viewportDimension - _emiListEnd) / count;
    await controller.animateTo(
      (rowHeight * index).clamp(0.0, position.maxScrollExtent),
      duration: const Duration(milliseconds: 500),
      curve: Curves.easeInOut,
    );
    // ...then line it up exactly (rows with a note are taller).
    final row = paid ? _firstPaidEmiKeys[category]?.currentContext : null;
    final box = row != null && row.mounted ? row.findRenderObject() : null;
    if (box != null && controller.hasClients) {
      // Only this list: Scrollable.ensureVisible would also nudge the pages.
      await controller.position.ensureVisible(box, duration: const Duration(milliseconds: 200));
    }
  }

  /// "EMI Payments" with a Paid and an Unpaid button that scroll the list.
  Widget _buildEmiListHeader({required int paid, required int unpaid, required VoidCallback onPaid, required VoidCallback onUnpaid}) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final primary = Theme.of(context).colorScheme.primary;

    Widget button(String label, Color color, VoidCallback onTap) => Padding(
          padding: const EdgeInsets.only(left: 8),
          child: Material(
            color: color.withValues(alpha: isDark ? 0.22 : 0.12),
            borderRadius: BorderRadius.circular(10),
            child: InkWell(
              borderRadius: BorderRadius.circular(10),
              onTap: onTap,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                child: Text(label, style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold, color: color)),
              ),
            ),
          ),
        );

    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 6, 16, 6),
      child: Row(
        children: [
          Icon(Icons.calendar_month, size: 20, color: primary),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              'EMI Payments',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 15, fontWeight: FontWeight.bold, color: isDark ? Colors.white : const Color(0xFF1E293B)),
            ),
          ),
          if (paid > 0) button('$paid Paid', isDark ? Colors.green.shade300 : Colors.green.shade700, onPaid),
          if (unpaid > 0) button('$unpaid Unpaid', isDark ? Colors.orange.shade300 : Colors.orange.shade800, onUnpaid),
        ],
      ),
    );
  }

  Widget _buildSummaryColumn(BuildContext context, String label, double amount, Color valueColor) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final formatter = NumberFormat.decimalPattern('en_IN');
    return Column(
      children: [
        Text(
          label,
          style: TextStyle(
            fontSize: 13,
            fontWeight: FontWeight.w500,
            color: isDark ? const Color(0xFF94A3B8) : const Color(0xFF64748B),
          ),
        ),
        const SizedBox(height: 6),
        Text(
          '₹ ${formatter.format(amount)}',
          style: TextStyle(
            fontSize: 16,
            fontWeight: FontWeight.bold,
            color: valueColor,
          ),
        ),
      ],
    );
  }

  Widget _buildExpensesPage(String category, List<Expense> allExpenses, Set<String> selectedExpenses, bool isSelectionMode) {

    final sortOrder = ref.watch(expenseSortOrderProvider);
    final showGrouped = ref.watch(showGroupedExpensesProvider) && 
        (sortOrder == ExpenseSortOrder.dateNewest || sortOrder == ExpenseSortOrder.dateOldest);
    final query = ref.watch(searchQueryProvider).toLowerCase();
    final showFavs = ref.watch(showFavoritesOnlyProvider);
    
    final filteredExpenses = allExpenses.where((e) {
      // EMIs still to be paid are only listed in their own category.
      final matchCat = category == 'All' ? e.type != kUnpaidEmi : e.category == category;
      final matchFav = !showFavs || e.isFavorite;
      if (query.isEmpty) return matchCat && matchFav;
      return matchCat && matchFav && (e.title.toLowerCase().contains(query) || e.amount.toString().contains(query));
    }).toList();

    final emi = EmiTotals.forCategory(
      category,
      allExpenses.where((e) => e.category == category).toList(),
      ref.watch(billsProvider),
    );

    // Sort: Pinned first, then by preference
    filteredExpenses.sort((a, b) {
      if (a.isPinned && !b.isPinned) return -1;
      if (!a.isPinned && b.isPinned) return 1;
      
      // EMIs: the next one to pay first, then the rest of the unpaid ones, then
      // the paid ones, newest first.
      if (emi != null && sortOrder == ExpenseSortOrder.dateNewest) {
        final aUnpaid = a.type == kUnpaidEmi, bUnpaid = b.type == kUnpaidEmi;
        if (aUnpaid != bUnpaid) return aUnpaid ? -1 : 1;
        if (aUnpaid) return a.date.compareTo(b.date);
      }

      switch (sortOrder) {
        case ExpenseSortOrder.dateNewest: return b.date.compareTo(a.date);
        case ExpenseSortOrder.dateOldest: return a.date.compareTo(b.date);
        case ExpenseSortOrder.amountHighest: return b.amount.compareTo(a.amount);
        case ExpenseSortOrder.amountLowest: return a.amount.compareTo(b.amount);
        case ExpenseSortOrder.atoz: return a.title.toLowerCase().compareTo(b.title.toLowerCase());
        case ExpenseSortOrder.ztoa: return b.title.toLowerCase().compareTo(a.title.toLowerCase());
      }
    });

    if (filteredExpenses.isEmpty) {
      if (query.isNotEmpty || showFavs) {
        return EmptyState(
          icon: Icons.search_off,
          title: 'No matches',
          subtitle: query.isNotEmpty ? 'No transactions match "$query".' : 'No favourite transactions here.',
        );
      }
      return EmptyState(
        icon: Icons.account_balance_wallet_outlined,
        title: 'Empty Category',
        subtitle: 'No transactions in "$category". Tap + to add one!',
        actionLabel: 'Add Expense',
        onAction: () => createNewExpense(context, ref),
      );
    }



    if (!showGrouped || query.isNotEmpty || emi != null) {
      final firstPaid = emi == null ? -1 : filteredExpenses.indexWhere((e) => emi.emiIds.contains(e.id));
      final list = ListView.builder(
        controller: emi == null ? null : _emiScroll.putIfAbsent(category, ScrollController.new),
        // Room at the end so the + and mic buttons never cover the last EMI.
        padding: EdgeInsets.fromLTRB(16, emi != null ? 0 : 8, 16, emi != null ? _emiListEnd : 8),
        itemCount: filteredExpenses.length,
        itemBuilder: (context, index) {
          final exp = filteredExpenses[index];
          final isSelected = selectedExpenses.contains(exp.id);
          return ExpenseCard(
            key: index == firstPaid ? _firstPaidEmiKeys.putIfAbsent(category, GlobalKey.new) : ValueKey(exp.id),
            expense: exp,
            isEmi: emi?.emiIds.contains(exp.id) ?? false,
            isSelected: isSelected,
            isSelectionMode: isSelectionMode,
            onTap: () {
              if (isSelectionMode) {
                ref.read(selectedExpensesProvider.notifier).toggle(exp.id);
              } else if (exp.isFutureEmi()) {
                showFutureEmiMessage(context, exp.date);
              } else if (exp.isLocked) {
                verifyPasscode(context, ref, onSuccess: () {
                  showDialog(context: context, useRootNavigator: true, builder: (context) => ExpenseDialog(expense: exp));
                });
              } else {
                showDialog(context: context, useRootNavigator: true, builder: (context) => ExpenseDialog(expense: exp));
              }
            },
            onLongPress: () {
              HapticFeedback.mediumImpact();
              ref.read(selectedExpensesProvider.notifier).toggle(exp.id);
            },
            onCheckboxChanged: (val) => ref.read(selectedExpensesProvider.notifier).toggle(exp.id),
            onMorePressed: () => showExpenseOptions(context, ref, exp),
          ).animate().fadeIn(delay: (50 * (index < 8 ? index : 8)).ms, duration: 300.ms).slideY(begin: 0.1, end: 0, curve: Curves.easeOut);
        },
      );
      if (emi == null) return list;
      // The heading stays in place; only the EMIs scroll.
      return Column(
        children: [
          _buildEmiListHeader(
            paid: emi.emiIds.length,
            unpaid: filteredExpenses.where((e) => e.type == kUnpaidEmi).length,
            onPaid: () => _scrollToEmi(category, firstPaid, filteredExpenses.length, paid: true),
            onUnpaid: () => _scrollToEmi(
                category, filteredExpenses.indexWhere((e) => e.type == kUnpaidEmi), filteredExpenses.length),
          ),
          Expanded(
            child: RawScrollbar(
              controller: _emiScroll[category],
              thumbVisibility: true,
              interactive: true, // can be dragged through the 60 EMIs
              thickness: 5,
              radius: const Radius.circular(4),
              thumbColor: Theme.of(context).colorScheme.primary.withValues(alpha: 0.55),
              minThumbLength: 40,
              padding: const EdgeInsets.only(right: 4, bottom: 8),
              child: list,
            ),
          ),
        ],
      );
    }

    // Normal view: Grouped by Date
    final groupedItems = <dynamic>[];
    final daySummaries = <DateTime, Map<String, double>>{};
    
    for (var exp in filteredExpenses) {
      final d = DateTime(exp.date.year, exp.date.month, exp.date.day);
      if (!daySummaries.containsKey(d)) {
        daySummaries[d] = {'in': 0, 'out': 0};
      }
      if (exp.type == 'In') {
        daySummaries[d]!['in'] = daySummaries[d]!['in']! + exp.amount;
      } else if (exp.type == 'Out') {
        daySummaries[d]!['out'] = daySummaries[d]!['out']! + exp.amount;
      }
    }

    DateTime? lastDate;
    for (var exp in filteredExpenses) {
      final d = DateTime(exp.date.year, exp.date.month, exp.date.day);
      if (lastDate == null || d != lastDate) {
        groupedItems.add(d);
        lastDate = d;
      }
      
      final dateKey = DateFormat('yyyy-MM-dd').format(d);
      if (_expandedDates.contains(dateKey)) {
        groupedItems.add(exp);
      }
    }

    return ListView.builder(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      itemCount: groupedItems.length,
      itemBuilder: (context, index) {
        final item = groupedItems[index];
        
        if (item is DateTime) {
          final summary = daySummaries[item]!;
          final balance = summary['in']! - summary['out']!;
          final isToday = DateTime.now().year == item.year && DateTime.now().month == item.month && DateTime.now().day == item.day;
          final isYesterday = DateTime.now().subtract(const Duration(days: 1)).year == item.year && DateTime.now().subtract(const Duration(days: 1)).month == item.month && DateTime.now().subtract(const Duration(days: 1)).day == item.day;
          
          String dateStr = DateFormat('dd MMM yyyy').format(item);
          if (isToday) {
            dateStr = "Today, $dateStr";
          } else if (isYesterday) dateStr = "Yesterday, $dateStr";
          else dateStr = "${DateFormat('EEEE').format(item)}, $dateStr";

          final dateKey = DateFormat('yyyy-MM-dd').format(item);
          final isExpanded = _expandedDates.contains(dateKey);

          final isDarkCtx = Theme.of(context).brightness == Brightness.dark;
          return Padding(
            padding: const EdgeInsets.only(top: 20, bottom: 8, left: 4, right: 4),
            child: InkWell(
              onTap: () {
                setState(() {
                  if (isExpanded) {
                    _expandedDates.remove(dateKey);
                  } else {
                    _expandedDates.add(dateKey);
                  }
                });
              },
              borderRadius: BorderRadius.circular(10),
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
                decoration: BoxDecoration(
                  color: isDarkCtx
                      ? const Color(0xFF0F172A)
                      : Colors.grey.withOpacity(0.05),
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(
                    color: isDarkCtx
                        ? const Color(0xFF1E293B)
                        : Colors.grey.withOpacity(0.12),
                  ),
                ),
                child: Row(
                  children: [
                    Icon(
                      isExpanded ? Icons.keyboard_arrow_down : Icons.keyboard_arrow_right,
                      size: 18,
                      color: isDarkCtx ? const Color(0xFF64748B) : Colors.blueGrey.shade400,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        dateStr,
                        style: TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w800,
                          color: isDarkCtx ? const Color(0xFFCBD5E1) : Colors.blueGrey.shade800,
                          letterSpacing: 0.2,
                        ),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    if (summary['in']! > 0 || summary['out']! > 0)
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                        decoration: BoxDecoration(
                          color: (balance >= 0 ? Colors.green : Colors.red)
                              .withOpacity(isDarkCtx ? 0.15 : 0.1),
                          borderRadius: BorderRadius.circular(6),
                        ),
                        child: Text(
                          '₹${NumberFormat.decimalPattern('en_IN').format(balance % 1 == 0 ? balance.toInt() : balance)}',
                          style: TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w900,
                            color: balance >= 0
                                ? (isDarkCtx ? Colors.green.shade400 : Colors.green.shade700)
                                : (isDarkCtx ? Colors.red.shade400 : Colors.red.shade700),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ),
          );
        }

        final exp = item as Expense;
        final isSelected = selectedExpenses.contains(exp.id);
        return ExpenseCard(
          key: ValueKey(exp.id),
          expense: exp,
          isSelected: isSelected,
          isSelectionMode: isSelectionMode,
          onTap: () {
            if (isSelectionMode) {
              ref.read(selectedExpensesProvider.notifier).toggle(exp.id);
            } else if (exp.isLocked) {
              verifyPasscode(context, ref, onSuccess: () {
                showDialog(context: context, useRootNavigator: true, builder: (context) => ExpenseDialog(expense: exp));
              });
            } else {
              showDialog(context: context, useRootNavigator: true, builder: (context) => ExpenseDialog(expense: exp));
            }
          },
          onLongPress: () {
            if (!isSelectionMode) {
                  ref.read(isSelectionModeProvider.notifier).setState(true);
                  ref.read(selectedExpensesProvider.notifier).toggle(exp.id);
            }
          },
          onCheckboxChanged: (val) => ref.read(selectedExpensesProvider.notifier).toggle(exp.id),
          onMorePressed: () => showExpenseOptions(context, ref, exp),
        );
      },
    );
  }
}
