import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:uuid/uuid.dart';
import '../models.dart';
import '../providers.dart';

class PendingBankDebit {
  final String id;
  final double amount;
  final String sender;
  final String body;
  final String? hint;
  final int timestamp;

  const PendingBankDebit({
    required this.id,
    required this.amount,
    required this.sender,
    required this.body,
    this.hint,
    required this.timestamp,
  });

  factory PendingBankDebit.fromJson(Map<String, dynamic> json) => PendingBankDebit(
        id: json['id']?.toString() ?? '',
        amount: (json['amount'] as num?)?.toDouble() ?? 0,
        sender: json['sender']?.toString() ?? 'Bank',
        body: json['body']?.toString() ?? '',
        hint: (json['hint']?.toString().trim().isEmpty ?? true)
            ? null
            : json['hint'].toString().trim(),
        timestamp: (json['timestamp'] as num?)?.toInt() ??
            DateTime.now().millisecondsSinceEpoch,
      );
}

class PendingDebitsNotifier extends Notifier<List<PendingBankDebit>> {
  @override
  List<PendingBankDebit> build() => const [];

  void setDebits(List<PendingBankDebit> debits) {
    state = debits;
  }

  void removeById(String id) {
    state = state.where((d) => d.id != id).toList();
  }
}

final pendingDebitsProvider =
    NotifierProvider<PendingDebitsNotifier, List<PendingBankDebit>>(
        PendingDebitsNotifier.new);

class SmsPermissionNotifier extends Notifier<bool> {
  @override
  bool build() {
    _check();
    return true; // Optimistic until checked so banner doesn't flash on startup
  }

  Future<void> _check() async {
    state = await SmsDebitService.hasSmsPermission();
  }

  Future<void> refresh() => _check();

  Future<bool> request() async {
    final granted = await SmsDebitService.requestSmsPermission();
    state = granted;
    return granted;
  }
}

final smsPermissionProvider =
    NotifierProvider<SmsPermissionNotifier, bool>(SmsPermissionNotifier.new);

class NotificationPermissionNotifier extends Notifier<bool> {
  @override
  bool build() {
    _check();
    return true;
  }

  Future<void> _check() async {
    state = await SmsDebitService.hasNotificationPermission();
  }

  Future<void> refresh() => _check();

  Future<bool> request() async {
    final granted = await SmsDebitService.requestNotificationPermission();
    state = granted;
    return granted;
  }
}

final notificationPermissionProvider =
    NotifierProvider<NotificationPermissionNotifier, bool>(
  NotificationPermissionNotifier.new,
);

class SmsDebitService {
  static const _channel = MethodChannel('com.example.vault_notes/sms_debit');
  static bool _handlerRegistered = false;

  static Future<bool> hasNotificationPermission() async {
    try {
      final res = await _channel.invokeMethod<bool>('hasNotificationPermission');
      return res ?? true;
    } catch (_) {
      return true;
    }
  }

  static Future<bool> requestNotificationPermission() async {
    try {
      final res = await _channel.invokeMethod<bool>('requestNotificationPermission');
      return res ?? false;
    } catch (_) {
      return false;
    }
  }

  static Future<bool> hasSmsPermission() async {
    try {
      final res = await _channel.invokeMethod<bool>('hasSmsPermission');
      return res ?? false;
    } catch (_) {
      return true;
    }
  }

  static Future<bool> requestSmsPermission() async {
    try {
      final res = await _channel.invokeMethod<bool>('requestSmsPermission');
      return res ?? false;
    } catch (_) {
      return false;
    }
  }

  static Future<String?> consumeInitialDebitId() async {
    try {
      return await _channel.invokeMethod<String>('consumeInitialDebitId');
    } catch (_) {
      return null;
    }
  }

