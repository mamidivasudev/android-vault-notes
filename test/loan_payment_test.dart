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

  group('EMI marked in Expenses', () {
    final february = DateTime(2027, 2, 5);

    test('paid changes the loan the same as Mark as Paid in Bills, only once', () {
      final b = loan().emiPaid(january);
      expect(b.amount, 809251);
      expect(b.paidEmis, 4);
      expect(b.isPaidForCycle(DateTime(2027, 1, 12)), isTrue);
      expect(identical(b.emiPaid(january), b), isTrue);
      expect(loan().markedPaid(january).emiPaid(january, paidInExpenses: 4).payments.length, 1);
    });

    test('unpaid puts everything back', () {
      final b = loan().emiPaid(january).emiUnpaid(january);
      expect([b.amount, b.paidEmis, b.lastEmiPaidMonth, b.isPaid], [820386, 3, '2026-12', false]);
      final two = loan().emiPaid(january).emiPaid(february).emiUnpaid(february);
      expect([two.amount, two.paidEmis, two.lastEmiPaidMonth], [809251, 4, '2027-01']);
    });

    test('EMIs from before the app recorded them', () {
      expect(loan().emiPaid(DateTime(2026, 11, 5), paidInExpenses: 3).paidEmis, 3);
      expect(loan().emiUnpaid(DateTime(2026, 10, 5)).amount, 820386);
      final december = loan().emiUnpaid(DateTime(2026, 12, 5));
      expect([december.amount, december.paidEmis], [831420, 2]);
      final again = december.emiPaid(DateTime(2026, 12, 5));
      expect([again.amount, again.paidEmis], [820386, 3]);
    });

    test('a month paid late leaves the newer month paid', () {
      final b = loan().emiPaid(february, paidInExpenses: 4).emiPaid(january, paidInExpenses: 5);
      expect(b.paidEmis, 5);
      expect(b.isPaidForCycle(february), isTrue);
      expect(b.lastEmiPaidMonth, '2027-02');
    });
  });

  test('Select all picks only what the list shows', () {
    Expense e(String title, String category, {String type = 'Out', bool fav = false}) =>
        Expense(title: title, amount: 30, type: type, category: category, date: january, isFavorite: fav);
    expect(e('tea', 'Food').isShownIn('Food'), isTrue);
    expect(e('tea', 'Food').isShownIn('Axis Loan EMI'), isFalse);
    expect(e('tea', 'Food').isShownIn('All', query: 'milk'), isFalse);
    expect(e('Tea', 'Food').isShownIn('All', query: 'TEA'), isTrue);
    expect(e('tea', 'Food').isShownIn('Food', favoritesOnly: true), isFalse);
    expect(e('EMI 4', 'Axis Loan EMI', type: kUnpaidEmi).isShownIn('All'), isFalse);
    expect(e('EMI 4', 'Axis Loan EMI', type: kUnpaidEmi).isShownIn('Axis Loan EMI'), isTrue);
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

  group('EMI category in Expenses', () {
    Expense entry(String title, double amount, DateTime date, [String type = 'In']) =>
        Expense(title: title, amount: amount, category: 'Axis Loan EMI ', date: date, type: type);
    final entries = [
      entry('Intrest', 18351, DateTime(2026, 12, 14), 'Out'),
      entry('EMI 3', 18655, DateTime(2026, 12, 5)),
      entry('EMI 2', 18655, DateTime(2026, 11, 5)),
      entry('EMI 1', 18655, DateTime(2026, 10, 5)),
      entry('Total Loan', 858000, DateTime(2026, 9, 23), 'Out'),
    ];

    test('interest and loan are worked out, typed interest is ignored', () {
      final t = EmiTotals.forCategory('Axis Loan EMI ', entries, [loan()])!;
      expect([t.interest, t.principal, t.loanLeft], [18351, 37614, 820386]);
      expect([t.totalLoan, t.totalPaid], [858000, 55965]);
    });

    test('a new EMI is split the same before and after Mark as Paid in Bills', () {
      final more = [...entries, entry('EMI 4', 18655, january)];
      for (final bill in [loan(), loan().markedPaid(january)]) {
        final t = EmiTotals.forCategory('Axis Loan EMI ', more, [bill])!;
        expect([t.interest, t.principal, t.loanLeft], [25871, 48749, 809251]);
      }
    });

    test('an unpaid EMI counts only once it is marked as paid', () {
      final unpaid = entry('EMI 4', 18655, january, kUnpaidEmi);
      List<double> totals(Expense e) {
        final t = EmiTotals.forCategory('Axis Loan EMI ', [...entries, e], [loan()])!;
        return [t.totalPaid, t.interest, t.principal, t.loanLeft];
      }

      expect(totals(unpaid), [55965, 18351, 37614, 820386]);
      expect(totals(unpaid.copyWith(type: 'In')), [74620, 25871, 48749, 809251]);
      expect(Expense.fromJson(unpaid.toJson()).type, kUnpaidEmi);
    });

    test('an unpaid EMI opens on the 1st of its month', () {
      final unpaid = entry('EMI 4', 18655, january, kUnpaidEmi);
      expect(unpaid.isFutureEmi(DateTime(2026, 12, 31, 23, 59)), isTrue);
      expect(unpaid.isFutureEmi(DateTime(2027, 1, 1)), isFalse);
      expect(unpaid.isFutureEmi(DateTime(2027, 3, 1)), isFalse);
      expect(unpaid.copyWith(type: 'In').isFutureEmi(DateTime(2026, 12, 1)), isFalse);
    });

    test('only the EMI category is tied to the loan', () {
      expect(EmiTotals.loanFor('Axis Loan EMI ', [loan()]), isNotNull);
      expect(EmiTotals.loanFor('Axis Loan', [loan()]), isNull);
    });

    test('other categories keep In / Out / Balance', () {
      expect(EmiTotals.forCategory('Axis Loan', entries, [loan()]), isNull);
      expect(EmiTotals.forCategory('Food', entries, [loan()]), isNull);
      expect(EmiTotals.forCategory('Axis Loan EMI ', entries, []), isNull);
    });
  });
}
