import 'package:intl/intl.dart';

/// "5th Jan 2027"
String longDate(DateTime date) {
  final day = date.day;
  final suffix = day >= 11 && day <= 13
      ? 'th'
      : switch (day % 10) { 1 => 'st', 2 => 'nd', 3 => 'rd', _ => 'th' };
  return '$day$suffix ${DateFormat('MMM yyyy').format(date)}';
}

/// "21 days left", "Tomorrow", "Today" or "2 days ago" for [date] seen on [now].
String daysLeftText(DateTime date, DateTime now) {
  // UTC, so a clock change never makes a day shorter.
  final days = DateTime.utc(date.year, date.month, date.day).difference(DateTime.utc(now.year, now.month, now.day)).inDays;
  if (days == 0) return 'Today';
  if (days == 1) return 'Tomorrow';
  if (days > 1) return '$days days left';
  return days == -1 ? 'Yesterday' : '${-days} days ago';
}