  static void registerHandler(
    WidgetRef ref, {
    required void Function(String debitId) onOpenDebit,
  }) {
    if (_handlerRegistered) return;
    _handlerRegistered = true;
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'onDebitUpdated') {
        await syncFromAndroid(ref);
      } else if (call.method == 'onOpenDebit') {
        await syncFromAndroid(ref);
        final id = call.arguments?.toString();
        if (id != null && id.isNotEmpty) {
          onOpenDebit(id);
        }
      }
    });
  }

  static Future<void> syncFromAndroid(WidgetRef ref) async {
    try {
      await ref.read(smsPermissionProvider.notifier).refresh();
      await ref.read(notificationPermissionProvider.notifier).refresh();
      final autoSavesRaw = await _channel.invokeMethod<String>('getAutoSaves');
      if (autoSavesRaw != null && autoSavesRaw.isNotEmpty) {
        final list = jsonDecode(autoSavesRaw) as List<dynamic>;
        if (list.isNotEmpty) {
          final focusCat = await ref
              .read(focusedExpenseCategoryProvider.notifier)
              .getEffectiveFocus();
          for (final item in list) {
            if (item is! Map<String, dynamic>) continue;
            final amount = (item['amount'] as num?)?.toDouble() ?? 0;
            final desc = item['description']?.toString().trim() ?? 'Bank Debit';
            final ts = (item['timestamp'] as num?)?.toInt() ??
                DateTime.now().millisecondsSinceEpoch;
            if (amount > 0) {
              await ref.read(expensesProvider.notifier).addExpense(
                    Expense(
                      id: const Uuid().v4(),
                      title: desc.isEmpty ? 'Bank Debit' : desc,
                      amount: amount,
                      type: 'Out',
                      category: focusCat,
                      date: DateTime.fromMillisecondsSinceEpoch(ts),
                    ),
                  );
            }
          }
        }
      }

      final pendingRaw = await _channel.invokeMethod<String>('getPendingDebits');
      if (pendingRaw != null) {
        final list = jsonDecode(pendingRaw) as List<dynamic>;
        final parsed = list
            .whereType<Map<String, dynamic>>()
            .map(PendingBankDebit.fromJson)
            .where((d) => d.id.isNotEmpty && d.amount > 0)
            .toList()
          ..sort((a, b) => b.timestamp.compareTo(a.timestamp));
        ref.read(pendingDebitsProvider.notifier).setDebits(parsed);
      }
    } catch (_) {}
  }

  static Future<void> removePendingDebit(WidgetRef ref, String id) async {
    ref.read(pendingDebitsProvider.notifier).removeById(id);
    try {
      await _channel.invokeMethod('removePendingDebit', {'id': id});
    } catch (_) {}
  }

  static Future<bool> triggerTestDebit(WidgetRef ref) async {
    try {
      final ok = await _channel.invokeMethod<bool>('triggerTestDebit') ?? false;
      if (ok) await syncFromAndroid(ref);
      return ok;
    } catch (_) {
      return false;
    }
  }
}

/// Pure Dart helper mirroring `SmsDebitHelper.parseDebitSms` for unit testing.
({double amount, String? hint})? parseDebitSmsText(String body) {
  if (body.trim().isEmpty) return null;
  final ignoreRegex = RegExp(
    r'\b(otp|one\s*time\s*password|verification\s*code|declined|failed|unsuccessful|will\s+be\s+debited|request\s+of|collect\s+request)\b',
    caseSensitive: false,
  );
  // "Never share your OTP" at the end of a bank alert is advice, not an OTP message.
  final safetyWarningRegex = RegExp(
    r"\b(?:never|do\s*not|don'?t)\s+(?:share|disclose|ask)[^.!?\n]*",
    caseSensitive: false,
  );
  if (ignoreRegex.hasMatch(body.replaceAll(safetyWarningRegex, ' '))) return null;

  final debitRegex = RegExp(
    r'\b(debited|spent|paid|sent|withdrawn|deducted|transferred|dr\.?)\b',
    caseSensitive: false,
  );
  if (!debitRegex.hasMatch(body)) return null;

  final creditRegex = RegExp(
    r'\b(credited|received|deposited|refunded)\b',
    caseSensitive: false,
  );
  final strongDebitRegex = RegExp(
    r'\b(debited|spent|paid|withdrawn|deducted)\b',
    caseSensitive: false,
  );
  if (creditRegex.hasMatch(body) && !strongDebitRegex.hasMatch(body)) {
    return null;
  }

  final prefixRegex = RegExp(
    r'(?:rs\.?|inr|₹)\s*([0-9,]+(?:\.[0-9]{1,2})?)',
    caseSensitive: false,
  );
  final suffixRegex = RegExp(
    r'([0-9,]+(?:\.[0-9]{1,2})?)\s*(?:rs\.?|inr)',
    caseSensitive: false,
  );
  // SBI and others write "debited by 500.0" with no Rs / INR. This goes first:
  // the first "Rs" in such a message is usually the balance.
  final afterVerbRegex = RegExp(
    r'\b(?:debited|withdrawn|deducted)\s+(?:by|with)\s+([0-9][0-9,]*(?:\.[0-9]{1,2})?)(?![-/:0-9]|,[0-9])',
    caseSensitive: false,
  );
  final match = afterVerbRegex.firstMatch(body) ??
      prefixRegex.firstMatch(body) ??
      suffixRegex.firstMatch(body);
  if (match == null) return null;

  final amount = double.tryParse(match.group(1)!.replaceAll(',', ''));
  if (amount == null || amount <= 0) return null;

  final merchantRegex = RegExp(
    r'\b(?:to|at|via|info[:\s]+)\s*([A-Za-z0-9@._\-\s]{2,32})',
    caseSensitive: false,
  );
  final hint = merchantRegex.firstMatch(body)?.group(1)?.trim();
  return (amount: amount, hint: (hint != null && hint.isNotEmpty) ? hint : null);
}

