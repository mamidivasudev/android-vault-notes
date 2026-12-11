import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:vault_notes/models.dart';
import 'package:vault_notes/notification_service.dart';
import 'package:vault_notes/vault_service.dart';
import 'package:vault_notes/views/mileage_view.dart' show averageMileage, latestMileage;
import 'package:vault_notes/views/mileage_analytics.dart'
    show
        ExpenseChartFilter,
        MileageTimeRange,
        computeMileageSummary,
        computeMileageTrend,
        computeMonthlyExpenses;
import 'package:vault_notes/services/sms_debit_service.dart' show parseDebitSmsText;

void main() {
  group('Bill cycles', () {
    test('an early payment covers the upcoming due date', () {
      // Due on the 2nd, paid on Oct 30 -> covers Nov 2.
      final bill = Bill(title: 'Card', dueDate: 2, isPaid: true, lastPaidDate: DateTime(2026, 10, 30));
      expect(bill.paidCycle, '2026-11');
      expect(bill.isPaidForCycle(DateTime(2026, 11, 1)), isTrue); // used to reset on the 1st
      expect(bill.isPaidForCycle(DateTime(2026, 11, 10)), isTrue);
      expect(bill.isPaidForCycle(DateTime(2026, 11, 20)), isFalse); // next cycle (Dec 2)
    });

    test('a late payment covers the due date just passed', () {
      final bill = Bill(title: 'Card', dueDate: 2, isPaid: true, lastPaidDate: DateTime(2026, 11, 4));
      expect(bill.paidCycle, '2026-11');
    });

    test('due day 31 is clamped to short months', () {
      expect(billDueDate(2026, 2, 31), DateTime(2026, 2, 28));
      expect(billDueDate(2028, 2, 31), DateTime(2028, 2, 29));
      expect(billDueDate(2026, 4, 31), DateTime(2026, 4, 30));
      expect(billDueDate(2026, 13, 5), DateTime(2027, 1, 5)); // month overflow
    });

    test('reminders skip a cycle that is already paid', () {
      final now = DateTime(2026, 10, 30, 12);
      final unpaid = billReminderTimes(dueDay: 2, daysBefore: [1], hour: 9, minute: 0, now: now);
      expect(unpaid.first.when, DateTime(2026, 11, 1, 9));
      final paid = billReminderTimes(dueDay: 2, daysBefore: [1], hour: 9, minute: 0, now: now, paidCycle: '2026-11');
      expect(paid.first.when, DateTime(2026, 12, 1, 9));
      expect(paid.every((t) => t.when.isAfter(now)), isTrue);
    });
  });

  group('Reminder recurrence', () {
    test('monthly on the 31st clamps instead of skipping a month', () {
      final anchor = DateTime(2026, 1, 31, 9);
      final feb = reminderOccurrenceAfter(anchor, 'monthly', anchor);
      expect(feb, DateTime(2026, 2, 28, 9)); // used to be Mar 3
      final mar = reminderOccurrenceAfter(anchor, 'monthly', feb);
      expect(mar, DateTime(2026, 3, 31, 9)); // back on the 31st, no drift
    });

    test('done on a missed daily reminder jumps past now', () {
      final anchor = DateTime(2026, 11, 1, 8);
      final now = DateTime(2026, 11, 6, 12);
      expect(reminderOccurrenceAfter(anchor, 'daily', now), DateTime(2026, 11, 7, 8));
    });

    test('weekly keeps the weekday', () {
      final anchor = DateTime(2026, 11, 2, 10); // Monday
      final next = reminderOccurrenceAfter(anchor, 'weekly', DateTime(2026, 11, 4));
      expect(next, DateTime(2026, 11, 9, 10));
      expect(next.weekday, DateTime.monday);
    });
  });

  group('Mileage', () {
    FuelEntry fill(String date, double odo, double litres, {bool? full}) =>
        FuelEntry(date: date, odometer: odo, rupees: 100, liters: litres, isFullTank: full);

    test('unrecorded odometer (0) does not inflate mileage', () {
      final entries = [
        fill('2026-03-19', 71, 1.12),
        fill('2026-03-22', 0, 0.93), // odometer not recorded
        fill('2026-03-23', 74, 1.86),
      ];
      // 3 km over all litres added after the first full fill (0.93 + 1.86)
      expect(averageMileage(entries), closeTo(3 / 2.79, 1e-9));
    });

    test('partial fills are added to the next full-tank segment', () {
      final entries = [
        fill('2026-01-01', 1000, 4, full: true),
        fill('2026-01-05', 1100, 2, full: false),
        fill('2026-01-10', 1200, 3, full: true),
      ];
      expect(averageMileage(entries), closeTo(200 / 5, 1e-9));
    });

    test('old JSON without the new fields still loads', () {
      final e = FuelEntry.fromJson({'date': '2026-01-01', 'odometer': 10, 'rupees': 5});
      expect(e.isFullTank, isNull);
      expect(e.liters, isNull);
      final bad = FuelEntry.fromJson({'date': null, 'odometer': null, 'rupees': null});
      expect(bad.hasOdometer, isFalse);
      expect(bad.tripA, isNull);
      expect(bad.tripF, isNull);

      final withTrips = FuelEntry.fromJson({
        'date': '2026-01-01',
        'odometer': 100,
        'rupees': 200,
        'tripA': 45.5,
        'tripF': 12.0,
      });
      expect(withTrips.tripA, 45.5);
      expect(withTrips.tripF, 12.0);
      expect(withTrips.toJson()['tripA'], 45.5);
      expect(withTrips.toJson()['tripF'], 12.0);
    });

    test('latestMileage returns the most recent completed full-tank segment', () {
      final entries = [
        fill('2026-01-01', 1000, 4, full: true),
        fill('2026-01-05', 1150, 3, full: true), // 150 / 3 = 50 km/l
        fill('2026-01-10', 1200, 1, full: false),
        fill('2026-01-15', 1310, 3, full: true), // 160 / (1 + 3) = 40 km/l
      ];
      expect(latestMileage(entries), closeTo(160 / 4, 1e-9));
      // Pending partial at the end does not override the latest completed segment
      entries.add(fill('2026-01-20', 1350, 1.5, full: false));
      expect(latestMileage(entries), closeTo(160 / 4, 1e-9));
    });

    test('latestMileage returns null when no full-tank segment is completed', () {
      final entries = [
        fill('2026-01-01', 1000, 4, full: true),
        fill('2026-01-05', 1100, 2, full: false),
      ];
      expect(latestMileage(entries), isNull);
    });

    test('computeMonthlyExpenses returns 12 months with zero-expense months', () {
      final fuel = [
        FuelEntry(date: '2026-01-10', odometer: 1000, rupees: 500, liters: 5),
        FuelEntry(date: '2026-03-15', odometer: 1200, rupees: 300, liters: 3),
        FuelEntry(date: '2025-12-20', odometer: 800, rupees: 400, liters: 4),
      ];
      final service = [
        ServiceEntry(id: 's1', date: '2026-03-20', odometer: 1250, cost: 1200, nextServiceOdometer: 3000),
      ];
      final monthly = computeMonthlyExpenses(fuel, service, 2026);
      expect(monthly.length, 12);
      expect(monthly[0].amountFor(ExpenseChartFilter.fuel), 500);
      expect(monthly[0].amountFor(ExpenseChartFilter.service), 0);
      expect(monthly[1].amountFor(ExpenseChartFilter.combined), 0); // Feb zero
      expect(monthly[2].amountFor(ExpenseChartFilter.fuel), 300);
      expect(monthly[2].amountFor(ExpenseChartFilter.service), 1200);
      expect(monthly[2].amountFor(ExpenseChartFilter.combined), 1500);
    });

    test('computeMileageTrend and summary use weighted average and handle partials', () {
      // Deliberately unsorted input to verify chronological sorting
      final entries = [
        fill('2026-03-20', 1360, 4, full: true), // +160 km / 4 L = 40 km/l
        fill('2026-01-01', 1000, 4, full: true),
        fill('2026-02-01', 1100, 1, full: false), // partial
        fill('2026-02-15', 1200, 3, full: true), // +200 km / (1 + 3) = 50 km/l
        fill('2026-03-25', 1400, 1, full: false), // incomplete cycle at end
      ];
      final points = computeMileageTrend(entries, range: MileageTimeRange.allTime);
      expect(points.length, 2);
      expect(points[0].mileage, closeTo(50.0, 1e-9));
      expect(points[1].mileage, closeTo(40.0, 1e-9));

      final summary = computeMileageSummary(points);
      expect(summary.latest, closeTo(40.0, 1e-9));
      expect(summary.previous, closeTo(50.0, 1e-9));
      // Weighted avg: (200 + 160) / (4 + 4) = 360 / 8 = 45.0
      expect(summary.weightedAverage, closeTo(45.0, 1e-9));
      expect(summary.highest, closeTo(50.0, 1e-9));
      expect(summary.lowest, closeTo(40.0, 1e-9));
      // (40 - 50) / 50 * 100 = -20%
      expect(summary.changePercent, closeTo(-20.0, 1e-9));

      final recent30 = computeMileageTrend(
        entries,
        range: MileageTimeRange.last30Days,
        now: DateTime(2026, 3, 25),
      );
      expect(recent30.length, 1);
      expect(recent30.first.mileage, closeTo(40.0, 1e-9));
    });
  });

  group('Bank debit SMS parser', () {
    test('extracts amount from typical UPI / bank debit SMS', () {
      final p1 = parseDebitSmsText('Rs.220.00 debited from A/c XX1234 via UPI to Chai Point');
      expect(p1, isNotNull);
      expect(p1!.amount, 220.0);

      final p2 = parseDebitSmsText('Dear Customer, INR 1,450.50 spent on your Card XX9876 at Amazon');
      expect(p2, isNotNull);
      expect(p2!.amount, 1450.50);

      final p3 = parseDebitSmsText('₹75 paid to Metro via PhonePe');
      expect(p3, isNotNull);
      expect(p3!.amount, 75.0);
    });

    test('ignores OTP, credit, and failed messages', () {
      expect(parseDebitSmsText('Your OTP is 458921 for Rs. 500 transaction'), isNull);
      expect(parseDebitSmsText('458921 is OTP for Rs 500 paid to Shop. Do not share it.'), isNull);
      expect(parseDebitSmsText('Rs.500 debited from A/c XX1234. Never share your OTP.')?.amount, 500);
      expect(parseDebitSmsText('A/c X1234 debited by 250.0 on 12Dec26 trf to Ravi. Bal Rs 9,000')?.amount, 250);
      expect(parseDebitSmsText('A/c debited with 1,200.50 on 12-12-26')?.amount, 1200.50);
      expect(parseDebitSmsText('Amount debited by 12-12-26 mandate Rs 99')?.amount, 99);
      expect(parseDebitSmsText('Rs. 1000.00 credited to your A/c XX1234'), isNull);
      expect(parseDebitSmsText('Your payment of Rs. 220.00 failed due to timeout'), isNull);
    });
  });

  group('Vault data safety', () {
    late Directory dir;
    late VaultService service;

    setUp(() async {
      dir = await Directory.systemTemp.createTemp('vault_safety');
      SharedPreferences.setMockInitialValues({'vault_path': dir.path});
      service = VaultService()..clearCache();
    });

    tearDown(() async {
      await dir.delete(recursive: true);
    });

    test('an unreadable file is preserved before it is overwritten', () async {
      final file = File('${dir.path}/expenses_data.json');
      await file.writeAsString('{"expenses": [ {"id": "1", BROKEN');
      final data = await service.loadVaultData();
      expect(data['expenses'], isEmpty);

      await service.saveExpenses([Expense(title: 'new', amount: 1, category: 'A', date: DateTime.now())]);

      final copies = dir.listSync().where((f) => f.path.contains('expenses_data.json.unreadable-')).toList();
      expect(copies, hasLength(1));
      expect(await File(copies.first.path).readAsString(), contains('BROKEN'));
      expect(json.decode(await file.readAsString())['expenses'], hasLength(1));
    });

    test('saving notes still works when notes_data.json is corrupt (copy kept)', () async {
      final file = File('${dir.path}/notes_data.json');
      await file.writeAsString('not json');
      await service.saveNotes([Note(title: 'kept', content: 'x', category: 'General')], ['General']);
      final saved = json.decode(await file.readAsString());
      expect((saved['notes'] as List).single['title'], 'kept');
      expect(dir.listSync().any((f) => f.path.contains('notes_data.json.unreadable-')), isTrue);
    });

    test('saving link categories never wipes notes', () async {
      await service.saveNotes([Note(title: 'n', content: '', category: 'General')], ['General']);
      await service.saveLinkCategories(['Work']);
      final saved = json.decode(await File('${dir.path}/notes_data.json').readAsString());
      expect(saved['notes'], hasLength(1));
      expect(saved['linkCategories'], ['Work']);
    });

    test('link categories saved in notes_data win over stale ones in links_data', () async {
      await File('${dir.path}/notes_data.json').writeAsString(json.encode({'notes': [], 'linkCategories': ['New']}));
      await File('${dir.path}/links_data.json').writeAsString(json.encode({'links': [], 'linkCategories': ['Old']}));
      final data = await service.loadVaultData();
      expect(data['linkCategories'], ['New']);
    });

    test('local backups copy every data file and are pruned', () async {
      await service.saveNotes([Note(title: 'n', content: '', category: 'General')], ['General']);
      await service.saveExpenses([]);
      final snap = await service.createLocalBackup('test');
      expect(snap, isNotNull);
      expect(File('$snap/notes_data.json').existsSync(), isTrue);
      expect(File('$snap/expenses_data.json').existsSync(), isTrue);

      for (int i = 0; i < 4; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 1100)); // unique timestamps
        await service.createLocalBackup('t$i', keep: 3);
      }
      final root = Directory('${dir.path}/${VaultService.backupFolderName}');
      expect(root.listSync().whereType<Directory>().length, 3);
    });

    test('daily backup runs once per day', () async {
      await service.saveExpenses([]);
      await service.dailyBackupIfNeeded();
      await service.dailyBackupIfNeeded();
      final root = Directory('${dir.path}/${VaultService.backupFolderName}');
      expect(root.listSync().whereType<Directory>().length, 1);
    });
  });
}
