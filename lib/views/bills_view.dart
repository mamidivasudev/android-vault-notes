import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'dart:io';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';
import 'dart:ui' as ui;
import 'package:flutter/rendering.dart';
import 'package:intl/intl.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../models.dart';
import '../providers.dart';
import '../utils/undo_helpers.dart';
import '../widgets/top_toast.dart';
import '../dialogs/bill_dialog.dart';
import '../notification_service.dart';

class BillsView extends ConsumerStatefulWidget {
  const BillsView({super.key});

  @override
  ConsumerState<BillsView> createState() => _BillsViewState();
}

class _BillsViewState extends ConsumerState<BillsView> {
  int _viewTab = 0; // 0 for list view, 1 for calendar view
  bool _creditBillsExpanded = false;
  bool _loanBillsExpanded = false;
  bool _otherBillsExpanded = false;

  void _showEmiReport(BuildContext context, bool isDark) {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(24))),
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSheetState) {
          final allBills = ref.read(billsProvider);
          final loans = allBills
              .where((b) => b.type == 'Loan' && b.totalEmis != null && b.totalLoanAmount != null)
              .toList();
          final creditCards = allBills
              .where((b) => (b.type ?? 'Credit Card') == 'Credit Card')
              .toList();

          String fmt(double v) => '\u20b9${NumberFormat.decimalPattern('en_IN').format(v)}';

          // FIX: Returns true ONLY when the bill was actually paid in the current month.
          // Previously the green badge was always shown, or was based on hardcoded bank names.
          final now = DateTime.now();
          // Paid for the current billing cycle (follows the due date, so an
          // early payment at the end of the previous month still counts).
          bool isPaidThisMonth(Bill bill) => bill.isPaidForCycle(now);

          Future<void> editLoan(Bill loan) async {
            final leftController = TextEditingController(
              text: loan.amount > 0 ? NumberFormat.decimalPattern('en_IN').format(loan.amount) : '',
            );
            final totalController = TextEditingController(
              text: loan.totalLoanAmount != null
                  ? NumberFormat.decimalPattern('en_IN').format(loan.totalLoanAmount)
                  : '',
            );
            final totalEmisController = TextEditingController(
              text: loan.totalEmis?.toString() ?? '',
            );
            final paidEmisController = TextEditingController(
              text: (loan.paidEmis ?? 0).toString(),
            );
            final interestRateController = TextEditingController(
              text: loan.interestRate?.toString() ?? '',
            );
            final emiAmountController = TextEditingController(
              text: loan.emiAmount != null ? NumberFormat.decimalPattern('en_IN').format(loan.emiAmount!) : '',
            );

            final saved = await showDialog<bool>(
              context: context,
              builder: (dctx) => AlertDialog(
                title: Text('Edit: ${loan.title}'),
                content: SingleChildScrollView(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      TextField(
                        controller: totalController,
                        keyboardType: TextInputType.number,
                        decoration: const InputDecoration(labelText: 'Total Loan Amount (\u20b9)'),
                      ),
                      const SizedBox(height: 8),
                      TextField(
                        controller: emiAmountController,
                        keyboardType: TextInputType.number,
                        decoration: const InputDecoration(labelText: 'EMI Amount / Month (\u20b9)'),
                      ),
                      const SizedBox(height: 8),
                      TextField(
                        controller: leftController,
                        keyboardType: TextInputType.number,
                        decoration: const InputDecoration(labelText: 'Amount Left (\u20b9)'),
                      ),
                      const SizedBox(height: 8),
                      TextField(
                        controller: totalEmisController,
                        keyboardType: TextInputType.number,
                        decoration: const InputDecoration(labelText: 'Total EMIs'),
                      ),
                      const SizedBox(height: 8),
                      TextField(
                        controller: paidEmisController,
                        keyboardType: TextInputType.number,
                        decoration: const InputDecoration(labelText: 'EMIs Paid'),
                      ),
                      const SizedBox(height: 8),
                      TextField(
                        controller: interestRateController,
                        keyboardType: const TextInputType.numberWithOptions(decimal: true),
                        decoration: const InputDecoration(labelText: 'Interest Rate (% p.a.)'),
                      ),
                    ],
                  ),
                ),
                actions: [
                  TextButton(onPressed: () => Navigator.pop(dctx, false), child: const Text('Cancel')),
                  TextButton(
                    onPressed: () => Navigator.pop(dctx, true),
                    child: const Text('Update'),
                  ),
                ],
              ),
            );

            if (saved == true) {
              final newLeft = double.tryParse(leftController.text.replaceAll(RegExp(r'[^0-9.]'), '')) ?? loan.amount;
              final newTotal = double.tryParse(totalController.text.replaceAll(RegExp(r'[^0-9.]'), '')) ?? loan.totalLoanAmount;
              final newTotalEmis = int.tryParse(totalEmisController.text.trim()) ?? loan.totalEmis;
              final newPaidEmis = int.tryParse(paidEmisController.text.trim()) ?? (loan.paidEmis ?? 0);
              final newInterestRate = double.tryParse(interestRateController.text.trim());
              final newEmiAmount = double.tryParse(emiAmountController.text.replaceAll(RegExp(r'[^0-9.]'), ''));

              ref.read(billsProvider.notifier).updateBill(
                loan.copyWith(
                  amount: newLeft,
                  totalLoanAmount: newTotal,
                  emiAmount: newEmiAmount,
                  totalEmis: newTotalEmis,
                  paidEmis: newPaidEmis,
                  interestRate: newInterestRate,
                ),
              );

              setSheetState(() {});

              if (context.mounted) {
                ScaffoldMessenger.of(context).showSnackBar(
                  SnackBar(
                    content: Text('${loan.title} updated'),
                    backgroundColor: Colors.green,
                  ),
                );
              }
            }
          }

          Future<void> deleteLoan(Bill loan) async {
            final confirm = await showDialog<bool>(
              context: context,
              builder: (dctx) => AlertDialog(
                title: const Text('Delete Loan'),
                content: Text('Are you sure you want to delete ${loan.title}?'),
                actions: [
                  TextButton(onPressed: () => Navigator.pop(dctx, false), child: const Text('Cancel')),
                  TextButton(onPressed: () => Navigator.pop(dctx, true), child: const Text('Delete', style: TextStyle(color: Colors.red))),
                ],
              ),
            );
            if (confirm == true && context.mounted) {
              deleteBillsWithUndo(context, ref, [loan], confirm: false);
              setSheetState(() {});
            }
          }

          // FIX: Removed getCreditCardDefaultPaid() function entirely.
          // It was assigning fake paid month counts based on bank name patterns:
          // HDFC->5, SBI->5, IDFC->4, Equitas->1, YES->1.
          // This showed completely wrong "paid history" to the user.
          // Now we ONLY use the real paidEmis field stored in the Bill model.

          Future<void> showPaidMonths(Bill bill) async {
            final bool isCreditCard = bill.type != 'Loan';
            // Use only real paidEmis data — always default to 0, never fake values
            int paidCount = bill.paidEmis ?? 0;

            await showDialog(
              context: context,
              builder: (dctx) => StatefulBuilder(
                builder: (dctx, setDialogState) {
                  // Loans end at the last EMI paid, not at this month, so an
                  // EMI still to be paid is not listed.
                  final history = bill.emiHistory(now);
                  final lastPaid = isCreditCard ? null : DateTime.tryParse('${history.lastOrNull?.cycle ?? bill.lastEmiPaidMonth}-01');
                  final end = lastPaid ?? now;
                  final recorded = {for (final p in bill.payments) p.cycle};
                  final hasEstimates = history.any((p) => !recorded.contains(p.cycle));
                  final money = NumberFormat.decimalPattern('en_IN');
                  List<({String month, String? details})> months = [];
                  for (int i = paidCount - 1; i >= 0; i--) {
                    final d = DateTime(end.year, end.month - i);
                    final p = history.where((p) => p.cycle == billCycleKey(d)).firstOrNull;
                    months.add((
                      month: DateFormat('MMM yyyy').format(d),
                      details: p == null
                          ? null
                          : 'EMI ₹${money.format(p.amount)}${recorded.contains(p.cycle) ? ' · paid on ${DateFormat('d MMM').format(p.date)}' : ' *'}\n'
                              'Loan ₹${money.format(p.principal)} + Interest ₹${money.format(p.interest)}\n'
                              'Loan left ₹${money.format(p.balance)}',
                    ));
                  }

                  return AlertDialog(
                    title: Text('${bill.title} \u2014 Paid Months'),
                    content: SizedBox(
                      width: double.maxFinite,
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          // Credit cards allow user to adjust paid count manually
                          if (isCreditCard) ...[
                            Row(
                              mainAxisAlignment: MainAxisAlignment.spaceBetween,
                              children: [
                                Text(
                                  'Months Paid:',
                                  style: TextStyle(
                                    fontWeight: FontWeight.bold,
                                    color: isDark ? Colors.orange.shade300 : Colors.orange.shade700,
                                  ),
                                ),
                                Row(
                                  children: [
                                    IconButton(
                                      icon: const Icon(Icons.remove_circle_outline),
                                      color: Colors.red.shade400,
                                      onPressed: paidCount > 0
                                          ? () {
                                              setDialogState(() => paidCount--);
                                              ref.read(billsProvider.notifier).updateBill(
                                                    bill.copyWith(paidEmis: paidCount),
                                                  );
                                              setSheetState(() {});
                                            }
                                          : null,
                                    ),
                                    Text(
                                      '$paidCount',
                                      style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
                                    ),
                                    IconButton(
                                      icon: const Icon(Icons.add_circle_outline),
                                      color: Colors.green.shade600,
                                      onPressed: () {
                                        setDialogState(() => paidCount++);
                                        ref.read(billsProvider.notifier).updateBill(
                                              bill.copyWith(paidEmis: paidCount),
                                            );
                                        setSheetState(() {});
                                      },
                                    ),
                                  ],
                                ),
                              ],
                            ),
                            const Divider(),
                          ],
                          if (paidCount == 0)
                            const Padding(
                              padding: EdgeInsets.symmetric(vertical: 8),
                              child: Text(
                                'No months recorded yet.',
                                style: TextStyle(color: Colors.grey),
                              ),
                            )
                          else ...[
                            Flexible(
                              child: SingleChildScrollView(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: months
                                      .map((m) => Padding(
                                            padding: const EdgeInsets.symmetric(vertical: 4),
                                            child: Row(
                                              children: [
                                                Icon(Icons.check_circle_outline, size: 14, color: Colors.green.shade600),
                                                const SizedBox(width: 8),
                                                Expanded(
                                                  child: Column(
                                                    crossAxisAlignment: CrossAxisAlignment.start,
                                                    children: [
                                                      Text(m.month, style: const TextStyle(fontSize: 15)),
                                                      if (m.details != null)
                                                        Text(m.details!, style: const TextStyle(fontSize: 12, color: Colors.grey)),
                                                    ],
                                                  ),
                                                ),
                                              ],
                                            ),
                                          ))
                                      .toList(),
                                ),
                              ),
                            ),
                            if (hasEstimates)
                              const Padding(
                                padding: EdgeInsets.only(top: 8),
                                child: Text(
                                  '* Worked out from your loan balance. The bank may differ a little.',
                                  style: TextStyle(fontSize: 12, color: Colors.grey),
                                ),
                              ),
                          ],
                        ],
                      ),
                    ),
                    actions: [
                      TextButton(
                        onPressed: () => Navigator.pop(dctx),
                        child: const Text('Close'),
                      ),
                    ],
                  );
                },
              ),
            );
          }

          return Container(
            height: MediaQuery.of(context).size.height * 0.82,
            decoration: BoxDecoration(
              color: isDark ? const Color(0xFF0F172A) : Colors.white,
              borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
            ),
            child: Column(
              children: [
                // Handle bar
                Container(
                  height: 4,
                  width: 40,
                  margin: const EdgeInsets.only(top: 12, bottom: 4),
                  decoration: BoxDecoration(
                    color: Colors.grey.shade300,
                    borderRadius: BorderRadius.circular(8),
                  ),
                ),
                // Header
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
                  child: Row(
                    children: [
                      Container(
                        padding: const EdgeInsets.all(8),
                        decoration: BoxDecoration(
                          color: Colors.orange.withOpacity(0.12),
                          borderRadius: BorderRadius.circular(10),
                        ),
                        child: Icon(Icons.receipt_long,
                            color: isDark ? Colors.orange.shade400 : Colors.orange.shade700,
                            size: 20),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'EMIs',
                              style: TextStyle(
                                fontSize: 16,
                                fontWeight: FontWeight.bold,
                                color: isDark ? Colors.white : Colors.black87,
                              ),
                            ),
                            Text(
                              '${loans.length} loan${loans.length == 1 ? '' : 's'} \u00b7 ${creditCards.length} credit card${creditCards.length == 1 ? '' : 's'}',
                              style: TextStyle(
                                fontSize: 12,
                                color: isDark ? Colors.white54 : Colors.black45,
                              ),
                            ),
                          ],
                        ),
                      ),
                      IconButton(
                        padding: EdgeInsets.zero,
                        constraints: const BoxConstraints(minWidth: 32, minHeight: 32),
                        icon: Icon(Icons.close, color: isDark ? Colors.white54 : Colors.black45),
                        onPressed: () => Navigator.pop(ctx),
                      ),
                    ],
                  ),
                ),
                Divider(height: 1, thickness: 0.5, color: isDark ? Colors.white12 : Colors.black12),
                // Content
                Expanded(
                  child: SafeArea(
                    top: false,
                    child: ListView(
                      padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
                      children: [
                        // ── LOANS SECTION ──────────────────────────────────
                        if (loans.isNotEmpty) ...[
                          Padding(
                            padding: const EdgeInsets.only(bottom: 10),
                            child: Text(
                              'LOANS',
                              style: TextStyle(
                                fontWeight: FontWeight.bold,
                                fontSize: 12,
                                letterSpacing: 1.0,
                                color: isDark ? Colors.white38 : Colors.black38,
                              ),
                            ),
                          ),
                          ...loans.map((loan) {
                            final paid = loan.paidEmis ?? 0;
                            final total = loan.totalEmis!;
                            final emisLeft = total - paid;
                            final amountLeft = loan.amount;
                            final progress = total > 0 ? (paid / total).clamp(0.0, 1.0) : 0.0;
                            // FIX: Only show the green badge if the bill is actually paid this month
                            final paidThisMonth = isPaidThisMonth(loan);

                            return Container(
                              margin: const EdgeInsets.only(bottom: 12),
                              padding: const EdgeInsets.all(14),
                              decoration: BoxDecoration(
                                color: isDark ? const Color(0xFF1E293B) : Colors.grey.shade50,
                                borderRadius: BorderRadius.circular(14),
                                border: Border.all(
                                  color: isDark ? Colors.white12 : Colors.black12,
                                  width: 1,
                                ),
                              ),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Row(
                                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                    children: [
                                      Expanded(
                                        child: Text(
                                          loan.title,
                                          style: TextStyle(
                                            fontWeight: FontWeight.bold,
                                            fontSize: 14,
                                            color: isDark ? Colors.white : Colors.black87,
                                          ),
                                        ),
                                      ),
                                      Row(
                                        children: [
                                          PopupMenuButton<String>(
                                            padding: EdgeInsets.zero,
                                            icon: Icon(Icons.more_vert, size: 18,
                                                color: isDark ? Colors.grey.shade400 : Colors.grey.shade600),
                                            tooltip: 'Options',
                                            onSelected: (val) {
                                              if (val == 'edit') editLoan(loan);
                                              else if (val == 'delete') deleteLoan(loan);
                                            },
                                            itemBuilder: (context) => [
                                              const PopupMenuItem(value: 'edit', child: Text('Edit')),
                                              const PopupMenuItem(value: 'delete', child: Text('Delete')),
                                            ],
                                          ),
                                          // FIX: Only show green badge when paid this month
                                          if (paidThisMonth)
                                            Container(
                                              margin: const EdgeInsets.only(right: 4),
                                              padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 4),
                                              decoration: BoxDecoration(
                                                color: Colors.green.shade600,
                                                borderRadius: BorderRadius.circular(6),
                                              ),
                                              child: Row(
                                                mainAxisSize: MainAxisSize.min,
                                                children: [
                                                  Text(
                                                    DateFormat.MMM().format(now),
                                                    style: const TextStyle(
                                                      fontSize: 10,
                                                      fontWeight: FontWeight.bold,
                                                      color: Colors.white,
                                                    ),
                                                  ),
                                                  const SizedBox(width: 4),
                                                  const Icon(Icons.check_circle, color: Colors.white, size: 12),
                                                ],
                                              ),
                                            ),
                                        ],
                                      ),
                                    ],
                                  ),
                                  const SizedBox(height: 8),
                                  Row(
                                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                    children: [
                                      Text(
                                        'Total: ${fmt(loan.totalLoanAmount ?? 0)}',
                                        style: TextStyle(
                                          fontSize: 13,
                                          color: isDark ? Colors.white70 : Colors.black54,
                                        ),
                                      ),
                                      Text(
                                        'Left: ${fmt(amountLeft)}',
                                        style: const TextStyle(
                                          color: Colors.red,
                                          fontWeight: FontWeight.bold,
                                          fontSize: 13,
                                        ),
                                      ),
                                    ],
                                  ),
                                  if (loan.interestRate != null) ...[
                                    const SizedBox(height: 4),
                                    Text(
                                      'Interest: ${loan.interestRate}% p.a.',
                                      style: TextStyle(
                                        fontSize: 12,
                                        fontWeight: FontWeight.w500,
                                        color: isDark ? Colors.orange.shade300 : Colors.orange.shade800,
                                      ),
                                    ),
                                  ],
                                  const SizedBox(height: 8),
                                  // Progress bar
                                  ClipRRect(
                                    borderRadius: BorderRadius.circular(4),
                                    child: LinearProgressIndicator(
                                      value: progress,
                                      minHeight: 6,
                                      backgroundColor: isDark ? Colors.white12 : Colors.black12,
                                      valueColor: AlwaysStoppedAnimation<Color>(
                                        isDark ? Colors.green.shade400 : Colors.green.shade600,
                                      ),
                                    ),
                                  ),
                                  const SizedBox(height: 8),
                                  Row(
                                    children: [
                                      Text(
                                        'Total: $total EMIs',
                                        style: TextStyle(
                                          fontSize: 12,
                                          color: isDark ? Colors.white54 : Colors.black45,
                                        ),
                                      ),
                                      const SizedBox(width: 16),
                                      Text(
                                        'Paid: $paid',
                                        style: TextStyle(
                                          fontSize: 12,
                                          fontWeight: FontWeight.bold,
                                          color: isDark ? Colors.green.shade400 : Colors.green.shade700,
                                        ),
                                      ),
                                      const SizedBox(width: 16),
                                      Text(
                                        'Left: $emisLeft',
                                        style: TextStyle(
                                          fontSize: 12,
                                          fontWeight: FontWeight.bold,
                                          color: isDark ? Colors.orange.shade300 : Colors.orange.shade700,
                                        ),
                                      ),
                                    ],
                                  ),
                                  ..._emiBreakdown(loan, isDark, () => showPaidMonths(loan)),
                                ],
                              ),
                            );
                          }),
                          const SizedBox(height: 8),
                        ],

                        // ── CREDIT CARDS SECTION ────────────────────────────
                        if (creditCards.isNotEmpty) ...[
                          Padding(
                            padding: const EdgeInsets.only(bottom: 10),
                            child: Text(
                              'CREDIT CARDS',
                              style: TextStyle(
                                fontWeight: FontWeight.bold,
                                fontSize: 12,
                                letterSpacing: 1.0,
                                color: isDark ? Colors.white38 : Colors.black38,
                              ),
                            ),
                          ),
                          ...creditCards.map((card) {
                            // FIX: Use real isPaidThisMonth — not the always-true (card.isPaid || !card.isPaid)
                            final paidThisMonth = isPaidThisMonth(card);

                            return Container(
                              margin: const EdgeInsets.only(bottom: 10),
                              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                              decoration: BoxDecoration(
                                color: isDark ? const Color(0xFF1E293B) : Colors.grey.shade50,
                                borderRadius: BorderRadius.circular(14),
                                border: Border.all(
                                  color: paidThisMonth
                                      ? Colors.green.withOpacity(0.35)
                                      : (isDark ? Colors.white12 : Colors.black12),
                                  width: 1,
                                ),
                              ),
                              child: Row(
                                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                children: [
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment: CrossAxisAlignment.start,
                                      children: [
                                        Text(
                                          card.title,
                                          style: TextStyle(
                                            fontWeight: FontWeight.bold,
                                            fontSize: 14,
                                            color: isDark ? Colors.white : Colors.black87,
                                          ),
                                        ),
                                        if (card.amount > 0) ...[
                                          const SizedBox(height: 4),
                                          Text(
                                            fmt(card.amount),
                                            style: TextStyle(
                                              color: isDark ? Colors.orange.shade300 : Colors.orange.shade700,
                                              fontWeight: FontWeight.bold,
                                              fontSize: 13,
                                            ),
                                          ),
                                        ],
                                      ],
                                    ),
                                  ),
                                  Row(
                                    children: [
                                      // FIX: Show green "Paid" badge ONLY when actually paid this month
                                      if (paidThisMonth)
                                        Container(
                                          margin: const EdgeInsets.only(right: 4),
                                          padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 4),
                                          decoration: BoxDecoration(
                                            color: Colors.green.shade600,
                                            borderRadius: BorderRadius.circular(6),
                                          ),
                                          child: Row(
                                            mainAxisSize: MainAxisSize.min,
                                            children: [
                                              Text(
                                                DateFormat.MMM().format(now),
                                                style: const TextStyle(
                                                  fontSize: 10,
                                                  fontWeight: FontWeight.bold,
                                                  color: Colors.white,
                                                ),
                                              ),
                                              const SizedBox(width: 4),
                                              const Icon(Icons.check_circle, color: Colors.white, size: 12),
                                            ],
                                          ),
                                        ),
                                      // FIX: Show "Unpaid" badge when not paid this month
                                      if (!paidThisMonth)
                                        Container(
                                          margin: const EdgeInsets.only(right: 4),
                                          padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 4),
                                          decoration: BoxDecoration(
                                            color: Colors.orange.shade100,
                                            borderRadius: BorderRadius.circular(6),
                                          ),
                                          child: Text(
                                            'Unpaid',
                                            style: TextStyle(
                                              fontSize: 10,
                                              fontWeight: FontWeight.bold,
                                              color: Colors.orange.shade800,
                                            ),
                                          ),
                                        ),
                                      IconButton(
                                        padding: EdgeInsets.zero,
                                        constraints: const BoxConstraints(minWidth: 32, minHeight: 32),
                                        icon: Icon(Icons.info_outline, size: 20,
                                            color: isDark ? Colors.grey.shade400 : Colors.grey.shade600),
                                        tooltip: 'Paid Months',
                                        onPressed: () => showPaidMonths(card),
                                      ),
                                    ],
                                  ),
                                ],
                              ),
                            );
                          }),
                        ],

                        // ── EMPTY STATE ──────────────────────────────────────
                        if (loans.isEmpty && creditCards.isEmpty)
                          Padding(
                            padding: const EdgeInsets.all(32),
                            child: Center(
                              child: Text(
                                'No active bills found.',
                                style: TextStyle(color: isDark ? Colors.white38 : Colors.black38),
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          );
        },
      ),
    );
  }


  Future<void> _showMonthlyReport(List<Bill> allBills) async {
    await ref.read(vaultServiceProvider).saveCurrentMonthSnapshot(allBills);
    var reports = await ref.read(vaultServiceProvider).loadMonthlyReports();
    if (!context.mounted) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      const seenKey = 'monthly_report_seen';
      final seen = prefs.getBool(seenKey) ?? false;
      if (!seen) {
        await showDialog(
          context: context,
          builder: (dctx) => AlertDialog(
            title: const Text('Monthly Report — Notes'),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: const [
                Text('• The current month is automatically updated when you mark a bill as paid or open this report (unless you edited it by hand).'),
                SizedBox(height: 6),
                Text('• Use the edit (calendar) button to change any month\'s saved values.'),
                SizedBox(height: 6),
                Text('• Snapshots are saved to monthly_reports.json and included in the Drive backup.'),
                SizedBox(height: 6),
                Text('• Tap a month with details to expand it.'),
              ],
            ),
            actions: [TextButton(onPressed: () => Navigator.pop(dctx), child: const Text('Got it'))],
          ),
        );
        await prefs.setBool(seenKey, true);
      }
    } catch (e) {
      // ignore prefs errors
    }

    final Set<int> expandedIndices = {};
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(24))),
      builder: (ctx) => StatefulBuilder(builder: (ctx, setModalState) {
        DateTime start;
        final paidBills = allBills.where((b) => b.lastPaidDate != null).toList();
        if (paidBills.isEmpty) {
          start = DateTime(DateTime.now().year, 1, 1);
        } else {
          final sorted = List<Bill>.from(paidBills)..sort((a, b) => a.lastPaidDate!.compareTo(b.lastPaidDate!));
          start = DateTime(sorted.first.lastPaidDate!.year, sorted.first.lastPaidDate!.month, 1);
        }
        
        if (reports.isNotEmpty) {
          for (var r in reports) {
            final y = r['year'] as int;
            final m = r['month'] as int;
            final dt = DateTime(y, m, 1);
            if (dt.isBefore(start)) {
              start = dt;
            }
          }
        }
        // End date is current month + 1 year
        final end = DateTime(DateTime.now().year, DateTime.now().month, 1).add(const Duration(days: 365));
        final monthsCount =
            (end.year - start.year) * 12 + (end.month - start.month) + 1;
        final months = List.generate(monthsCount, (i) {
          final dt = DateTime(start.year, start.month + i, 1);
          final label = '${DateFormat.MMM().format(dt)} ${dt.year}';
          final found = reports.firstWhere(
                  (r) => r['year'] == dt.year && r['month'] == dt.month,
              orElse: () => <String, dynamic>{});
          final recorded = (found as Map).isNotEmpty;
          final credit =
          recorded ? (found['credit'] as num?)?.toDouble() ?? 0.0 : 0.0;
          final loan =
          recorded ? (found['loan'] as num?)?.toDouble() ?? 0.0 : 0.0;
          return {
            'label': label,
            'credit': credit,
            'loan': loan,
            'creditDetails': found['creditDetails'] ?? [],
            'loanDetails': found['loanDetails'] ?? [],
            'recorded': recorded,
            'dt': dt,
          };
        });

        String fmt(double v) =>
            '₹${NumberFormat.decimalPattern('en_IN').format(v)}';

        final isDark =
            Theme.of(context).brightness == Brightness.dark;

        return Container(
          height: MediaQuery.of(context).size.height * 0.82,
          decoration: BoxDecoration(
            color: isDark ? const Color(0xFF0F172A) : Colors.white,
            borderRadius:
            const BorderRadius.vertical(top: Radius.circular(24)),
          ),
          child: Column(
            children: [
              // Handle bar
              Container(
                height: 4,
                width: 40,
                margin: const EdgeInsets.only(top: 12, bottom: 4),
                decoration: BoxDecoration(
                  color: Colors.grey.shade300,
                  borderRadius: BorderRadius.circular(8),
                ),
              ),
              // Header
              Padding(
                padding:
                const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
                child: Row(
                  children: [
                    Container(
                      padding: const EdgeInsets.all(8),
                      decoration: BoxDecoration(
                        color: const Color(0xFF1D63D2).withOpacity(0.1),
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: const Icon(Icons.bar_chart_rounded,
                          color: Color(0xFF1D63D2), size: 20),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Monthly Report',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 16,
                              fontWeight: FontWeight.bold,
                              color: isDark ? Colors.white : Colors.black87,
                            ),
                          ),
                          Text(
                            months.isEmpty
                                ? ''
                                : '${months.first['label']} – ${months.last['label']}',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 12,
                              color: isDark ? Colors.white54 : Colors.black45,
                            ),
                          ),
                        ],
                      ),
                    ),


                    IconButton(
                      padding: EdgeInsets.zero,
                      constraints: const BoxConstraints(minWidth: 32, minHeight: 32),
                      iconSize: 22,
                      icon: Icon(Icons.add_circle_outline, color: isDark ? Colors.blue.shade400 : Colors.blue.shade700),
                      tooltip: 'Add Previous Data',
                      onPressed: () async {
                        int selectedMonth = DateTime.now().month;
                        final yearController = TextEditingController(text: DateTime.now().year.toString());
                        final bankController = TextEditingController();
                        final amountController = TextEditingController();
                        String selectedType = 'Credit Card';

                        final res = await showDialog<bool>(
                          context: context,
                          builder: (dctx) => StatefulBuilder(
                            builder: (dctx, setDialogState) => AlertDialog(
                              title: const Text('Add Data'),
                              content: SingleChildScrollView(
                                child: Column(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    DropdownButtonFormField<String>(
                                      value: selectedType,
                                      decoration: const InputDecoration(labelText: 'Type'),
                                      items: ['Credit Card', 'Loan'].map((t) => DropdownMenuItem(value: t, child: Text(t))).toList(),
                                      onChanged: (v) => setDialogState(() => selectedType = v!),
                                    ),
                                    const SizedBox(height: 8),
                                    Row(
                                      children: [
                                        Expanded(
                                          child: DropdownButtonFormField<int>(
                                            value: selectedMonth,
                                            decoration: const InputDecoration(labelText: 'Month'),
                                            items: List.generate(12, (i) => DropdownMenuItem(value: i + 1, child: Text(DateFormat.MMM().format(DateTime(2000, i + 1))))),
                                            onChanged: (v) => setDialogState(() => selectedMonth = v!),
                                          ),
                                        ),
                                        const SizedBox(width: 8),
                                        Expanded(
                                          child: TextField(
                                            controller: yearController,
                                            keyboardType: TextInputType.number,
                                            decoration: const InputDecoration(labelText: 'Year'),
                                          ),
                                        ),
                                      ],
                                    ),
                                    const SizedBox(height: 8),
                                    TextField(
                                      controller: bankController,
                                      decoration: const InputDecoration(labelText: 'Bank / Title'),
                                    ),
                                    const SizedBox(height: 8),
                                    TextField(
                                      controller: amountController,
                                      keyboardType: TextInputType.number,
                                      decoration: const InputDecoration(labelText: 'Amount'),
                                    ),
                                  ],
                                ),
                              ),
                              actions: [
                                TextButton(onPressed: () => Navigator.pop(dctx, false), child: const Text('Cancel')),
                                TextButton(
                                  onPressed: () async {
                                    if (bankController.text.isEmpty || amountController.text.isEmpty) return;
                                    
                                    int y = int.tryParse(yearController.text) ?? DateTime.now().year;
                                    double amt = double.tryParse(amountController.text.replaceAll(RegExp(r'[^0-9.]'), '')) ?? 0.0;
                                    
                                    final currentReports = await ref.read(vaultServiceProvider).loadMonthlyReports();
                                    final existing = currentReports.firstWhere((r) => r['year'] == y && r['month'] == selectedMonth, orElse: () => <String, dynamic>{});
                                    
                                    List<Map<String, dynamic>> creditDetails = (existing['creditDetails'] as List?)?.cast<Map<String, dynamic>>() ?? [];
                                    List<Map<String, dynamic>> loanDetails = (existing['loanDetails'] as List?)?.cast<Map<String, dynamic>>() ?? [];
                                    
                                    if (selectedType == 'Credit Card') {
                                      final idx = creditDetails.indexWhere((x) => x['title'] == bankController.text);
                                      if (idx != -1) {
                                        creditDetails[idx] = Map<String, dynamic>.from(creditDetails[idx])..['amount'] = amt;
                                      } else {
                                        creditDetails.add({'title': bankController.text, 'amount': amt});
                                      }
                                    } else {
                                      final idx = loanDetails.indexWhere((x) => x['title'] == bankController.text);
                                      if (idx != -1) {
                                        loanDetails[idx] = Map<String, dynamic>.from(loanDetails[idx])..['amount'] = amt;
                                      } else {
                                        loanDetails.add({'title': bankController.text, 'amount': amt});
                                      }
                                    }
                                    
                                    double cTotal = creditDetails.fold<double>(0.0, (s, x) => s + (x['amount'] as num).toDouble());
                                    double lTotal = loanDetails.fold<double>(0.0, (s, x) => s + (x['amount'] as num).toDouble());
                                    
                                    await ref.read(vaultServiceProvider).addOrUpdateMonthlySnapshot(
                                      y, selectedMonth, cTotal, lTotal,
                                      creditDetails: creditDetails,
                                      loanDetails: loanDetails,
                                      manual: true,
                                    );
                                    Navigator.pop(dctx, true);
                                  },
                                  child: const Text('Add'),
                                ),
                              ],
                            ),
                          ),
                        );

                        if (res == true) {
                          final newReports = await ref.read(vaultServiceProvider).loadMonthlyReports();
                          setModalState(() {
                            reports = newReports;
                          });
                          if (context.mounted) {
                            ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Added successfully')));
                          }
                        }
                      },
                    ),
                    IconButton(
                      padding: EdgeInsets.zero,
                      constraints: const BoxConstraints(minWidth: 32, minHeight: 32),
                      iconSize: 22,
                      icon: Icon(Icons.edit_calendar, color: isDark ? Colors.orange.shade400 : Colors.orange.shade700),
                      tooltip: 'Edit Previous Data',
                      onPressed: () async {
                        int selectedMonth = DateTime.now().month;
                        final yearController = TextEditingController(text: DateTime.now().year.toString());
                        
                        bool hasData = false;
                        double rawCredit = 0.0;
                        double rawLoan = 0.0;
                        List<Map<String, dynamic>> creditDetails = [];
                        List<Map<String, dynamic>> loanDetails = [];
                        List<TextEditingController> creditControllers = [];
                        List<TextEditingController> loanControllers = [];
                        TextEditingController? rawCreditController;
                        TextEditingController? rawLoanController;
                        
                        void loadData(int m, int y) {
                          final existing = reports.firstWhere((r) => r['year'] == y && r['month'] == m, orElse: () => <String, dynamic>{});
                          hasData = (existing as Map).isNotEmpty;
                          if (hasData) {
                            rawCredit = (existing['credit'] as num?)?.toDouble() ?? 0.0;
                            rawLoan = (existing['loan'] as num?)?.toDouble() ?? 0.0;
                            creditDetails = (existing['creditDetails'] as List?)?.cast<Map<String, dynamic>>() ?? [];
                            loanDetails = (existing['loanDetails'] as List?)?.cast<Map<String, dynamic>>() ?? [];
                            
                            creditControllers = creditDetails.map((d) => TextEditingController(text: NumberFormat.decimalPattern('en_IN').format((d['amount'] as num).toDouble()))).toList();
                            loanControllers = loanDetails.map((d) => TextEditingController(text: NumberFormat.decimalPattern('en_IN').format((d['amount'] as num).toDouble()))).toList();
                            
                            if (creditDetails.isEmpty && loanDetails.isEmpty) {
                              rawCreditController = TextEditingController(text: rawCredit > 0 ? NumberFormat.decimalPattern('en_IN').format(rawCredit) : '');
                              rawLoanController = TextEditingController(text: rawLoan > 0 ? NumberFormat.decimalPattern('en_IN').format(rawLoan) : '');
                            } else {
                              rawCreditController = null;
                              rawLoanController = null;
                            }
                          } else {
                            creditDetails = [];
                            loanDetails = [];
                            creditControllers = [];
                            loanControllers = [];
                            rawCreditController = null;
                            rawLoanController = null;
                          }
                        }
                        
                        loadData(selectedMonth, DateTime.now().year);

                        bool? sheetResult;
                        await showModalBottomSheet(
                          context: context,
                          isScrollControlled: true,
                          shape: const RoundedRectangleBorder(
                              borderRadius: BorderRadius.vertical(top: Radius.circular(24))),
                          builder: (dctx) => StatefulBuilder(
                            builder: (dctx, setSheetState) {
                              void onMonthYearChanged() {
                                int y = int.tryParse(yearController.text) ?? DateTime.now().year;
                                loadData(selectedMonth, y);
                                setSheetState(() {});
                              }

                              return Padding(
                                padding: EdgeInsets.only(bottom: MediaQuery.of(dctx).viewInsets.bottom),
                                child: Container(
                                  constraints: BoxConstraints(maxHeight: MediaQuery.of(context).size.height * 0.85),
                                  decoration: BoxDecoration(
                                    color: isDark ? const Color(0xFF0F172A) : Colors.white,
                                    borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
                                  ),
                                  child: Column(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      // Handle bar
                                      Container(
                                        height: 4,
                                        width: 40,
                                        margin: const EdgeInsets.only(top: 12, bottom: 4),
                                        decoration: BoxDecoration(
                                          color: Colors.grey.shade300,
                                          borderRadius: BorderRadius.circular(8),
                                        ),
                                      ),
                                      // Header
                                      Padding(
                                        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                                        child: Row(
                                          children: [
                                            Container(
                                              padding: const EdgeInsets.all(8),
                                              decoration: BoxDecoration(
                                                color: Colors.orange.withOpacity(0.12),
                                                borderRadius: BorderRadius.circular(10),
                                              ),
                                              child: Icon(Icons.edit_calendar,
                                                  color: isDark ? Colors.orange.shade400 : Colors.orange.shade700,
                                                  size: 20),
                                            ),
                                            const SizedBox(width: 12),
                                            Expanded(
                                              child: Text(
                                                'Edit Data',
                                                style: TextStyle(
                                                  fontSize: 16,
                                                  fontWeight: FontWeight.bold,
                                                  color: isDark ? Colors.white : Colors.black87,
                                                ),
                                              ),
                                            ),
                                            IconButton(
                                              padding: EdgeInsets.zero,
                                              constraints: const BoxConstraints(minWidth: 32, minHeight: 32),
                                              icon: Icon(Icons.close, color: isDark ? Colors.white54 : Colors.black45),
                                              onPressed: () => Navigator.pop(dctx),
                                            ),
                                          ],
                                        ),
                                      ),
                                      Divider(height: 1, thickness: 0.5, color: isDark ? Colors.white12 : Colors.black12),
                                      // Month & Year pickers
                                      Padding(
                                        padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
                                        child: Row(
                                          children: [
                                            Expanded(
                                              child: Column(
                                                crossAxisAlignment: CrossAxisAlignment.start,
                                                children: [
                                                  Text('Month',
                                                    style: TextStyle(fontSize: 11, fontWeight: FontWeight.w600,
                                                        color: isDark ? Colors.white38 : Colors.black38, letterSpacing: 0.5)),
                                                  const SizedBox(height: 4),
                                                  DropdownButtonFormField<int>(
                                                    value: selectedMonth,
                                                    decoration: InputDecoration(
                                                      isDense: true,
                                                      contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                                                      border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                                                    ),
                                                    items: List.generate(12, (i) => DropdownMenuItem(
                                                        value: i + 1,
                                                        child: Text(DateFormat.MMM().format(DateTime(2000, i + 1))))),
                                                    onChanged: (v) {
                                                      selectedMonth = v!;
                                                      onMonthYearChanged();
                                                    },
                                                  ),
                                                ],
                                              ),
                                            ),
                                            const SizedBox(width: 12),
                                            Expanded(
                                              child: Column(
                                                crossAxisAlignment: CrossAxisAlignment.start,
                                                children: [
                                                  Text('Year',
                                                    style: TextStyle(fontSize: 11, fontWeight: FontWeight.w600,
                                                        color: isDark ? Colors.white38 : Colors.black38, letterSpacing: 0.5)),
                                                  const SizedBox(height: 4),
                                                  TextField(
                                                    controller: yearController,
                                                    keyboardType: TextInputType.number,
                                                    decoration: InputDecoration(
                                                      isDense: true,
                                                      contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                                                      border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                                                    ),
                                                    onChanged: (_) => onMonthYearChanged(),
                                                  ),
                                                ],
                                              ),
                                            ),
                                          ],
                                        ),
                                      ),
                                      const SizedBox(height: 12),
                                      Divider(height: 1, thickness: 0.5, color: isDark ? Colors.white12 : Colors.black12),
                                      // Scrollable content
                                      Flexible(
                                        child: SingleChildScrollView(
                                          padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
                                          child: Column(
                                            crossAxisAlignment: CrossAxisAlignment.start,
                                            mainAxisSize: MainAxisSize.min,
                                            children: [
                                              if (hasData && creditDetails.isEmpty && loanDetails.isEmpty) ...[
                                                TextField(
                                                  controller: rawCreditController,
                                                  keyboardType: TextInputType.number,
                                                  decoration: InputDecoration(
                                                    labelText: 'Credit amount',
                                                    border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                                                    isDense: true,
                                                  ),
                                                ),
                                                const SizedBox(height: 10),
                                                TextField(
                                                  controller: rawLoanController,
                                                  keyboardType: TextInputType.number,
                                                  decoration: InputDecoration(
                                                    labelText: 'Loan amount',
                                                    border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                                                    isDense: true,
                                                  ),
                                                ),
                                                const SizedBox(height: 12),
                                              ],
                                              if (creditDetails.isNotEmpty) ...[
                                                Padding(
                                                  padding: const EdgeInsets.only(bottom: 8),
                                                  child: Text('Credit Cards',
                                                    style: TextStyle(
                                                      fontWeight: FontWeight.bold,
                                                      fontSize: 13,
                                                      letterSpacing: 0.5,
                                                      color: isDark ? Colors.orange.shade300 : Colors.orange.shade700,
                                                    )),
                                                ),
                                                for (int i = 0; i < creditDetails.length; i++)
                                                  Container(
                                                    margin: const EdgeInsets.only(bottom: 8),
                                                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
                                                    decoration: BoxDecoration(
                                                      color: isDark ? const Color(0xFF1E293B) : Colors.grey.shade50,
                                                      borderRadius: BorderRadius.circular(12),
                                                      border: Border.all(color: isDark ? Colors.white12 : Colors.black12),
                                                    ),
                                                    child: Row(
                                                      children: [
                                                        Expanded(
                                                          child: TextField(
                                                            controller: creditControllers[i],
                                                            keyboardType: TextInputType.number,
                                                            decoration: InputDecoration(
                                                              labelText: creditDetails[i]['title'],
                                                              border: InputBorder.none,
                                                              isDense: true,
                                                            ),
                                                          ),
                                                        ),
                                                        IconButton(
                                                          icon: Icon(Icons.delete_outline, color: Colors.red.shade400, size: 20),
                                                          padding: EdgeInsets.zero,
                                                          constraints: const BoxConstraints(minWidth: 32, minHeight: 32),
                                                          onPressed: () async {
                                                            final confirm = await showDialog<bool>(
                                                              context: context,
                                                              builder: (c) => AlertDialog(
                                                                title: const Text('Delete Entry'),
                                                                content: const Text('Are you sure you want to remove this entry?'),
                                                                actions: [
                                                                  TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Cancel')),
                                                                  TextButton(onPressed: () => Navigator.pop(c, true), child: const Text('Delete', style: TextStyle(color: Colors.red))),
                                                                ],
                                                              ),
                                                            );
                                                            if (confirm == true) {
                                                              creditDetails.removeAt(i);
                                                              creditControllers.removeAt(i);
                                                              setSheetState(() {});
                                                            }
                                                          },
                                                        ),
                                                      ],
                                                    ),
                                                  ),
                                                const SizedBox(height: 8),
                                              ],
                                              if (loanDetails.isNotEmpty) ...[
                                                Padding(
                                                  padding: const EdgeInsets.only(bottom: 8),
                                                  child: Text('Loans',
                                                    style: TextStyle(
                                                      fontWeight: FontWeight.bold,
                                                      fontSize: 13,
                                                      letterSpacing: 0.5,
                                                      color: isDark ? Colors.blue.shade300 : const Color(0xFF1D63D2),
                                                    )),
                                                ),
                                                for (int i = 0; i < loanDetails.length; i++)
                                                  Container(
                                                    margin: const EdgeInsets.only(bottom: 8),
                                                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
                                                    decoration: BoxDecoration(
                                                      color: isDark ? const Color(0xFF1E293B) : Colors.grey.shade50,
                                                      borderRadius: BorderRadius.circular(12),
                                                      border: Border.all(color: isDark ? Colors.white12 : Colors.black12),
                                                    ),
                                                    child: Row(
                                                      children: [
                                                        Expanded(
                                                          child: TextField(
                                                            controller: loanControllers[i],
                                                            keyboardType: TextInputType.number,
                                                            decoration: InputDecoration(
                                                              labelText: loanDetails[i]['title'],
                                                              border: InputBorder.none,
                                                              isDense: true,
                                                            ),
                                                          ),
                                                        ),
                                                        IconButton(
                                                          icon: Icon(Icons.delete_outline, color: Colors.red.shade400, size: 20),
                                                          padding: EdgeInsets.zero,
                                                          constraints: const BoxConstraints(minWidth: 32, minHeight: 32),
                                                          onPressed: () async {
                                                            final confirm = await showDialog<bool>(
                                                              context: context,
                                                              builder: (c) => AlertDialog(
                                                                title: const Text('Delete Entry'),
                                                                content: const Text('Are you sure you want to remove this entry?'),
                                                                actions: [
                                                                  TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Cancel')),
                                                                  TextButton(onPressed: () => Navigator.pop(c, true), child: const Text('Delete', style: TextStyle(color: Colors.red))),
                                                                ],
                                                              ),
                                                            );
                                                            if (confirm == true) {
                                                              loanDetails.removeAt(i);
                                                              loanControllers.removeAt(i);
                                                              setSheetState(() {});
                                                            }
                                                          },
                                                        ),
                                                      ],
                                                    ),
                                                  ),
                                              ],
                                              if (!hasData)
                                                Padding(
                                                  padding: const EdgeInsets.symmetric(vertical: 20),
                                                  child: Center(
                                                    child: Text('No data recorded for this month.',
                                                        style: TextStyle(
                                                            color: isDark ? Colors.white38 : Colors.black38,
                                                            fontStyle: FontStyle.italic)),
                                                  ),
                                                ),
                                              const SizedBox(height: 8),
                                            ],
                                          ),
                                        ),
                                      ),
                                      // Action buttons
                                      SafeArea(
                                        top: false,
                                        child: Padding(
                                          padding: const EdgeInsets.fromLTRB(16, 8, 16, 20),
                                          child: Row(
                                            children: [
                                            Expanded(
                                              child: OutlinedButton(
                                                onPressed: () => Navigator.pop(dctx),
                                                style: OutlinedButton.styleFrom(
                                                  padding: const EdgeInsets.symmetric(vertical: 13),
                                                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                                                ),
                                                child: const Text('Cancel'),
                                              ),
                                            ),
                                            const SizedBox(width: 12),
                                            Expanded(
                                              child: ElevatedButton(
                                                onPressed: !hasData ? null : () async {
                                                  int y = int.tryParse(yearController.text) ?? DateTime.now().year;

                                                  if (creditDetails.isEmpty && loanDetails.isEmpty) {
                                                    double cTotal = double.tryParse(rawCreditController!.text.replaceAll(RegExp(r'[^0-9.]'), '')) ?? 0.0;
                                                    double lTotal = double.tryParse(rawLoanController!.text.replaceAll(RegExp(r'[^0-9.]'), '')) ?? 0.0;
                                                    await ref.read(vaultServiceProvider).addOrUpdateMonthlySnapshot(
                                                      y, selectedMonth, cTotal, lTotal,
                                                      manual: true,
                                                    );
                                                  } else {
                                                    for (int i = 0; i < creditDetails.length; i++) {
                                                      double amt = double.tryParse(creditControllers[i].text.replaceAll(RegExp(r'[^0-9.]'), '')) ?? 0.0;
                                                      creditDetails[i]['amount'] = amt;
                                                    }
                                                    for (int i = 0; i < loanDetails.length; i++) {
                                                      double amt = double.tryParse(loanControllers[i].text.replaceAll(RegExp(r'[^0-9.]'), '')) ?? 0.0;
                                                      loanDetails[i]['amount'] = amt;
                                                    }
                                                    double cTotal = creditDetails.fold<double>(0.0, (s, x) => s + (x['amount'] as num).toDouble());
                                                    double lTotal = loanDetails.fold<double>(0.0, (s, x) => s + (x['amount'] as num).toDouble());
                                                    await ref.read(vaultServiceProvider).addOrUpdateMonthlySnapshot(
                                                      y, selectedMonth, cTotal, lTotal,
                                                      creditDetails: creditDetails,
                                                      loanDetails: loanDetails,
                                                      manual: true,
                                                    );
                                                  }
                                                  sheetResult = true;
                                                  Navigator.pop(dctx);
                                                },
                                                style: ElevatedButton.styleFrom(
                                                  backgroundColor: const Color(0xFF1D63D2),
                                                  foregroundColor: Colors.white,
                                                  padding: const EdgeInsets.symmetric(vertical: 13),
                                                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                                                ),
                                                child: const Text('Update', style: TextStyle(fontWeight: FontWeight.bold)),
                                              ),
                                            ),
                                          ],
                                        ),
                                      ),
                                    ),
                                  ],
                                  ),
                                ),
                              );
                            },
                          ),
                        );

                        if (sheetResult == true) {
                          final newReports = await ref.read(vaultServiceProvider).loadMonthlyReports();
                          setModalState(() {
                            reports = newReports;
                          });
                          if (context.mounted) {
                            ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Updated successfully')));
                          }
                        }
                      },
                    ),
                    PopupMenuButton<String>(
                      padding: EdgeInsets.zero,
                      icon: Icon(Icons.more_vert, color: isDark ? Colors.white70 : Colors.black87),
                      tooltip: 'Export Options',
                      onSelected: (val) async {
                        try {
                          final buffer = StringBuffer();
                          if (val == 'csv') {
                            buffer.writeln('Month,Credit Cards (Total),Loans (Total),Overall Total,Credit Details,Loan Details');
                          } else {
                            buffer.writeln('--- Vault Notes: Monthly Report ---');
                          }
                          
                          for (final m in months) {
                            final recorded = m['recorded'] as bool? ?? false;
                            if (!recorded) continue;
                            final label = m['label'];
                            final credit = m['credit'];
                            final loan = m['loan'];
                            final total = (credit as num) + (loan as num);
                            final creditDetails = (m['creditDetails'] as List?)?.cast<Map<String, dynamic>>() ?? [];
                            final loanDetails = (m['loanDetails'] as List?)?.cast<Map<String, dynamic>>() ?? [];
                            
                            if (val == 'csv') {
                              String formatDetails(List<Map<String, dynamic>> details) {
                                if (details.isEmpty) return '';
                                return details.map((d) => '${d['title']}: ${d['amount']}').join(' | ').replaceAll('"', '""');
                              }
                              final cDetailsStr = formatDetails(creditDetails);
                              final lDetailsStr = formatDetails(loanDetails);
                              buffer.writeln('"$label",$credit,$loan,$total,"$cDetailsStr","$lDetailsStr"');
                            } else {
                              buffer.writeln('\n[$label]');
                              buffer.writeln('Credit Cards: ₹$credit');
                              if (creditDetails.isNotEmpty) {
                                buffer.writeln('  Details: ${creditDetails.map((d) => '${d['title']}: ₹${d['amount']}').join(' | ')}');
                              }
                              buffer.writeln('Loans: ₹$loan');
                              if (loanDetails.isNotEmpty) {
                                buffer.writeln('  Details: ${loanDetails.map((d) => '${d['title']}: ₹${d['amount']}').join(' | ')}');
                              }
                              buffer.writeln('Total: ₹$total');
                              buffer.writeln('-' * 40);
                            }
                          }
                          final dir = await getTemporaryDirectory();
                          if (val == 'csv') {
                            final file = File('${dir.path}/Vault_Monthly_Report.csv');
                            await file.writeAsString(buffer.toString());
                            await Share.shareXFiles([XFile(file.path)], text: 'Vault Notes - Monthly Report (CSV)');
                          } else {
                            final file = File('${dir.path}/Vault_Monthly_Report.txt');
                            await file.writeAsString(buffer.toString());
                            await Share.shareXFiles([XFile(file.path)], text: 'Vault Notes - Monthly Report (TXT)');
                          }
                        } catch (e) {
                          if (context.mounted) {
                            ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Error exporting: $e')));
                          }
                        }
                      },
                      itemBuilder: (context) => [
                        const PopupMenuItem(value: 'csv', child: Text('Export as CSV')),
                        const PopupMenuItem(value: 'txt', child: Text('Export as TXT')),
                      ],
                    ),
                    IconButton(
                      padding: EdgeInsets.zero,
                      constraints: const BoxConstraints(minWidth: 32, minHeight: 32),
                      icon: Icon(Icons.close, color: isDark ? Colors.white54 : Colors.black45),
                      tooltip: 'Close',
                      onPressed: () => Navigator.pop(ctx),
                    ),
                  ],
                ),
              ),
              // Column headers
              Padding(
                padding:
                const EdgeInsets.symmetric(horizontal: 20, vertical: 4),
                child: Row(
                  children: [
                    Expanded(
                      flex: 3,
                      child: Text('Month',
                          style: TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.w600,
                              color: isDark
                                  ? Colors.white38
                                  : Colors.black38,
                              letterSpacing: 0.5)),
                    ),
                    Expanded(
                      flex: 2,
                      child: Text('Credit Cards',
                          textAlign: TextAlign.center,
                          style: TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.w600,
                              color: Colors.orange.shade700,
                              letterSpacing: 0.5)),
                    ),
                    Expanded(
                      flex: 2,
                      child: Text('Loans',
                          textAlign: TextAlign.center,
                          style: TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.w600,
                              color: const Color(0xFF1D63D2),
                              letterSpacing: 0.5)),
                    ),
                    Expanded(
                      flex: 2,
                      child: Text('Total',
                          textAlign: TextAlign.end,
                          style: TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.w600,
                              color: Colors.green.shade700,
                              letterSpacing: 0.5)),
                    ),
                  ],
                ),
              ),
              Divider(
                  height: 1,
                  thickness: 0.5,
                  color: isDark
                      ? Colors.white12
                      : Colors.black12),
              // List
              Expanded(
                child: ListView.builder(
                  padding:
                  const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                  itemCount: months.length,
                  itemBuilder: (c, idx) {
                    final m = months[idx];
                    final recorded = m['recorded'] as bool? ?? false;
                    final label = m['label'] as String;
                    final creditVal = (m['credit'] as double?) ?? 0.0;
                    final loanVal = (m['loan'] as double?) ?? 0.0;
                    final total = creditVal + loanVal;
                    final dt = m['dt'] as DateTime;
                    final creditDetails = (m['creditDetails'] as List?)?.cast<Map<String, dynamic>>() ?? [];
                    final loanDetails = (m['loanDetails'] as List?)?.cast<Map<String, dynamic>>() ?? [];
                    final hasDetails = creditDetails.isNotEmpty || loanDetails.isNotEmpty;
                    final isExpanded = expandedIndices.contains(idx);
                    final isCurrentMonth = dt.year == DateTime.now().year &&
                        dt.month == DateTime.now().month;

                    return GestureDetector(
                      onTap: () {
                        if (hasDetails) {
                          setModalState(() {
                            if (isExpanded) {
                              expandedIndices.remove(idx);
                            } else {
                              expandedIndices.add(idx);
                            }
                          });
                        }
                      },
                      child: Container(
                        margin: const EdgeInsets.only(bottom: 6),
                        padding: const EdgeInsets.symmetric(
                            horizontal: 12, vertical: 10),
                        decoration: BoxDecoration(
                          color: isCurrentMonth
                              ? const Color(0xFF1D63D2).withOpacity(0.06)
                              : (recorded
                              ? (isDark
                              ? const Color(0xFF1E293B)
                              : Colors.grey.shade50)
                              : Colors.transparent),
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(
                            color: isCurrentMonth
                                ? const Color(0xFF1D63D2).withOpacity(0.3)
                                : (recorded
                                ? (isDark
                                ? Colors.white12
                                : Colors.black12)
                                : Colors.transparent),
                            width: 1,
                          ),
                        ),
                        child: Column(
                          children: [
                            Row(
                              children: [
                                Expanded(
                                  flex: 3,
                                  child: Row(
                                    children: [
                                  if (isCurrentMonth)
                                    Container(
                                      width: 6,
                                      height: 6,
                                      margin: const EdgeInsets.only(right: 6),
                                      decoration: const BoxDecoration(
                                        shape: BoxShape.circle,
                                        color: Color(0xFF1D63D2),
                                      ),
                                    ),
                                  Flexible(
                                    child: Text(
                                      label,
                                      style: TextStyle(
                                        fontSize: 13,
                                        fontWeight: recorded
                                            ? FontWeight.w600
                                            : FontWeight.normal,
                                        color: isDark
                                            ? Colors.white
                                            : Colors.black87,
                                      ),
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            Expanded(
                              flex: 2,
                              child: Text(
                                recorded ? fmt(creditVal) : '—',
                                textAlign: TextAlign.center,
                                style: TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w600,
                                  color: recorded
                                      ? Colors.orange.shade700
                                      : Colors.grey.shade400,
                                ),
                              ),
                            ),
                            Expanded(
                              flex: 2,
                              child: Text(
                                recorded ? fmt(loanVal) : '—',
                                textAlign: TextAlign.center,
                                style: TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w600,
                                  color: recorded
                                      ? const Color(0xFF1D63D2)
                                      : Colors.grey.shade400,
                                ),
                              ),
                            ),
                            Expanded(
                              flex: 2,
                              child: Text(
                                recorded ? fmt(total) : '—',
                                textAlign: TextAlign.end,
                                style: TextStyle(
                                  fontSize: 13,
                                  fontWeight: FontWeight.bold,
                                  color: recorded
                                      ? Colors.green.shade700
                                      : Colors.grey.shade400,
                                ),
                              ),
                            ),
                          ],
                        ),
                        if (isExpanded && hasDetails)
                          Column(
                            children: [
                              Padding(
                                padding: const EdgeInsets.only(top: 8, bottom: 8),
                                child: Divider(
                                  color: isDark ? Colors.white24 : Colors.black12,
                                  height: 1,
                                  thickness: 1,
                                ),
                              ),
                              Padding(
                                padding: const EdgeInsets.only(bottom: 4),
                                child: Row(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                const Expanded(
                                  flex: 3,
                                  child: SizedBox(),
                                ),
                                Expanded(
                                  flex: 2,
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.center,
                                    children: creditDetails.map((d) => Padding(
                                      padding: const EdgeInsets.only(bottom: 4),
                                      child: Text('${d['title']}\n${fmt((d['amount'] as num).toDouble())}',
                                        textAlign: TextAlign.center,
                                        style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold, color: Colors.orange.shade700)),
                                    )).toList(),
                                  ),
                                ),
                                Expanded(
                                  flex: 2,
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.center,
                                    children: loanDetails.map((d) => Padding(
                                      padding: const EdgeInsets.only(bottom: 4),
                                      child: Text('${d['title']}\n${fmt((d['amount'] as num).toDouble())}',
                                        textAlign: TextAlign.center,
                                        style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold, color: const Color(0xFF1D63D2))),
                                    )).toList(),
                                  ),
                                ),
                                const Expanded(
                                  flex: 2,
                                  child: SizedBox(),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                  ),
                );
              },
                ),
              ),
              // Long press hint
              Padding(
                padding: EdgeInsets.only(bottom: 16 + MediaQuery.viewPaddingOf(ctx).bottom, top: 4),
                child: Text(
                  'Tap a month to see details · use the edit button to change values',
                  style: TextStyle(
                    fontSize: 11,
                    color:
                    isDark ? Colors.white38 : Colors.black38,
                    fontStyle: FontStyle.italic,
                  ),
                ),
              ),
            ],
          ),
        );
      }),
    );
  }

  /// "Paid so far" on the EMI report: how much of the EMIs went to the loan and
  /// how much to interest, and the same split for the next EMI.
  List<Widget> _emiBreakdown(Bill loan, bool isDark, VoidCallback onSeeMonths) {
    String money(double v) => '₹${NumberFormat.decimalPattern('en_IN').format(v)}';
    final history = loan.emiHistory();
    final next = loan.nextLoanPayment(DateTime.now());
    final principal = history.fold<double>(0, (s, p) => s + p.principal);
    final interest = history.fold<double>(0, (s, p) => s + p.interest);
    final loanColor = isDark ? Colors.green.shade400 : Colors.green.shade700;
    final interestColor = isDark ? Colors.orange.shade300 : Colors.orange.shade800;
    final textColor = isDark ? Colors.white70 : Colors.black87;

    Widget row(String label, double value, {Color? color, bool bold = false}) {
      final style = TextStyle(fontSize: 13, color: color ?? textColor, fontWeight: bold ? FontWeight.bold : FontWeight.w500);
      return Padding(
        padding: const EdgeInsets.only(top: 4),
        child: Row(children: [Expanded(child: Text(label, style: style)), Text(money(value), style: style)]),
      );
    }

    return [
      if (history.isNotEmpty) ...[
        const Divider(height: 20),
        row('EMIs paid so far', principal + interest, bold: true),
        row('Went to loan', principal, color: loanColor),
        row('Went to interest', interest, color: interestColor),
      ],
      if (next != null) ...[
        const Divider(height: 20),
        row('Next EMI', next.amount, bold: true),
        row('Loan part', next.principal, color: loanColor),
        row('Interest part', next.interest, color: interestColor),
      ],
      if ((loan.paidEmis ?? 0) > 0)
        Align(
          alignment: Alignment.centerRight,
          child: TextButton(onPressed: onSeeMonths, child: const Text('See every month')),
        ),
    ];
  }

  /// One of the named report buttons (Summary / EMIs / Monthly).
  Widget _reportButton({required String emoji, required String label, required VoidCallback onTap}) {
    final color = Theme.of(context).colorScheme.primary;
    return Expanded(
      child: Material(
        color: color.withValues(alpha: 0.10),
        borderRadius: BorderRadius.circular(12),
        child: InkWell(
          borderRadius: BorderRadius.circular(12),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 7),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Text(emoji, style: const TextStyle(fontSize: 14)),
                const SizedBox(width: 5),
                Flexible(
                  child: Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: color),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  /// "HDFC (Credit Card)", but not "Axis Personal Loan (Loan)".
  String _cardTitle(Bill bill) {
    final type = bill.type;
    if (type == null || bill.title.toLowerCase().contains(type.toLowerCase())) return bill.title;
    return '${bill.title} ($type)';
  }

  Future<void> _markBillAsPaid(Bill bill) async {
    final notifier = ref.read(billsProvider.notifier);
    await notifier.markAsPaid(bill.id);
    if (!mounted) return;
    final after = ref.read(billsProvider).where((b) => b.id == bill.id).firstOrNull;
    if (after != null && after.payments.length > bill.payments.length) {
      // A loan: show the new balance, with a way back.
      showTopToast(
        context,
        'Paid · Loan left ₹${NumberFormat.decimalPattern('en_IN').format(after.amount)}',
        actionLabel: 'UNDO',
        onAction: () => notifier.markAsUnpaid(bill.id),
      );
      return;
    }
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
          content: Text('${bill.title} marked as paid'),
          backgroundColor: Colors.green,
          duration: const Duration(milliseconds: 1500)),
    );
  }

  @override
  Widget build(BuildContext context) {
    final bills = ref.watch(billsProvider);
    final isDark = Theme.of(context).brightness == Brightness.dark;

    // A bill paid for an earlier cycle becomes unpaid when a new cycle starts
    // (also while the app stays open across the change).
    final now = DateTime.now();
    if (bills.any((b) => b.isPaid && b.paidCycle != b.currentCycle(now))) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) ref.read(billsProvider.notifier).refreshPaidStatus();
      });
    }

    // Unpaid first, then the soonest due date.
    void sortBills(List<Bill> list) {
      list.sort((a, b) {
        if (a.isPaid != b.isPaid) return a.isPaid ? 1 : -1;
        final byDue = _daysUntil(a.dueDate).compareTo(_daysUntil(b.dueDate));
        if (byDue != 0) return byDue;
        return a.title.toLowerCase().compareTo(b.title.toLowerCase());
      });
    }

    final List<Widget> slivers = [];
    {
      final creditBills = bills
          .where((b) => (b.type ?? 'Credit Card') == 'Credit Card')
          .toList();
      final loanBills =
      bills.where((b) => b.type == 'Loan').toList();
      final otherBills = bills
          .where((b) =>
      !((b.type ?? '') == 'Loan' ||
          (b.type ?? 'Credit Card') == 'Credit Card'))
          .toList();
      sortBills(creditBills);
      sortBills(loanBills);
      sortBills(otherBills);

      if (creditBills.isNotEmpty) {
        slivers.add(
          SliverPersistentHeader(
            pinned: true,
            delegate: _StickyHeaderDelegate(
              backgroundColor: isDark ? const Color(0xFF0F172A) : Colors.white,
              child: _buildSectionHeader(
                title: 'All Credit Bills (${creditBills.length})',
                color: Colors.orange,
                isExpanded: _creditBillsExpanded,
                isDark: isDark,
                onTap: () => setState(() => _creditBillsExpanded = !_creditBillsExpanded),
              ),
            ),
          ),
        );
        if (_creditBillsExpanded) {
          slivers.add(
            SliverList(
              delegate: SliverChildBuilderDelegate(
                (context, index) => Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: _buildBillCard(creditBills[index], isDark),
                ),
                childCount: creditBills.length,
              ),
            ),
          );
        } else {
          slivers.add(const SliverToBoxAdapter(child: SizedBox(height: 8)));
        }
      }

      if (loanBills.isNotEmpty) {
        slivers.add(
          SliverPersistentHeader(
            pinned: true,
            delegate: _StickyHeaderDelegate(
              backgroundColor: isDark ? const Color(0xFF0F172A) : Colors.white,
              child: _buildSectionHeader(
                title: 'All Loans (${loanBills.length})',
                color: const Color(0xFF1D63D2),
                isExpanded: _loanBillsExpanded,
                isDark: isDark,
                onTap: () => setState(() => _loanBillsExpanded = !_loanBillsExpanded),
              ),
            ),
          ),
        );
        if (_loanBillsExpanded) {
          slivers.add(
            SliverList(
              delegate: SliverChildBuilderDelegate(
                (context, index) => Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: _buildBillCard(loanBills[index], isDark),
                ),
                childCount: loanBills.length,
              ),
            ),
          );
        } else {
          slivers.add(const SliverToBoxAdapter(child: SizedBox(height: 8)));
        }
      }

      if (otherBills.isNotEmpty) {
        slivers.add(
          SliverPersistentHeader(
            pinned: true,
            delegate: _StickyHeaderDelegate(
              backgroundColor: isDark ? const Color(0xFF0F172A) : Colors.white,
              child: _buildSectionHeader(
                title: 'Other (${otherBills.length})',
                color: isDark ? Colors.white70 : Colors.black87,
                isExpanded: _otherBillsExpanded,
                isDark: isDark,
                onTap: () => setState(() => _otherBillsExpanded = !_otherBillsExpanded),
              ),
            ),
          ),
        );
        if (_otherBillsExpanded) {
          slivers.add(
            SliverList(
              delegate: SliverChildBuilderDelegate(
                (context, index) => Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: _buildBillCard(otherBills[index], isDark),
                ),
                childCount: otherBills.length,
              ),
            ),
          );
        } else {
          slivers.add(const SliverToBoxAdapter(child: SizedBox(height: 8)));
        }
      }

      slivers.add(const SliverToBoxAdapter(child: SizedBox(height: 24)));
    }

    return Scaffold(
      backgroundColor: Colors.transparent,
      body: bills.isEmpty
          ? Center(
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(Icons.receipt_long,
                size: 64,
                color: isDark ? Colors.white24 : Colors.black26),
            const SizedBox(height: 16),
            Text('No Bills Tracked',
                style: TextStyle(
                    fontSize: 18,
                    color:
                    isDark ? Colors.white54 : Colors.black54)),
            const SizedBox(height: 8),
            const Text(
                'Add a credit card, loan, or subscription to get reminders before due dates.',
                textAlign: TextAlign.center,
                style: TextStyle(color: Colors.grey)),
          ],
        ),
      )
          : Column(
        children: [
          // View Selector Tab
          Padding(
            padding:
            const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
            child: Container(
              padding: const EdgeInsets.all(4),
              decoration: BoxDecoration(
                color: isDark
                    ? const Color(0xFF1E293B)
                    : const Color(0xFFF1F5F9),
                borderRadius: BorderRadius.circular(12),
              ),
              child: Row(
                children: [
                  _buildViewTabButton('List View', 0, isDark),
                  _buildViewTabButton('Calendar View', 1, isDark),
                ],
              ),
            ),
          ),
          Expanded(
            child: _viewTab == 0
                ? Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      if (bills.isNotEmpty)
                        Padding(
                          padding: const EdgeInsets.only(left: 16, right: 16, top: 8, bottom: 8),
                          child: Builder(builder: (context) {
                            final anyAlertsEnabled =
                            bills.any((b) => b.reminderEnabled);
                            final totalCredit = bills
                                .where((b) =>
                            (b.type ?? 'Credit Card') ==
                                'Credit Card')
                                .fold<double>(
                                0.0, (s, b) => s + b.amount);
                            final totalLoan = bills
                                .where((b) => b.type == 'Loan')
                                .fold<double>(
                                0.0, (s, b) => s + b.amount);
                            final combinedTotal = totalCredit + totalLoan;
                            String fmt(double v) =>
                                '₹${NumberFormat.decimalPattern('en_IN').format(v)}';

                            // ── HEADER SECTION ──────────────────────────
                            return Column(
                              crossAxisAlignment:
                              CrossAxisAlignment.start,
                              children: [
                                // Title, then the three reports as named buttons.
                                Text(
                                  'Upcoming Bills',
                                      style: TextStyle(
                                        fontSize: 17,
                                        fontWeight: FontWeight.bold,
                                        color: Theme.of(context).colorScheme.primary,
                                  ),
                                ),
                                const SizedBox(height: 8),
                                Row(
                                  children: [
                                    _reportButton(
                                      emoji: '📋',
                                      label: 'Summary',
                                      onTap: () {
                                        final loans = bills.where((b) => b.type == 'Loan').toList();
                                        final cards = bills.where((b) => (b.type ?? 'Credit Card') == 'Credit Card').toList();
                                        final boundaryKey = GlobalKey();
                                        showDialog(
                                          context: context,
                                          builder: (ctx) => AlertDialog(
                                            title: Row(
                                              children: [
                                                Icon(Icons.insights, color: Theme.of(context).colorScheme.primary),
                                                const SizedBox(width: 8),
                                                const Expanded(child: Text('Summary', style: TextStyle(fontWeight: FontWeight.bold))),
                                                IconButton(
                                                  icon: const Icon(Icons.share, size: 20),
                                                  tooltip: 'Share as Image',
                                                  onPressed: () async {
                                                    try {
                                                      RenderRepaintBoundary boundary = boundaryKey.currentContext!.findRenderObject() as RenderRepaintBoundary;
                                                      ui.Image image = await boundary.toImage(pixelRatio: 3.0);
                                                      final byteData = await image.toByteData(format: ui.ImageByteFormat.png);
                                                      if (byteData != null) {
                                                        final pngBytes = byteData.buffer.asUint8List();
                                                        final directory = (await getTemporaryDirectory()).path;
                                                        final imgFile = File('$directory/at_a_glance_report.png');
                                                        await imgFile.writeAsBytes(pngBytes);
                                                        await Share.shareXFiles([XFile(imgFile.path)], text: 'Bills summary');
                                                      }
                                                    } catch (e) {
                                                      if (context.mounted) {
                                                        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Error: $e')));
                                                      }
                                                    }
                                                  },
                                                ),
                                                IconButton(
                                                  icon: Icon(Icons.close, size: 22, color: isDark ? Colors.white54 : Colors.black45),
                                                  tooltip: 'Close',
                                                  onPressed: () => Navigator.pop(ctx),
                                                ),
                                              ],
                                            ),
                                            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
                                            contentPadding: const EdgeInsets.fromLTRB(20, 16, 20, 0),
                                            content: SizedBox(
                                              width: double.maxFinite,
                                              child: SingleChildScrollView(
                                                child: RepaintBoundary(
                                                  key: boundaryKey,
                                                  child: Container(
                                                    color: Theme.of(context).dialogBackgroundColor,
                                                    padding: const EdgeInsets.all(4.0),
                                                    child: Column(
                                                      crossAxisAlignment: CrossAxisAlignment.start,
                                                      mainAxisSize: MainAxisSize.min,
                                                      children: [
                                                        Container(
                                                          margin: const EdgeInsets.only(bottom: 20),
                                                          padding: const EdgeInsets.all(12),
                                                          decoration: BoxDecoration(
                                                            color: isDark ? Colors.purple.withOpacity(0.1) : Colors.purple.shade50,
                                                            borderRadius: BorderRadius.circular(12),
                                                            border: Border.all(color: isDark ? Colors.purple.withOpacity(0.2) : Colors.purple.shade200),
                                                          ),
                                                          child: Column(
                                                            crossAxisAlignment: CrossAxisAlignment.start,
                                                            children: [
                                                              Row(
                                                                children: [
                                                                  Icon(Icons.pie_chart, color: isDark ? Colors.purple.shade300 : Colors.purple.shade700, size: 18),
                                                                  const SizedBox(width: 6),
                                                                  Text('OVERALL SUMMARY', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13, color: isDark ? Colors.purple.shade300 : Colors.purple.shade700)),
                                                                ],
                                                              ),
                                                              const SizedBox(height: 12),
                                                              Row(
                                                                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                                                children: [
                                                                  Text('Total Loan Left:', style: TextStyle(fontSize: 13, color: isDark ? Colors.white70 : Colors.black87)),
                                                                  Text(fmt(loans.fold<double>(0.0, (sum, item) => sum + item.amount)), style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13, color: Colors.red)),
                                                                ],
                                                              ),
                                                              const SizedBox(height: 6),
                                                              Row(
                                                                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                                                children: [
                                                                  Text('Total Credit Cards Due:', style: TextStyle(fontSize: 13, color: isDark ? Colors.white70 : Colors.black87)),
                                                                  Text(fmt(cards.fold<double>(0.0, (sum, item) => sum + item.amount)), style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13, color: Colors.red)),
                                                                ],
                                                              ),
                                                              const SizedBox(height: 6),
                                                              const Divider(height: 12),
                                                              Row(
                                                                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                                                children: [
                                                                  Text('Total amount:', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 14, color: isDark ? Colors.white : Colors.black87)),
                                                                  Text(fmt(loans.fold<double>(0.0, (sum, item) => sum + item.amount) + cards.fold<double>(0.0, (sum, item) => sum + item.amount)), style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 14, color: Colors.red)),
                                                                ],
                                                              ),
                                                              const SizedBox(height: 6),
                                                              const Divider(height: 12),
                                                              Row(
                                                                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                                                children: [
                                                                  Text('Total EMI / Month:', style: TextStyle(fontSize: 13, color: isDark ? Colors.white70 : Colors.black87)),
                                                                  Text(fmt(loans.fold<double>(0.0, (sum, item) => sum + (item.emiAmount ?? 0.0))), style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13, color: isDark ? Colors.blue.shade300 : Colors.blue.shade700)),
                                                                ],
                                                              ),
                                                            ],
                                                          ),
                                                        ),
                                                        if (loans.isNotEmpty) ...[
                                                          Row(
                                                            children: [
                                                              Icon(Icons.account_balance, color: isDark ? Colors.blue.shade300 : Colors.blue.shade700, size: 18),
                                                              const SizedBox(width: 6),
                                                              Text('Total Loans', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 15, color: isDark ? Colors.blue.shade300 : Colors.blue.shade700)),
                                                            ],
                                                          ),
                                                          const SizedBox(height: 10),
                                                          ...loans.map((loan) {
                                                            final totalAmount = loan.totalLoanAmount != null ? fmt(loan.totalLoanAmount!) : 'N/A';
                                                            final remaining = fmt(loan.amount);
                                                            final paid = loan.paidEmis?.toString() ?? '0';
                                                            final left = loan.totalEmis != null ? (loan.totalEmis! - (loan.paidEmis ?? 0)).toString() : 'N/A';
                                                            return Container(
                                                              margin: const EdgeInsets.only(bottom: 10),
                                                              padding: const EdgeInsets.all(12),
                                                              decoration: BoxDecoration(
                                                                color: isDark ? Colors.blue.withOpacity(0.1) : Colors.blue.shade50,
                                                                borderRadius: BorderRadius.circular(12),
                                                                border: Border.all(color: isDark ? Colors.blue.withOpacity(0.2) : Colors.blue.shade200),
                                                              ),
                                                              child: Column(
                                                                crossAxisAlignment: CrossAxisAlignment.start,
                                                                children: [
                                                                  Text(loan.title, style: TextStyle(fontWeight: FontWeight.bold, fontSize: 14, color: isDark ? Colors.white : Colors.black87)),
                                                                  if (loan.emiAmount != null) ...[
                                                                    const SizedBox(height: 4),
                                                                    Text('EMI: ${fmt(loan.emiAmount!)} / month', style: TextStyle(fontSize: 12, color: isDark ? Colors.blue.shade300 : Colors.blue.shade700, fontWeight: FontWeight.bold)),
                                                                  ],
                                                                  const SizedBox(height: 6),
                                                                  Row(
                                                                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                                                    children: [
                                                                      Text('Total loan: $totalAmount', style: TextStyle(fontSize: 12, color: isDark ? Colors.white70 : Colors.black87)),
                                                                      Text('EMIs paid: $paid', style: TextStyle(fontSize: 12, color: isDark ? Colors.white70 : Colors.black87)),
                                                                    ],
                                                                  ),
                                                                  const SizedBox(height: 4),
                                                                  Row(
                                                                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                                                    children: [
                                                                      Text('Loan left: $remaining', style: const TextStyle(fontSize: 12, fontWeight: FontWeight.bold, color: Colors.red)),
                                                                      Text('EMIs left: $left', style: TextStyle(fontSize: 12, color: isDark ? Colors.white70 : Colors.black87)),
                                                                    ],
                                                                  ),
                                                                ],
                                                              ),
                                                            );
                                                          }).toList(),
                                                      const SizedBox(height: 16),
                                                    ],
                                                    if (cards.isNotEmpty) ...[
                                                      Row(
                                                        children: [
                                                          Icon(Icons.credit_card, color: isDark ? Colors.orange.shade300 : Colors.orange.shade700, size: 18),
                                                          const SizedBox(width: 6),
                                                          Text('Total Credit Cards', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 15, color: isDark ? Colors.orange.shade300 : Colors.orange.shade700)),
                                                        ],
                                                      ),
                                                      const SizedBox(height: 10),
                                                      ...cards.map((card) {
                                                        return Container(
                                                          margin: const EdgeInsets.only(bottom: 10),
                                                          padding: const EdgeInsets.all(12),
                                                          decoration: BoxDecoration(
                                                            color: isDark ? Colors.orange.withOpacity(0.1) : Colors.orange.shade50,
                                                            borderRadius: BorderRadius.circular(12),
                                                            border: Border.all(color: isDark ? Colors.orange.withOpacity(0.2) : Colors.orange.shade200),
                                                          ),
                                                          child: Row(
                                                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                                            children: [
                                                              Expanded(child: Text(card.title, style: TextStyle(fontWeight: FontWeight.bold, fontSize: 14, color: isDark ? Colors.white : Colors.black87))),
                                                              Text(fmt(card.amount), style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 14, color: Colors.red)),
                                                            ],
                                                          ),
                                                        );
                                                      }).toList(),
                                                    ],
                                                    ], // children
                                                  ), // Column
                                                ), // Container
                                              ), // RepaintBoundary
                                            ), // SingleChildScrollView
                                          ), // SizedBox
                                            actions: [
                                              TextButton(
                                                onPressed: () => Navigator.pop(ctx),
                                                child: const Text('Close'),
                                              ),
                                            ],
                                          ),
                                        );
                                      },
                                    ),
                                    const SizedBox(width: 8),
                                    _reportButton(
                                      emoji: '🏛️',
                                      label: 'EMIs',
                                      onTap: () => _showEmiReport(context, isDark),
                                    ),
                                    const SizedBox(width: 8),
                                    _reportButton(
                                      emoji: '📊',
                                      label: 'Monthly',
                                      onTap: () => _showMonthlyReport(bills),
                                    ),
                                  ],
                                ),
                                const SizedBox(height: 10),

                                // ── TOTAL SUMMARY CARD ───────────────────
                                Container(
                                  padding: const EdgeInsets.symmetric(
                                      horizontal: 14, vertical: 10),
                                  decoration: BoxDecoration(
                                    color: isDark
                                        ? const Color(0xFF1E293B)
                                        : Colors.grey.shade50,
                                    borderRadius:
                                    BorderRadius.circular(14),
                                    border: Border.all(
                                      color: isDark
                                          ? Colors.white10
                                          : Colors.black.withOpacity(0.06),
                                    ),
                                  ),
                                  child: Row(
                                    children: [
                                      // Credit chip
                                      Expanded(
                                        child: _SummaryChip(
                                          label: 'Credit Cards',
                                          amount: fmt(totalCredit),
                                          color: Colors.orange.shade700,
                                          isDark: isDark,
                                        ),
                                      ),
                                      Container(
                                        width: 1,
                                        height: 36,
                                        color: isDark
                                            ? Colors.white12
                                            : Colors.black12,
                                      ),
                                      // Loan chip
                                      Expanded(
                                        child: _SummaryChip(
                                          label: 'Loans',
                                          amount: fmt(totalLoan),
                                          color:
                                          const Color(0xFF1D63D2),
                                          isDark: isDark,
                                        ),
                                      ),
                                      Container(
                                        width: 1,
                                        height: 36,
                                        color: isDark
                                            ? Colors.white12
                                            : Colors.black12,
                                      ),
                                      // Total chip
                                      Expanded(
                                        child: _SummaryChip(
                                          label: 'Total',
                                          amount: fmt(combinedTotal),
                                          color: Colors.green.shade700,
                                          isDark: isDark,
                                          isBold: true,
                                        ),
                                      ),
                                      Container(
                                        width: 1,
                                        height: 36,
                                        color: isDark
                                            ? Colors.white12
                                            : Colors.black12,
                                      ),
                                      // Alerts toggle
                                      Padding(
                                        padding: const EdgeInsets.only(
                                            left: 10),
                                        child: Column(
                                          mainAxisSize: MainAxisSize.min,
                                          children: [
                                            Icon(
                                              anyAlertsEnabled
                                                  ? Icons
                                                  .notifications_active
                                                  : Icons.notifications_off,
                                              size: 15,
                                              color: anyAlertsEnabled
                                                  ? Colors.orange
                                                  : Colors.grey,
                                            ),
                                            const SizedBox(height: 2),
                                            SizedBox(
                                              height: 22,
                                              child: Transform.scale(
                                                scale: 0.75,
                                                child: Switch(
                                                  value: anyAlertsEnabled,
                                                  onChanged:
                                                      (val) async {
                                                    for (final bill
                                                    in bills) {
                                                      final updated =
                                                      bill.copyWith(
                                                          reminderEnabled:
                                                          val);
                                                      await ref
                                                          .read(billsProvider
                                                          .notifier)
                                                          .updateBill(
                                                          updated);
                                                      await NotificationService().scheduleBillNotificationsFor(updated);
                                                    }
                                                    if (context.mounted) {
                                                      ScaffoldMessenger.of(
                                                          context)
                                                          .showSnackBar(
                                                          SnackBar(
                                                            content: Text(val
                                                                ? '🔔 Alerts enabled for all'
                                                                : '🔕 Alerts disabled for all'),
                                                            duration:
                                                            const Duration(
                                                                seconds: 1),
                                                          ));
                                                    }
                                                  },
                                                  activeThumbColor:
                                                  const Color(
                                                      0xFF1D63D2),
                                                ),
                                              ),
                                            ),
                                          ],
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ],
                            );
                          }),
                        ),
                      Expanded(
                        child: Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 16),
                          child: CustomScrollView(
                            slivers: [
                              if (bills.isNotEmpty) ...slivers,
                            ],
                          ),
                        ),
                      ),
                    ],
                  )
                : _buildCalendarView(bills, isDark),
          ),
        ],
      ),
    );
  }

  Widget _buildViewTabButton(String label, int tabIndex, bool isDark) {
    final isActive = _viewTab == tabIndex;
    return Expanded(
      child: GestureDetector(
        onTap: () => setState(() => _viewTab = tabIndex),
        child: Container(
          padding: const EdgeInsets.symmetric(vertical: 8),
          decoration: BoxDecoration(
            color: isActive
                ? (isDark ? const Color(0xFF0F172A) : Colors.white)
                : Colors.transparent,
            borderRadius: BorderRadius.circular(8),
          ),
          alignment: Alignment.center,
          child: Text(
            label,
            style: TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.bold,
              color: isActive ? const Color(0xFF1D63D2) : Colors.grey,
            ),
          ),
        ),
      ),
    );
  }

  int _daysUntil(int dueDay) {
    final now = DateTime.now();
    final daysInThisMonth = DateTime(now.year, now.month + 1, 0).day;
    final dueThisMonth = dueDay > daysInThisMonth ? daysInThisMonth : dueDay;
    if (now.day > dueThisMonth) {
      final daysInNextMonth = DateTime(now.year, now.month + 2, 0).day;
      final dueNextMonth = dueDay > daysInNextMonth ? daysInNextMonth : dueDay;
      return (daysInThisMonth - now.day) + dueNextMonth;
    } else {
      return dueThisMonth - now.day;
    }
  }

  Widget _buildCalendarView(List<Bill> bills, bool isDark) {
    final now = DateTime.now();
    final firstDay = DateTime(now.year, now.month, 1);
    final leadSpaces = firstDay.weekday % 7;
    final daysInMonth = DateTime(now.year, now.month + 1, 0).day;
    final totalCells = leadSpaces + daysInMonth;
    final weekdays = ['Sun', 'Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat'];

    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.only(top: 4),
          child: Text(DateFormat('MMMM yyyy').format(now),
              style: const TextStyle(fontSize: 15, fontWeight: FontWeight.bold)),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceAround,
            children: weekdays
                .map((w) => Text(w,
                style: const TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.bold,
                    color: Colors.grey)))
                .toList(),
          ),
        ),
        Expanded(
          child: GridView.builder(
            padding: const EdgeInsets.all(12),
            gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: 7,
              crossAxisSpacing: 8,
              mainAxisSpacing: 8,
              childAspectRatio: 0.95,
            ),
            itemCount: totalCells,
            itemBuilder: (context, index) {
              if (index < leadSpaces) return const SizedBox.shrink();
              final day = index - leadSpaces + 1;
              final dayBills = bills
                  .where((b) => (b.dueDate > daysInMonth ? daysInMonth : b.dueDate) == day)
                  .toList();
              final isToday = now.day == day;
              final anyUnpaid = dayBills.any((b) => !b.isPaid);

              return InkWell(
                onTap: dayBills.isEmpty
                    ? null
                    : () => _showDayBillsSheet(day, dayBills, isDark),
                borderRadius: BorderRadius.circular(12),
                child: Container(
                  decoration: BoxDecoration(
                    color: isToday
                        ? const Color(0xFF1D63D2).withOpacity(0.12)
                        : (isDark
                        ? const Color(0xFF1E293B)
                        : const Color(0xFFF8FAFC)),
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(
                      color: isToday
                          ? const Color(0xFF1D63D2)
                          : (dayBills.isNotEmpty
                          ? (anyUnpaid
                          ? Colors.orange
                          : Colors.green)
                          : Colors.transparent),
                      width: isToday ? 2 : 1,
                    ),
                  ),
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Text(
                        '$day',
                        style: TextStyle(
                          fontSize: 14,
                          fontWeight: isToday || dayBills.isNotEmpty
                              ? FontWeight.bold
                              : FontWeight.normal,
                          color: isToday
                              ? const Color(0xFF1D63D2)
                              : (isDark ? Colors.white : Colors.black87),
                        ),
                      ),
                      if (dayBills.isNotEmpty) ...[
                        const SizedBox(height: 4),
                        Wrap(
                          alignment: WrapAlignment.center,
                          spacing: 3.0,
                          runSpacing: 2.0,
                          children: dayBills.take(6)
                              .map((b) => Container(
                            width: 6,
                            height: 6,
                            decoration: BoxDecoration(
                              shape: BoxShape.circle,
                              color: b.isPaid
                                  ? Colors.green
                                  : (b.amount > 1000
                                  ? Colors.red
                                  : Colors.orange),
                            ),
                          ))
                              .toList(),
                        ),
                      ],
                    ],
                  ),
                ),
              );
            },
          ),
        ),
      ],
    );
  }

  void _showDayBillsSheet(int day, List<Bill> dayBills, bool isDark) {
    showModalBottomSheet(
      context: context,
      shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
      builder: (ctx) => Container(
        padding: EdgeInsets.fromLTRB(20, 20, 20, 20 + MediaQuery.viewPaddingOf(ctx).bottom),
        decoration: BoxDecoration(
          color: isDark ? const Color(0xFF1E1E1E) : Colors.white,
          borderRadius:
          const BorderRadius.vertical(top: Radius.circular(20)),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Bills due on the $day${_getSuffix(day)}',
                style: const TextStyle(
                    fontSize: 16, fontWeight: FontWeight.bold)),
            const SizedBox(height: 16),
            Flexible(
              child: ListView.builder(
                shrinkWrap: true,
                itemCount: dayBills.length,
                itemBuilder: (c, idx) {
                  final bill = dayBills[idx];
                  return ListTile(
                    leading: Icon(
                        bill.isPaid
                            ? Icons.check_circle
                            : Icons.receipt_long,
                        color:
                        bill.isPaid ? Colors.green : Colors.orange),
                    title: Text(
                        '${bill.title} ${bill.type != null ? "(${bill.type})" : ""}',
                        style: const TextStyle(
                            fontWeight: FontWeight.bold)),
                    subtitle: Text(
                        '${bill.isPaid ? 'Paid' : 'Unpaid'}${bill.note != null && bill.note!.isNotEmpty ? '\nNote: ${bill.note}' : ''}'),
                    trailing: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (bill.amount > 0)
                          Text(
                              '₹${NumberFormat.decimalPattern('en_IN').format(bill.amount)}',
                              style: const TextStyle(
                                  fontWeight: FontWeight.bold)),
                        IconButton(
                          icon: Icon(
                              bill.isPaid
                                  ? Icons.undo
                                  : Icons.check_circle_outline,
                              color: bill.isPaid
                                  ? Colors.grey
                                  : Colors.green),
                          onPressed: () {
                            Navigator.pop(ctx);
                            if (bill.isPaid) {
                              ref.read(billsProvider.notifier).markAsUnpaid(bill.id);
                            } else {
                              _markBillAsPaid(bill);
                            }
                          },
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
  }

  /// The lines of a loan card, label on the left and value on the right.
  List<Widget> _loanRows(Bill bill, String statusText, Color statusColor, bool isDark) {
    String money(double v) => '₹${NumberFormat.decimalPattern('en_IN').format(v)}';
    final plain = isDark ? Colors.white70 : Colors.black87;
    final total = bill.totalEmis ?? 0;
    final paid = bill.paidEmis ?? 0;

    Widget row(String label, String value, {Color? color}) => Padding(
          padding: const EdgeInsets.only(top: 5),
          child: Row(
            children: [
              Expanded(child: Text(label, style: TextStyle(fontSize: 13, color: isDark ? Colors.white60 : Colors.black54))),
              const SizedBox(width: 8),
              Text(value, style: TextStyle(fontSize: 13, fontWeight: FontWeight.bold, color: color ?? plain)),
            ],
          ),
        );

    return [
      if ((bill.totalLoanAmount ?? 0) > 0) row('Total loan', money(bill.totalLoanAmount!)),
      if ((bill.totalLoanAmount ?? 0) > bill.amount)
        row('Loan paid', money(bill.totalLoanAmount! - bill.amount), color: isDark ? Colors.green.shade400 : Colors.green.shade700),
      row('Loan left', money(bill.amount), color: isDark ? Colors.red.shade300 : Colors.red.shade700),
      if (bill.interestRate != null)
        row('Interest rate', '${bill.interestRate}% p.a.', color: isDark ? Colors.orange.shade300 : Colors.orange.shade800),
      if ((bill.emiAmount ?? 0) > 0)
        row('Monthly EMI', money(bill.emiAmount!), color: isDark ? Colors.blue.shade200 : const Color(0xFF1D63D2)),
      if (total > 0) row('EMIs left', '${(total - paid).clamp(0, total)} ($paid/$total paid)'),
      row('Due on', '${bill.dueDate}${_getSuffix(bill.dueDate)}'),
      row('EMI status', statusText, color: statusColor),
    ];
  }

  Widget _buildBillCard(Bill bill, bool isDark) {
    final daysLeft = _daysUntil(bill.dueDate);
    final isOverdue = daysLeft == 0 && !bill.isPaid;
    final isWarning =
        daysLeft <= bill.reminderDaysBefore && !bill.isPaid;
    final selectedBills = ref.watch(selectedBillsProvider);
    final isSelected = selectedBills.contains(bill.id);
    final isSelectionMode = selectedBills.isNotEmpty || ref.watch(isSelectionModeProvider);

    // A loan card is tall, so its icon and bell line up with the name.
    final isLoan = bill.type == 'Loan';

    Color statusColor;
    String statusText;

    if (bill.isPaid) {
      statusColor = Colors.green;
      statusText = 'Paid';
    } else if (isOverdue) {
      statusColor = Colors.red;
      statusText = 'Due Today';
    } else if (isWarning) {
      statusColor = Colors.orange;
      statusText = 'Due in $daysLeft day${daysLeft == 1 ? "" : "s"}';
    } else {
      statusColor = const Color(0xFF1D63D2);
      statusText = 'Due in $daysLeft days';
    }

    return Card(
      elevation: isSelected ? 4 : 2,
      margin: const EdgeInsets.only(bottom: 12),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(
          color: isSelected
              ? const Color(0xFF1D63D2)
              : statusColor.withOpacity(0.3),
          width: isSelected ? 2 : 1,
        ),
      ),
      color: isSelected
          ? Color.alphaBlend(const Color(0xFF1D63D2).withValues(alpha: 0.10), isDark ? const Color(0xFF1E293B) : Colors.white)
          : (isDark ? const Color(0xFF1E293B) : Colors.white),
      child: InkWell(
        borderRadius: BorderRadius.circular(16),
        onTap: () {
          if (isSelectionMode) {
            ref.read(selectedBillsProvider.notifier).toggle(bill.id);
          } else {
            showDialog(
                context: context,
                builder: (ctx) => BillDialog(bill: bill));
          }
        },
        onLongPress: () {
          HapticFeedback.mediumImpact();
          ref.read(selectedBillsProvider.notifier).toggle(bill.id);
        },
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Row(
            crossAxisAlignment: isLoan ? CrossAxisAlignment.start : CrossAxisAlignment.center,
            children: [
              if (isSelectionMode)
                Padding(
                  padding: const EdgeInsets.only(right: 12),
                  child: AnimatedContainer(
                    duration: const Duration(milliseconds: 200),
                    width: 24,
                    height: 24,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: isSelected
                          ? const Color(0xFF1D63D2)
                          : Colors.transparent,
                      border: Border.all(
                          color: isSelected
                              ? const Color(0xFF1D63D2)
                              : Colors.grey,
                          width: 2),
                    ),
                    child: isSelected
                        ? const Icon(Icons.check,
                        size: 14, color: Colors.white)
                        : null,
                  ),
                )
              else
                Container(
                  padding: EdgeInsets.all(isLoan ? 6 : 12),
                  decoration: BoxDecoration(
                      color: statusColor.withOpacity(0.1),
                      shape: BoxShape.circle),
                  child: Icon(Icons.receipt_long,
                      color: statusColor, size: isLoan ? 20 : 24),
                ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Padding(
                      padding: EdgeInsets.only(top: isLoan ? 6 : 0),
                      child: Text(
                        _cardTitle(bill),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                            fontSize: 15,
                            fontWeight: FontWeight.bold,
                            color: isDark ? Colors.white : Colors.black87),
                      ),
                    ),
                    if (bill.type == 'Loan')
                      ..._loanRows(bill, statusText, statusColor, isDark)
                    else ...[
                      const SizedBox(height: 3),
                      Text(
                          'Due on the ${bill.dueDate}${_getSuffix(bill.dueDate)}',
                          style: TextStyle(
                              fontSize: 12,
                              color: isDark
                                  ? Colors.white54
                                  : Colors.black54)),
                      const SizedBox(height: 3),
                      Text(statusText,
                          style: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.bold,
                              color: statusColor)),
                    ],
                    if (bill.note != null && bill.note!.isNotEmpty) ...[
                      const SizedBox(height: 4),
                      Text('Note: ${bill.note}',
                          style: TextStyle(
                              fontSize: 12,
                              color: isDark
                                  ? Colors.white70
                                  : Colors.black54,
                              fontStyle: FontStyle.italic),
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis),
                    ],
                  ],
                ),
              ),
              if (!isSelectionMode) ...[
                // A loan shows its amounts in the rows above.
                if (bill.amount > 0 && bill.type != 'Loan') ...[
                  const SizedBox(width: 6),
                  Text(
                      '₹${NumberFormat.decimalPattern('en_IN').format(bill.amount)}',
                      style: TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.bold,
                          color:
                          isDark ? Colors.white : Colors.black87)),
                  const SizedBox(width: 4),
                ],
                const SizedBox(width: 8),
                Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (isLoan) const SizedBox(height: 6),
                    Icon(
                        bill.reminderEnabled
                            ? Icons.notifications_active
                            : Icons.notifications_off,
                        size: 18,
                        color: bill.reminderEnabled
                            ? Colors.orange
                            : Colors.grey),
                    SizedBox(height: isLoan ? 40 : 10),
                    IconButton(
                      icon: Icon(Icons.more_vert,
                          color:
                          isDark ? Colors.white54 : Colors.black45),
                      onPressed: () => _showBillOptions(bill, isDark),
                      constraints: const BoxConstraints(),
                      padding: EdgeInsets.zero,
                    ),
                  ],
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  void _showBillOptions(Bill bill, bool isDark) {
    showModalBottomSheet(
      context: context,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (!bill.isPaid)
              ListTile(
                leading:
                const Icon(Icons.check_circle_outline, color: Colors.green),
                title: const Text('Mark as Paid'),
                onTap: () {
                  Navigator.pop(ctx);
                  _markBillAsPaid(bill);
                },
              )
            else
              ListTile(
                leading: const Icon(Icons.undo, color: Colors.grey),
                title: const Text('Mark as Unpaid'),
                onTap: () {
                  Navigator.pop(ctx);
                  ref.read(billsProvider.notifier).markAsUnpaid(bill.id);
                  ScaffoldMessenger.of(context).showSnackBar(SnackBar(
                      content: Text('${bill.title} marked as unpaid'),
                      duration: const Duration(milliseconds: 1500)));
                },
              ),
            ListTile(
              leading: Icon(
                bill.reminderEnabled
                    ? Icons.notifications_off_outlined
                    : Icons.notifications_active_outlined,
                color: bill.reminderEnabled
                    ? Colors.orange
                    : const Color(0xFF1D63D2),
              ),
              title: Text(bill.reminderEnabled
                  ? 'Disable Alert'
                  : 'Enable Alert'),
              onTap: () async {
                Navigator.pop(ctx);
                final updated =
                bill.copyWith(reminderEnabled: !bill.reminderEnabled);
                ref.read(billsProvider.notifier).updateBill(updated);
                await NotificationService().scheduleBillNotificationsFor(updated);
                if (mounted) {
                  ScaffoldMessenger.of(context).showSnackBar(SnackBar(
                    content: Text(updated.reminderEnabled
                        ? 'Alerts enabled for ${updated.title}'
                        : 'Alerts disabled for ${updated.title}'),
                    duration: const Duration(milliseconds: 1500),
                  ));
                }
              },
            ),
            ListTile(
              leading:
              const Icon(Icons.edit_outlined, color: Color(0xFF1D63D2)),
              title: const Text('Edit'),
              onTap: () {
                Navigator.pop(ctx);
                showDialog(
                    context: context,
                    builder: (c) => BillDialog(bill: bill));
              },
            ),
            ListTile(
              leading:
              const Icon(Icons.delete_outline, color: Colors.red),
              title: const Text('Delete',
                  style: TextStyle(color: Colors.red)),
              onTap: () {
                Navigator.pop(ctx);
                showDialog(
                  context: context,
                  builder: (c) => AlertDialog(
                    title: const Text('Delete Bill?'),
                    content:
                    Text('Remove "${bill.title}" and its reminders?'),
                    actions: [
                      TextButton(
                          onPressed: () => Navigator.pop(c),
                          child: const Text('Cancel')),
                      TextButton(
                        onPressed: () {
                          Navigator.pop(c);
                          deleteBillsWithUndo(context, ref, [bill], confirm: false);
                        },
                        child: const Text('Delete',
                            style: TextStyle(color: Colors.red)),
                      ),
                    ],
                  ),
                );
              },
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildSectionHeader({
    required String title,
    required Color color,
    required bool isExpanded,
    required bool isDark,
    required VoidCallback onTap,
  }) {
    return InkWell(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 12),
        decoration: BoxDecoration(
          color: isDark ? const Color(0xFF0F172A) : Colors.white,
          border: Border(
            bottom: BorderSide(
              color: isDark ? Colors.white10 : Colors.black.withOpacity(0.05),
              width: 1,
            ),
          ),
        ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text(
              title,
              style: TextStyle(
                fontSize: 14,
                fontWeight: FontWeight.bold,
                color: color,
              ),
            ),
            Icon(
              isExpanded ? Icons.expand_less : Icons.expand_more,
              color: color,
              size: 20,
            ),
          ],
        ),
      ),
    );
  }

  String _getSuffix(int day) {
    if (day >= 11 && day <= 13) return 'th';
    switch (day % 10) {
      case 1:
        return 'st';
      case 2:
        return 'nd';
      case 3:
        return 'rd';
      default:
        return 'th';
    }
  }
}

// ── Helper widget for the summary row ─────────────────────────────────────────
class _SummaryChip extends StatelessWidget {
  final String label;
  final String amount;
  final Color color;
  final bool isDark;
  final bool isBold;

  const _SummaryChip({
    required this.label,
    required this.amount,
    required this.color,
    required this.isDark,
    this.isBold = false,
  });

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          label,
          style: TextStyle(
            fontSize: 10,
            fontWeight: FontWeight.w600,
            color: isDark ? Colors.white38 : Colors.black38,
            letterSpacing: 0.4,
          ),
        ),
        const SizedBox(height: 3),
        FittedBox(
          fit: BoxFit.scaleDown,
          child: Text(
            amount,
            style: TextStyle(
              fontSize: isBold ? 15 : 13,
              fontWeight:
              isBold ? FontWeight.bold : FontWeight.w600,
              color: color,
            ),
          ),
        ),
      ],
    );
  }
}

class _StickyHeaderDelegate extends SliverPersistentHeaderDelegate {
  final Widget child;
  final double height = 48.0;
  final Color backgroundColor;

  _StickyHeaderDelegate({
    required this.child,
    required this.backgroundColor,
  });

  @override
  double get minExtent => height;

  @override
  double get maxExtent => height;

  @override
  Widget build(
      BuildContext context, double shrinkOffset, bool overlapsContent) {
    return Container(
      height: height,
      color: backgroundColor,
      alignment: Alignment.centerLeft,
      child: child,
    );
  }

  @override
  bool shouldRebuild(covariant _StickyHeaderDelegate oldDelegate) {
    return oldDelegate.child != child ||
        oldDelegate.height != height ||
        oldDelegate.backgroundColor != backgroundColor;
  }
}
