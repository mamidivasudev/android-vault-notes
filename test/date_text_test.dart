import 'package:flutter_test/flutter_test.dart';
import 'package:vault_notes/utils/date_text.dart';

void main() {
  test('long dates', () {
    String on(int day) => longDate(DateTime(2027, 1, day));
    expect([on(1), on(2), on(3), on(5)], ['1st Jan 2027', '2nd Jan 2027', '3rd Jan 2027', '5th Jan 2027']);
    expect([on(11), on(12), on(13), on(21)], ['11th Jan 2027', '12th Jan 2027', '13th Jan 2027', '21st Jan 2027']);
  });

  test('days left for a reminder', () {
    final reminder = DateTime(2027, 1, 5);
    expect(daysLeftText(reminder, DateTime(2026, 12, 15, 23, 30)), '21 days left');
    expect(daysLeftText(reminder, DateTime(2027, 1, 4, 8)), 'Tomorrow');
    expect(daysLeftText(reminder, DateTime(2027, 1, 5, 8)), 'Today');
    expect(daysLeftText(reminder, DateTime(2027, 1, 6)), 'Yesterday');
    expect(daysLeftText(reminder, DateTime(2027, 1, 7)), '2 days ago');
  });

  test('months and years left', () {
    final now = DateTime(2026, 12, 22, 13, 40);
    expect(daysLeftText(DateTime(2027, 1, 5), now), '14 days left');
    expect(daysLeftText(DateTime(2027, 3, 1), now), '2 months 7 days left');
    expect(daysLeftText(DateTime(2027, 1, 22), now), '1 month left');
    expect(daysLeftText(DateTime(2027, 12, 22), now), '1 year left');
    expect(daysLeftText(DateTime(2031, 2, 15), now), '4 years 1 month left');
    expect(daysLeftText(DateTime(2026, 10, 1), now), '2 months 21 days ago');
  });
}
