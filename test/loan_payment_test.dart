import 'package:flutter_test/flutter_test.dart';
import 'package:vault_notes/models.dart';

void main() {
  Bill loan({double left = 820386, int paid = 3, String? lastMonth = '2026-12'}) => Bill(
        title: 'Axis',
        type: 'Loan',
        dueDate: 5,
        amount: left,
        totalLoanAmount: 858000,
        emiAmount: 18655,
        totalEmis: 60,
        paidEmis: paid,
        interestRate: 11,
        lastEmiPaidMonth: lastMonth,
      );
  final january = DateTime(2027, 1, 5);

  test('an EMI lowers the balance by its principal only', () {
    final b = loan().markedPaid(january);
    expect(b.paidEmis, 4);
    expect(b.payments.single.interest, 7520);
    expect(b.payments.single.principal, 11135);
    expect(b.amount, 809251);
    expect(b.isPaidForCycle(january), isTrue);
  });

  test('the same month is never taken off twice', () {
    final b = loan().markedPaid(january).markedPaid(DateTime(2027, 1, 7));
    expect(b.amount, 809251);
    expect(b.paidEmis, 4);
    // "Dec EMI already paid" was on when the loan was added.
    final december = loan().markedPaid(DateTime(2026, 12, 15));
    expect(december.amount, 820386);
    expect(december.paidEmis, 3);
  });

  test('unpaid puts the balance and count back', () {
    final b = loan().markedPaid(january).markedUnpaid(january);
    expect(b.amount, 820386);
    expect(b.paidEmis, 3);
    expect(b.payments, isEmpty);
    expect(b.isPaid, isFalse);
  });

  test('month after month uses the new balance', () {
    final b = loan().markedPaid(january).markedPaid(DateTime(2027, 2, 5));
    expect(b.payments.length, 2);
    expect(b.payments.last.interest, 7418); // 11% of 8,09,251 for a month
    expect(b.amount, 798014);
  });

  test('the last EMI pays only what is left', () {
    final b = loan(left: 10000, paid: 59).markedPaid(january);
    expect(b.amount, 0);
    expect(b.payments.single.amount, 10092);
    expect(b.paidEmis, 60);
  });

  test('no EMI amount, or not a loan: the amount is left alone', () {
    final noEmi = Bill(title: 'L', type: 'Loan', dueDate: 5, amount: 5000).markedPaid(january);
    expect(noEmi.amount, 5000);
    final card = Bill(title: 'Card', dueDate: 5, amount: 5000, emiAmount: 100).markedPaid(january);
    expect(card.amount, 5000);
    expect(card.payments, isEmpty);
  });

  test('payments survive saving and loading; old bills load without any', () {
    final b = Bill.fromJson(loan().markedPaid(january).toJson());
    expect(b.payments.single.cycle, '2027-01');
    expect(b.payments.single.balance, 809251);
    expect(Bill.fromJson(loan().toJson()).payments, isEmpty);
  });

  test('EMIs paid before the app recorded them are worked back', () {
    final h = loan().emiHistory(DateTime(2026, 12, 15));
    expect([for (final p in h) p.cycle], ['2026-10', '2026-11', '2026-12']);
    expect([for (final p in h) p.balance], [842353, 831420, 820386]);
    expect([for (final p in h) p.interest], [3008, 7722, 7621]);
    expect(h.fold<double>(0, (s, p) => s + p.principal), 858000 - 820386);
    expect(h.fold<double>(0, (s, p) => s + p.amount), 18655 * 3);
  });

  test('recorded EMIs follow the worked back ones, and UNDO removes them', () {
    final paid = loan().markedPaid(january);
    expect([for (final p in paid.emiHistory(january)) p.balance], [842353, 831420, 820386, 809251]);
    expect([for (final p in paid.markedUnpaid(january).emiHistory(january)) p.cycle], ['2026-10', '2026-11', '2026-12']);
  });

  test('no split without an EMI amount, and none paid gives none', () {
    expect(loan(paid: 0).emiHistory(january), isEmpty);
    expect(Bill(title: 'x', type: 'Loan', dueDate: 5, amount: 100, paidEmis: 2).emiHistory(january), isEmpty);
  });
}
