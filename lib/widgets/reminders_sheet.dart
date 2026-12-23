import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:intl/intl.dart';

import '../models.dart';
import '../providers.dart';
import '../utils/date_text.dart';
import 'top_toast.dart';

const _amber = Color(0xFFF59E0B);
const _blue = Color(0xFF1D63D2);

/// Reminders that are on (still to ring, or rang and not marked Done),
/// soonest first. Note reminders set earlier are included.
List<Reminder> pendingReminders(List<Reminder> all) =>
    all.where((r) => !r.isDismissed).toList()
      ..sort((a, b) => a.dateTime.compareTo(b.dateTime));

/// Every reminder for the list: the ones that are on first (soonest first),
/// then the ones turned off or marked Done (latest first).
List<Reminder> listedReminders(List<Reminder> all) => [
  ...pendingReminders(all),
  ...all.where((r) => r.isDismissed).toList()
    ..sort((a, b) => b.dateTime.compareTo(a.dateTime)),
];

/// The ⏰ button in the Notes bar: the saved reminders, with edit, delete and
/// "+ New reminder".
Future<void> showRemindersSheet(BuildContext context) => showModalBottomSheet(
  context: context,
  isScrollControlled: true,
  builder: (_) => const _RemindersSheet(),
);

class _RemindersSheet extends ConsumerWidget {
  const _RemindersSheet();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final reminders = listedReminders(ref.watch(remindersProvider));
    final muted = Theme.of(
      context,
    ).colorScheme.onSurface.withValues(alpha: 0.6);
    final now = DateTime.now();