Future<void> showQuickSaveDebitDialog(
  BuildContext context,
  WidgetRef ref,
  PendingBankDebit debit,
) async {
  final focusCat =
      await ref.read(focusedExpenseCategoryProvider.notifier).getEffectiveFocus();
  if (!context.mounted) return;

  final categories = ref.read(expenseCategoriesProvider);
  String selectedCategory =
      categories.contains(focusCat) ? focusCat : (categories.isNotEmpty ? categories.first : 'All');

  final amountStr = debit.amount % 1 == 0
      ? debit.amount.toInt().toString()
      : debit.amount.toStringAsFixed(2);
  final amountController = TextEditingController(text: amountStr);
  final descController = TextEditingController();
  final formKey = GlobalKey<FormState>();

  await showDialog<void>(
    context: context,
    barrierDismissible: true,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setDialogState) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        titlePadding: const EdgeInsets.fromLTRB(20, 14, 12, 6),
        title: Row(
          children: [
            const Icon(Icons.account_balance_wallet, color: Color(0xFFEF4444), size: 20),
            const SizedBox(width: 8),
            const Expanded(
              child: Text(
                'Bank Debit Detected',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
              ),
            ),
            const SizedBox(width: 8),
            IconButton(
              icon: const Icon(Icons.close, size: 20),
              tooltip: 'Close (keep pending)',
              padding: EdgeInsets.zero,
              constraints: const BoxConstraints(minWidth: 32, minHeight: 32),
              onPressed: () => Navigator.pop(ctx),
            ),
          ],
        ),
        content: Form(
          key: formKey,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  DateFormat('d MMM yyyy, h:mm a')
                      .format(DateTime.fromMillisecondsSinceEpoch(debit.timestamp)),
                  style: TextStyle(fontSize: 12, color: Theme.of(ctx).hintColor),
                ),
                if (debit.hint != null) ...[
                  const SizedBox(height: 4),
                  Text(
                    'Detected: ${debit.hint}',
                    style: const TextStyle(fontSize: 12, color: Colors.teal),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ],
                const SizedBox(height: 12),
                TextFormField(
                  controller: amountController,
                  keyboardType: const TextInputType.numberWithOptions(decimal: true),
                  decoration: const InputDecoration(
                    labelText: 'Amount (₹)',
                    border: OutlineInputBorder(),
                    isDense: true,
                  ),
                  validator: (v) {
                    final n = double.tryParse((v ?? '').trim().replaceAll(',', ''));
                    if (n == null || n <= 0) return 'Enter valid amount';
                    return null;
                  },
                ),
                const SizedBox(height: 12),
                TextFormField(
                  controller: descController,
                  autofocus: true,
                  textCapitalization: TextCapitalization.sentences,
                  decoration: const InputDecoration(
                    labelText: 'Description',
                    border: OutlineInputBorder(),
                    isDense: true,
                  ),
                  validator: (v) {
                    if ((v ?? '').trim().isEmpty && debit.hint == null) {
                      return 'Enter description';
                    }
                    return null;
                  },
                ),
                const SizedBox(height: 12),
                if (categories.isNotEmpty)
                  DropdownButtonFormField<String>(
                    value: selectedCategory,
                    decoration: const InputDecoration(
                      labelText: 'Category (Focused)',
                      border: OutlineInputBorder(),
                      isDense: true,
                    ),
                    items: categories
                        .map((c) => DropdownMenuItem(value: c, child: Text(c)))
                        .toList(),
                    onChanged: (val) {
                      if (val != null) setDialogState(() => selectedCategory = val);
                    },
                  ),
              ],
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () async {
              final confirm = await confirmDiscardDebitDialog(ctx);
              if (confirm != true) return;
              await SmsDebitService.removePendingDebit(ref, debit.id);
              if (ctx.mounted) Navigator.pop(ctx);
            },
            child: const Text('Cancel'),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: const Color(0xFF1D63D2),
              foregroundColor: Colors.white,
            ),
            onPressed: () async {
              if (!formKey.currentState!.validate()) return;
              final amount = double.parse(
                  amountController.text.trim().replaceAll(',', ''));
              final rawDesc = descController.text.trim();
              final desc = rawDesc.isNotEmpty ? rawDesc : (debit.hint ?? 'Bank Debit');

              await ref.read(expensesProvider.notifier).addExpense(
                    Expense(
                      id: const Uuid().v4(),
                      title: desc,
                      amount: amount,
                      type: 'Out',
                      category: selectedCategory,
                      date: DateTime.fromMillisecondsSinceEpoch(debit.timestamp),
                    ),
                  );
              await SmsDebitService.removePendingDebit(ref, debit.id);
              if (ctx.mounted) {
                Navigator.pop(ctx);
                ScaffoldMessenger.of(context).showSnackBar(
                  SnackBar(
                    content: Text('Saved ₹${amount.toStringAsFixed(0)} ($desc) to $selectedCategory'),
                  ),
                );
              }
            },
            child: const Text('Save'),
          ),
        ],
      ),
    ),
  );
}

Future<bool> confirmDiscardDebitDialog(BuildContext context) async {
  final res = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: const Text('Discard Debit?'),
      content: const Text('Are you sure you want to cancel and remove this detected debit?'),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(ctx, false),
          child: const Text('Cancel'),
        ),
        TextButton(
          onPressed: () => Navigator.pop(ctx, true),
          child: const Text('Discard', style: TextStyle(color: Colors.redAccent)),
        ),
      ],
    ),
  );
  return res == true;
}
