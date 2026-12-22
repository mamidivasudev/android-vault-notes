import 'package:intl/intl.dart';

/// "5th Jan 2027"
String longDate(DateTime date) {
  final day = date.day;
  final suffix = day >= 11 && day <= 13
      ? 'th'
      : switch (day % 10) { 1 => 'st', 2 => 'nd', 3 => 'rd', _ => 'th' };
  return '$day$suffix ${DateFormat('MMM yyyy').format(date)}';
}

/// "21 days left", "2 months 7 days left", "4 years 1 month left",
/// "Tomorrow", "Today", "Yesterday" or "2 months ago" for [date] seen on [now].
String daysLeftText(DateTime date, DateTime now) {
  // UTC, so a clock change never makes a day shorter.
  final day = DateTime.utc(date.year, date.month, date.day);
  final today = DateTime.utc(now.year, now.month, now.day);
  final days = day.difference(today).inDays;
  if (days == 0) return 'Today';
  if (days == 1) return 'Tomorrow';
  if (days == -1) return 'Yesterday';
  final span = timeSpan(days > 0 ? today : day, days > 0 ? day : today);
  return days > 0 ? '$span left' : '$span ago';
}

/// Calendar time from [start] to [end] (dates only), largest two parts:
/// "9 days", "2 months 7 days", "4 years 1 month".
String timeSpan(DateTime start, DateTime end) {
  var months = end.month - start.month + 12 * (end.year - start.year);
  var days = end.day - start.day;
  if (days < 0) {
    months--;
    days += DateTime.utc(end.year, end.month, 0).day; // days in the month before [end]
  }
  final years = months ~/ 12;
  months %= 12;
  String part(int n, String word) => '$n $word${n == 1 ? '' : 's'}';
  if (years > 0) return [part(years, 'year'), if (months > 0) part(months, 'month')].join(' ');
  if (months > 0) return [part(months, 'month'), if (days > 0) part(days, 'day')].join(' ');
  return part(days, 'day');
}