    return SafeArea(
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.of(context).size.height * 0.8,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 16, 12, 8),
              child: Row(
                children: [
                  const Icon(Icons.alarm, color: _amber),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      'Reminders',
                      style: GoogleFonts.lexend(
                        fontSize: 18,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                  IconButton(
                    icon: const Icon(Icons.close),
                    onPressed: () => Navigator.pop(context),
                  ),
                ],
              ),
            ),
            const Divider(height: 1),
            Flexible(
              child: reminders.isEmpty
                  ? Padding(
                      padding: const EdgeInsets.all(32),
                      child: Text(
                        'No reminders yet.\nTap "New reminder" to add one.',
                        textAlign: TextAlign.center,
                        style: TextStyle(color: muted),
                      ),
                    )
                  : ListView.builder(
                      shrinkWrap: true,
                      padding: const EdgeInsets.fromLTRB(12, 6, 12, 6),
                      itemCount: reminders.length,
                      itemBuilder: (context, i) {
                        final r = reminders[i];
                        final on = !r.isDismissed;
                        final due = on && !r.dateTime.isAfter(now);
                        final message =
                            r.description.trim().isNotEmpty &&
                                r.description.trim() != r.title.trim()
                            ? r.description.trim()
                            : null;
                        final faded = on ? null : muted;
                        // Same look as the Upcoming cards on the Dates tab: icon on the
                        // left, bold title with "in ..." beside it, grey lines below.
                        return Card(
                          margin: const EdgeInsets.symmetric(vertical: 3),
                          child: ListTile(
                            contentPadding: const EdgeInsets.only(
                              left: 12,
                              right: 0,
                            ),
                            horizontalTitleGap: 12,
                            leading: Opacity(
                              opacity: on ? 1 : 0.4,
                              child: Text(
                                r.alarm ? '⏰' : '🔔',
                                style: const TextStyle(fontSize: 26),
                              ),
                            ),
                            title: Row(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Expanded(
                                  child: Text(
                                    r.title,
                                    maxLines: 2,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      fontSize: 16,
                                      fontWeight: FontWeight.w800,
                                      color: faded,
                                    ),
                                  ),
                                ),
                                if (on) ...[
                                  const SizedBox(width: 8),
                                  Text(
                                    _timeLeft(r.dateTime, now),
                                    style: TextStyle(
                                      fontSize: 13,
                                      fontWeight: FontWeight.w800,
                                      color: due ? Colors.red : _blue,
                                    ),
                                  ),
                                ],
                              ],
                            ),
                            subtitle: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  DateFormat(
                                    'd MMM yyyy · h:mm a',
                                  ).format(r.dateTime),
                                  style: TextStyle(fontSize: 14, color: muted),
                                ),
                                if (message != null)
                                  Padding(
                                    padding: const EdgeInsets.only(top: 2),
                                    child: Text(
                                      message,
                                      maxLines: 2,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                        fontSize: 13,
                                        color: on
                                            ? const Color(0xFF60A5FA)
                                            : muted,
                                      ),
                                    ),
                                  ),
                              ],
                            ),
                            // Tap to change date, time or message.
                            onTap: () =>
                                showReminderEditor(context, ref, existing: r),
                            trailing: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                // Bell: tap to turn the reminder off, tap again to turn it on.
                                IconButton(
                                  tooltip: on ? 'Turn off' : 'Turn on',
                                  visualDensity: VisualDensity.compact,
                                  icon: Icon(
                                    !on
                                        ? Icons.notifications_off_outlined
                                        : due
                                        ? Icons.notifications_active
                                        : Icons.notifications_active_outlined,
                                    size: 24,
                                    color: !on
                                        ? muted
                                        : due
                                        ? Colors.red
                                        : _amber,
                                  ),
                                  onPressed: () async {
                                    final notifier = ref.read(
                                      remindersProvider.notifier,
                                    );
                                    if (on) {
                                      await notifier.updateReminder(
                                        r.copyWith(isDismissed: true),
                                      );
                                    } else if (r.dateTime.isAfter(
                                      DateTime.now(),
                                    )) {
                                      await notifier.updateReminder(
                                        r.copyWith(isDismissed: false),
                                      );
                                    } else {
                                      // Its time has passed: pick a new one; Save turns it on.
                                      await showReminderEditor(
                                        context,
                                        ref,
                                        existing: r,
                                      );
                                    }
                                  },
                                ),
                                IconButton(
                                  tooltip: 'Delete',
                                  visualDensity: VisualDensity.compact,
                                  icon: const Icon(
                                    Icons.delete_outline,
                                    size: 21,
                                    color: Colors.red,
                                  ),
                                  onPressed: () async {
                                    if (!await confirmYesNo(
                                      context,
                                      'Delete reminder?',
                                      r.title,
                                    ))
                                      return;
                                    await ref
                                        .read(remindersProvider.notifier)
                                        .deleteReminder(r.id);
                                  },
                                ),
                              ],
                            ),
                          ),
                        );
                      },
                    ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
              child: FilledButton.icon(
                style: FilledButton.styleFrom(
                  backgroundColor: _blue,
                  padding: const EdgeInsets.symmetric(vertical: 14),
                ),
                icon: const Icon(Icons.add_alarm),
                label: const Text('New reminder'),
                onPressed: () => showReminderEditor(context, ref),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Date, time and message for a new reminder (filled with now), or to change
/// [existing]. Saves and schedules the notification.
Future<void> showReminderEditor(
  BuildContext context,
  WidgetRef ref, {
  Reminder? existing,
}) => showModalBottomSheet(
  context: context,
  isScrollControlled: true,
  builder: (_) => _ReminderEditor(existing: existing),
);

class _ReminderEditor extends ConsumerStatefulWidget {
  final Reminder? existing;
  const _ReminderEditor({this.existing});

  @override
  ConsumerState<_ReminderEditor> createState() => _ReminderEditorState();
}

class _ReminderEditorState extends ConsumerState<_ReminderEditor> {
  late final TextEditingController _message;
  late DateTime _date;
  late TimeOfDay _time;
  // Sound: false = notification tone (once), true = alarm tone (keeps ringing).
  late bool _alarm;

  bool get _isNote => widget.existing?.id.startsWith('note_') ?? false;

  @override
  void initState() {
    super.initState();
    final e = widget.existing;
    // A new reminder starts 2 minutes from now, so Save works straight away.
    final when = e?.dateTime ?? DateTime.now().add(const Duration(minutes: 2));
    _date = DateTime(when.year, when.month, when.day);
    _time = TimeOfDay.fromDateTime(when);
    _alarm = e?.alarm ?? false;
    // Own reminders keep the message as the title; note reminders keep the note's title.
    _message = TextEditingController(
      text: e == null
          ? ''
          : (_isNote
                ? e.title
                : e.description.isNotEmpty
                ? e.description
                : e.title),
    );
  }

  @override
  void dispose() {
    _message.dispose();
    super.dispose();
  }

  DateTime get _when =>
      DateTime(_date.year, _date.month, _date.day, _time.hour, _time.minute);

  Future<void> _pickDate() async {
    final today = DateUtils.dateOnly(DateTime.now());
    final picked = await showDatePicker(
      context: context,
      initialDate: _date.isBefore(today) ? today : _date,
      firstDate: today,
      lastDate: DateTime(today.year + 10),
    );
    if (picked != null) setState(() => _date = picked);
  }

  /// Time on a wheel: slide hours and minutes up or down.
  Future<void> _pickTime() async {
    var picked = _time;
    // Opens in the middle of the screen, like the date window.
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Select time'),
        contentPadding: const EdgeInsets.fromLTRB(12, 16, 12, 0),
        content: SizedBox(
          width: 280,
          height: 220,
          child: CupertinoTheme(
            data: CupertinoThemeData(
              brightness: Theme.of(ctx).brightness,
              textTheme: CupertinoTextThemeData(
                dateTimePickerTextStyle: TextStyle(
                  fontSize: 22,
                  color: Theme.of(ctx).colorScheme.onSurface,
                ),
              ),
            ),
            child: CupertinoDatePicker(
              mode: CupertinoDatePickerMode.time,
              initialDateTime: DateTime(2000, 1, 1, _time.hour, _time.minute),
              onDateTimeChanged: (d) => picked = TimeOfDay.fromDateTime(d),
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('OK'),
          ),
        ],
      ),
    );
    if (ok == true) setState(() => _time = picked);
  }

  Future<void> _save() async {
    final text = _message.text.trim();
    // Problems show as a red toast at the top, not under the message box.
    String? problem;
    if (text.isEmpty) {
      problem = 'Write a message';
    } else if (!_when.isAfter(DateTime.now())) {
      problem = 'Pick a time in the future';
    }
    if (problem != null) {
      showTopToast(
        context,
        problem,
        icon: Icons.error_outline,
        color: kToastRed,
      );
      return;
    }

    final notifier = ref.read(remindersProvider.notifier);
    final title = text.split('\n').first.trim();
    final e = widget.existing;
    if (e == null) {
      await notifier.addReminder(
        Reminder(
          title: title,
          description: text,
          dateTime: _when,
          alarm: _alarm,
        ),
      );
    } else {
      await notifier.updateReminder(
        e.copyWith(
          title: title,
          description: _isNote ? e.description : text,
          dateTime: _when,
          isDismissed: false,
          alarm: _alarm,
        ),
      );
    }
    if (!mounted) return;
    showTopToast(
      context,
      'Reminder set for ${DateFormat('d MMM · h:mm a').format(_when)}',
      icon: Icons.alarm,
    );
    Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    Widget field(
      IconData icon,
      String label,
      String value,
      VoidCallback onTap,
    ) => Expanded(
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: onTap,
        child: InputDecorator(
          decoration: InputDecoration(
            labelText: label,
            prefixIcon: Icon(icon, color: _blue),
            border: const OutlineInputBorder(),
          ),
          child: Text(
            value,
            style: const TextStyle(fontWeight: FontWeight.w700),
          ),
        ),
      ),
    );

    final media = MediaQuery.of(context);

    return Padding(
      padding: EdgeInsets.only(bottom: media.viewInsets.bottom),
      child: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(20, 8, 12, 16),
          child: ConstrainedBox(
            constraints: const BoxConstraints(),
            child: IntrinsicHeight(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      const Icon(Icons.add_alarm, color: _amber),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          widget.existing == null
                              ? 'Set reminder'
                              : 'Edit reminder',
                          style: GoogleFonts.lexend(
                            fontSize: 18,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                      IconButton(
                        tooltip: 'Close',
                        icon: const Icon(Icons.close),
                        onPressed: () => Navigator.pop(context),
                      ),
                    ],
                  ),
                  const SizedBox(height: 22),
                  Row(
                    children: [
                      field(
                        Icons.calendar_today,
                        'Date',
                        DateFormat('d MMM yyyy').format(_date),
                        _pickDate,
                      ),
                      const SizedBox(width: 12),
                      field(
                        Icons.access_time,
                        'Time',
                        _time.format(context),
                        _pickTime,
                      ),
                    ],
                  ),
                  const SizedBox(height: 14),
                  // Sound for this reminder.
                  SegmentedButton<bool>(
                    showSelectedIcon: false,
                    segments: const [
                      ButtonSegment(
                        value: false,
                        icon: Icon(Icons.notifications_active_outlined),
                        label: Text('Notification tone'),
                      ),
                      ButtonSegment(
                        value: true,
                        icon: Icon(Icons.alarm),
                        label: Text('Alarm tone'),
                      ),
                    ],
                    selected: {_alarm},
                    onSelectionChanged: (v) => setState(() => _alarm = v.first),
                  ),
                  const SizedBox(height: 16),
                  TextField(
                    controller: _message,
                    autofocus: widget.existing == null,
                    minLines: 5,
                    maxLines: 8,
                    textCapitalization: TextCapitalization.sentences,
                    // Rebuild so the clear button shows or hides with the text.
                    onChanged: (_) => setState(() {}),
                    decoration: InputDecoration(
                      labelText: _isNote ? 'Title' : 'Message',
                      border: const OutlineInputBorder(),
                    ),
                  ),
                  // "Clear" at the bottom right of the message box.
                  Align(
                    alignment: Alignment.centerRight,
                    child: TextButton.icon(
                      style: TextButton.styleFrom(
                        visualDensity: VisualDensity.compact,
                        foregroundColor: Colors.red,
                      ),
                      onPressed: _message.text.isEmpty
                          ? null
                          : () => setState(_message.clear),
                      icon: const Icon(Icons.clear_all, size: 18),
                      label: const Text('Clear'),
                    ),
                  ),
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      Expanded(
                        child: OutlinedButton(
                          style: OutlinedButton.styleFrom(
                            padding: const EdgeInsets.symmetric(vertical: 14),
                          ),
                          onPressed: () => Navigator.pop(context),
                          child: const Text('Cancel'),
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: FilledButton.icon(
                          style: FilledButton.styleFrom(
                            backgroundColor: _blue,
                            padding: const EdgeInsets.symmetric(vertical: 14),
                          ),
                          icon: const Icon(Icons.check),
                          label: const Text('Save'),
                          onPressed: _save,
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// "in 25 min", "in 3 hr 10 min", "in 2 days", "Time passed".
String _timeLeft(DateTime when, DateTime now) {
  final d = when.difference(now);
  if (d.inSeconds <= 0) return 'Time passed';
  if (d.inMinutes < 60) return 'in ${d.inMinutes < 1 ? 1 : d.inMinutes} min';
  if (d.inHours < 24) {
    final m = d.inMinutes % 60;
    return 'in ${d.inHours} hr${m > 0 ? ' $m min' : ''}';
  }
  return 'in ${timeSpan(now, when)}';
}
