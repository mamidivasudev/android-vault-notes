import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:intl/intl.dart';

import '../notification_service.dart';
import '../widgets/top_toast.dart';
import 'extras_models.dart';
import 'extras_store.dart';
import 'extras_widgets.dart';
import '../utils/date_text.dart';
import '../utils/voice_parsers.dart';
import '../widgets/voice_mic.dart';

/// Built-in categories, in the order they are offered. Household counts days
/// since the date; the others come round every year.
const _builtIn = [
  DateCategory(name: 'Household', since: true),
  DateCategory(name: 'Birthday'),
  DateCategory(name: 'Anniversary'),
  DateCategory(name: 'Other'),
];

String _emoji(String type) => switch (type) {
      'Household' => '🏠',
      'Birthday' => '🎂',
      'Anniversary' => '💍',
      'Other' => '📅',
      'Vehicle' => '🛵',
      _ => '📌',
    };

/// Months and days from [start] to [end] (both dates only), e.g. "5 months - 25 days".
String _span(DateTime start, DateTime end) {
  var months = end.month - start.month + 12 * (end.year - start.year);
  var days = end.day - start.day;
  if (days < 0) {
    months--;
    days += DateTime(end.year, end.month, 0).day; // days in the month before [end]
  }
  return [
    if (months > 0) '$months month${months == 1 ? '' : 's'}',
    if (days > 0) '$days day${days == 1 ? '' : 's'}',
  ].join(' - ');
}

/// "4 days", "1 month - 3 days" since [from] (today = "Today").
String _since(DateTime from) {
  final now = DateTime.now();
  final start = DateTime(from.year, from.month, from.day);
  final today = DateTime(now.year, now.month, now.day);
  if (!start.isBefore(today)) return 'Today';
  var months = today.month - start.month + 12 * (today.year - start.year);
  var days = today.day - start.day;
  if (days < 0) {
    months--;
    days += DateTime(today.year, today.month, 0).day;
  }
  return [
    if (months > 0) '$months month${months == 1 ? '' : 's'}',
    if (days > 0) '$days day${days == 1 ? '' : 's'}',
  ].join(' - ');
}

class ImportantDatesView extends ConsumerStatefulWidget {
  const ImportantDatesView({super.key});

  @override
  ConsumerState<ImportantDatesView> createState() => _ImportantDatesViewState();
}

class _ImportantDatesViewState extends ConsumerState<ImportantDatesView> {
  final Set<String> _selected = {};
  bool _selecting = false;

  void _startSelecting(String id) => setState(() {
        _selecting = true;
        _selected.add(id);
      });

  void _toggle(String id) => setState(() => _selected.contains(id) ? _selected.remove(id) : _selected.add(id));

  void _stopSelecting() => setState(() {
        _selecting = false;
        _selected.clear();
      });

  /// "gas started today, remind in 30 days" → the form, filled in, to check.
  Future<void> _byVoice() async {
    final words = await listenOnce(context,
        title: 'Date by voice', hint: 'e.g. "gas started today, remind in 30 days" or "Amma birthday 15 March"');
    if (words == null || !mounted) return;
    final p = parseSpokenDate(words);
    final day = p.date ?? DateUtils.dateOnly(DateTime.now());
    final draft = ImportantDate(
      title: p.title,
      type: p.type,
      since: p.type == 'Household',
      month: day.month,
      day: day.day,
      year: p.yearKnown ? day.year : null,
      remindOn: p.remindOn,
    );
    if (!mounted) return;
    showDateEditor(context, ref, null, draft: draft);
  }

  Future<void> _deleteSelected(List<ImportantDate> all) async {
    if (_selected.isEmpty) {
      showTopToast(context, 'Tick the dates to delete first', icon: Icons.info, color: kToastBlue);
      return;
    }
    final n = _selected.length;
    if (!await confirmYesNo(context, 'Delete?', 'Delete $n date${n == 1 ? '' : 's'}?')) return;
    final removed = all.where((d) => _selected.contains(d.id)).toList();
    final notifier = ref.read(importantDatesProvider.notifier);
    await notifier.deleteMany({..._selected});
    if (!mounted) return;
    _stopSelecting();
    showTopToast(context, '$n date${n == 1 ? '' : 's'} deleted',
        icon: Icons.delete, color: kToastRed, actionLabel: 'UNDO', onAction: () => notifier.restoreMany(removed));
  }

  @override
  Widget build(BuildContext context) {
    final now = DateTime.now();
    final all = ref.watch(importantDatesProvider);
    final scheme = Theme.of(context).colorScheme;

    // "Since" items first (Household, then any own "since" categories), then yearly ones.
    final sinceGroups = <String, List<ImportantDate>>{};
    for (final d in all.where((d) => d.isHousehold)) {
      sinceGroups.putIfAbsent(d.type, () => []).add(d);
    }
    final sinceOrder = sinceGroups.keys.toList()..sort((a, b) => a == 'Household' ? -1 : b == 'Household' ? 1 : a.compareTo(b));
    for (final list in sinceGroups.values) {
      list.sort((a, b) => b.startDate.compareTo(a.startDate));
    }
    final yearly = all.where((d) => !d.isHousehold).toList()..sort((a, b) => a.daysUntil(now).compareTo(b.daysUntil(now)));

    // The name is big and bold; the dates under it are smaller and grey.
    final nameStyle = GoogleFonts.lexend(fontSize: 17, fontWeight: FontWeight.w700, color: scheme.onSurface);
    final dateStyle = TextStyle(fontSize: 13, color: scheme.onSurface.withValues(alpha: 0.65));

    Widget tile(ImportantDate d) {
      final selected = _selected.contains(d.id);
      final String subtitle;
      final String trailing;
      var highlight = false;
      if (d.isHousehold) {
        subtitle = ''; // see _householdDates
        trailing = _since(d.startDate);
      } else {
        final days = d.daysUntil(now);
        final years = d.yearsOnNext(now);
        highlight = days == 0;
        // Date (with the year when known), then the age / number of years, one per line.
        subtitle = [
          d.year == null
              ? DateFormat('d MMMM').format(d.inYear(now.year))
              : DateFormat('d MMMM yyyy').format(DateTime(d.year!, d.month, d.day)),
          if (years != null && years > 0) '$years year${years == 1 ? '' : 's'}',
        ].join('\n');
        trailing = days == 0
            ? 'Today 🎉'
            : days == 1
                ? 'Tomorrow'
                : 'in ${_span(DateUtils.dateOnly(now), d.nextFrom(now))}'; // "in 24 days" / "in 5 months - 25 days"
      }
      return Card(
        margin: const EdgeInsets.symmetric(vertical: 3),
        color: selected ? tintedCard(context) : highlight ? tintedCard(context, 0.10) : null,
        child: ListTile(
          contentPadding: const EdgeInsets.symmetric(horizontal: 12),
          horizontalTitleGap: 12,
          onTap: () => _selecting ? _toggle(d.id) : showDateEditor(context, ref, d),
          onLongPress: () => _selecting ? _toggle(d.id) : _startSelecting(d.id),
          leading: _selecting
              ? Checkbox(value: selected, onChanged: (_) => _toggle(d.id))
              : Text(_emoji(d.type), style: const TextStyle(fontSize: 28)),
          title: d.isHousehold
              // The time goes beside the name, so the long lines below fit.
              ? Row(
                  children: [
                    Expanded(child: Text(d.title, style: nameStyle)),
                    const SizedBox(width: 8),
                    Text(trailing, style: TextStyle(fontSize: 13, fontWeight: FontWeight.w800, color: scheme.primary)),
                  ],
                )
              : Text(d.title, style: nameStyle),
          subtitle: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (d.isHousehold) _householdDates(d, now, scheme) else Text(subtitle, style: dateStyle),
              // Notes as one light-blue line, like on expense cards.
              if (d.notes.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: 2),
                  child: Text(
                    d.notes,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(color: Color(0xFF60A5FA), fontSize: 13),
                  ),
                ),
            ],
          ),
          trailing: d.isHousehold ? null : Text(trailing, style: TextStyle(fontWeight: FontWeight.w800, color: scheme.primary)),
        ),
      );
    }

    final allSelected = all.isNotEmpty && _selected.length == all.length;
    return PopScope(
      canPop: !_selecting,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _stopSelecting();
      },
      child: ExtrasScaffold(
        onAdd: () => showDateEditor(context, ref, null),
        onVoice: _byVoice,
        child: Column(
          children: [
            if (_selecting)
              Material(
                color: scheme.primary.withValues(alpha: 0.08),
                child: Row(
                  children: [
                    IconButton(tooltip: 'Cancel', icon: const Icon(Icons.close), onPressed: _stopSelecting),
                    Expanded(child: Text('${_selected.length} selected', style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700))),
                    IconButton(
                      tooltip: 'Select all',
                      icon: Icon(allSelected ? Icons.check_box : Icons.check_box_outline_blank),
                      onPressed: () => setState(() {
                        allSelected ? _selected.clear() : _selected.addAll(all.map((d) => d.id));
                      }),
                    ),
                    IconButton(tooltip: 'Delete', icon: const Icon(Icons.delete, color: Colors.red), onPressed: () => _deleteSelected(all)),
                  ],
                ),
              ),
            Expanded(
              child: all.isEmpty
                  ? const ExtrasEmpty(
                      icon: Icons.event_outlined,
                      text: 'No dates yet',
                      hint: 'Tap + to add household items (like gas used date), birthdays or anniversaries.',
                    )
                  : ListView(
                      padding: const EdgeInsets.fromLTRB(12, 8, 12, 150),
                      children: [
                        for (final type in sinceOrder) ...[
                          ExtrasHeading(type),
                          for (final d in sinceGroups[type]!) tile(d),
                          const SizedBox(height: 8),
                        ],
                        if (yearly.isNotEmpty) ...[
                          if (sinceOrder.isNotEmpty) const ExtrasHeading('Upcoming'),
                          for (final d in yearly) tile(d),
                        ],
                      ],
                    ),
            ),
          ],
        ),
      ),
    );
  }
}

/// [draft] pre-fills a new date (from voice); it is still saved as new.
Future<void> showDateEditor(BuildContext context, WidgetRef ref, ImportantDate? date, {ImportantDate? draft}) {
  return showModalBottomSheet(
    useSafeArea: true,
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (_) => _DateEditor(date: date, draft: draft),
  );
}

/// "Started Date : 12th Nov 2026" and "Reminder Date : 23rd Dec 2026", with the
/// dates lined up in bold and the days left on the right.
Widget _householdDates(ImportantDate d, DateTime now, ColorScheme scheme) {
  final remind = d.remindAt;
  final label = TextStyle(fontSize: 13, color: scheme.onSurface.withValues(alpha: 0.65));
  final bold = GoogleFonts.lexend(fontSize: 13, fontWeight: FontWeight.w700, color: scheme.onSurface);
  TableRow row(String name, DateTime date) => TableRow(
        children: [
          Padding(padding: const EdgeInsets.symmetric(vertical: 2), child: Text(name, style: label)),
          Text('  :  ', style: label),
          Text(longDate(date), style: bold),
        ],
      );
  final left = remind == null ? null : daysLeftText(remind, now);
  final leftText = left == null
      ? null
      : Text(
          left,
          style: TextStyle(
            fontSize: 12,
            fontWeight: FontWeight.w800,
            color: remind!.isBefore(now) ? Colors.red : Colors.orange.shade800,
          ),
        );
  // Short ("14 days left") stays beside the dates; longer ("2 months 7 days
  // left") goes on its own line, so the dates keep their size.
  final below = left != null && left.length > 14;
  final dates = FittedBox(
    // Both lines shrink together on a narrow phone.
    fit: BoxFit.scaleDown,
    alignment: Alignment.centerLeft,
    child: Table(
      defaultColumnWidth: const IntrinsicColumnWidth(),
      defaultVerticalAlignment: TableCellVerticalAlignment.middle,
      children: [
        row('Started Date', d.startDate),
        if (remind != null) row('Reminder Date', remind),
      ],
    ),
  );
  if (below) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        dates,
        Padding(padding: const EdgeInsets.only(top: 2), child: Align(alignment: Alignment.centerRight, child: leftText)),
      ],
    );
  }
  return Row(
    crossAxisAlignment: CrossAxisAlignment.end,
    children: [
      Expanded(child: dates),
      if (leftText != null) Padding(padding: const EdgeInsets.only(left: 6, bottom: 2), child: leftText),
    ],
  );
}

class _DateEditor extends ConsumerStatefulWidget {
  final ImportantDate? date;
  final ImportantDate? draft;
  const _DateEditor({this.date, this.draft});

  @override
  ConsumerState<_DateEditor> createState() => _DateEditorState();
}

class _DateEditorState extends ConsumerState<_DateEditor> {
  ImportantDate? get _start => widget.date ?? widget.draft;
  late final _title = TextEditingController(text: _start?.title ?? '');
  late final _notes = TextEditingController(text: _start?.notes ?? '');
  late DateCategory _category = _start == null ? _builtIn.first : DateCategory(name: _start!.type, since: _start!.since);
  // A new date starts on today; it can be changed before saving.
  late DateTime? _picked = _start == null
      ? DateUtils.dateOnly(DateTime.now())
      : DateTime(_start!.year ?? DateTime.now().year, _start!.month, _start!.day);
  // Off for new dates: the picker starts on today, so its year is usually not the real birth year.
  late bool _knowYear = _start != null && _start!.year != null;
  late bool _dayBefore = widget.date?.remindDayBefore ?? true;
  late DateTime? _remindOn = _start?.remindAt;

  @override
  void dispose() {
    _title.dispose();
    _notes.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final title = _title.text.trim();
    final picked = _picked;
    if (title.isEmpty || picked == null) {
      showTopToast(context, 'Enter a name and pick the date', icon: Icons.info, color: kToastBlue);
      return;
    }
    // A reminder that has already passed would never come. An old one that was not changed can stay.
    final remind = _category.since ? _remindOn : null;
    if (remind != null && remind != widget.date?.remindAt && !remind.isAfter(DateTime.now())) {
      _showPastReminder();
      return;
    }
    // Changing a saved date asks first.
    if (widget.date != null && !await confirmYesNo(context, 'Update?', 'Save the changes to $title?')) return;
    if (!mounted) return;
    final since = _category.since;
    final d = ImportantDate(
      id: widget.date?.id,
      title: title,
      type: _category.name,
      since: since,
      month: picked.month,
      day: picked.day,
      year: since || _knowYear ? picked.year : null, // "since" items need the full date
      remindDayBefore: _dayBefore,
      notes: _notes.text.trim(),
      remindOn: since ? _remindOn : null,
    );
    if (!since || _remindOn != null) await NotificationService().requestPermissions();
    await ref.read(importantDatesProvider.notifier).save(d);
    if (!mounted) return;
    showTopToast(context, widget.date == null ? '$title added' : '$title updated');
    Navigator.pop(context);
  }

  void _showPastReminder() =>
      showTopToast(context, 'Time is over. Pick a later time', icon: Icons.info, color: kToastBlue);

  /// The date was picked: ask the time too. 9 AM unless another time was set.
  Future<void> _setReminderDate(DateTime? day) async {
    if (day == null) {
      setState(() => _remindOn = null);
      return;
    }
    final old = _remindOn;
    setState(() => _remindOn = DateTime(day.year, day.month, day.day, old?.hour ?? 9, old?.minute ?? 0));
    await _pickReminderTime();
  }

  Future<void> _pickReminderTime() async {
    final on = _remindOn;
    if (on == null) return;
    final time = await showTimePicker(
      context: context,
      initialTime: TimeOfDay.fromDateTime(on),
      helpText: 'Reminder time',
    );
    if (!mounted) return;
    // One second past midnight, because exactly midnight means "no time saved".
    final at = time == null
        ? on
        : DateTime(on.year, on.month, on.day, time.hour, time.minute, time.hour == 0 && time.minute == 0 ? 1 : 0);
    setState(() => _remindOn = at);
    if (!at.isAfter(DateTime.now())) _showPastReminder();
  }

  Future<void> _delete() async {
    final d = widget.date!;
    if (!await confirmYesNo(context, 'Delete?', 'Delete ${d.title}?')) return;
    final notifier = ref.read(importantDatesProvider.notifier);
    await notifier.delete(d.id);
    if (!mounted) return;
    showTopToast(context, '${d.title} deleted', icon: Icons.delete, color: kToastRed, actionLabel: 'UNDO', onAction: () => notifier.save(d));
    Navigator.pop(context);
  }

  /// "Started again today" (a new gas cylinder / oil packet): fills the form
  /// with today, keeping the reminder the same gap ahead. Saved with Update.
  void _restartToday() {
    final today = DateUtils.dateOnly(DateTime.now());
    final start = _picked;
    final remind = _remindOn;
    final gap = start == null || remind == null ? null : DateUtils.dateOnly(remind).difference(DateUtils.dateOnly(start)).inDays;
    setState(() {
      _picked = today;
      if (gap != null) _remindOn = DateTime(today.year, today.month, today.day + gap, remind!.hour, remind.minute, remind.second);
    });
    showTopToast(context, 'Set to today — tap Update to save', icon: Icons.restart_alt, color: kToastBlue);
  }

  Future<void> _newCategory() async {
    final name = TextEditingController();
    var since = false;
    final created = await showDialog<DateCategory>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialog) => AlertDialog(
          title: const Text('New category'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                controller: name,
                autofocus: true,
                textCapitalization: TextCapitalization.words,
                decoration: const InputDecoration(labelText: 'Name', hintText: 'e.g. Vehicle, Bills, Health', border: OutlineInputBorder()),
              ),
              const SizedBox(height: 8),
              RadioGroup<bool>(
                groupValue: since,
                onChanged: (v) => setDialog(() => since = v ?? false),
                child: const Column(
                  children: [
                    RadioListTile<bool>(
                      contentPadding: EdgeInsets.zero,
                      value: false,
                      title: Text('Repeats every year'),
                      subtitle: Text('Like a birthday, with reminders'),
                    ),
                    RadioListTile<bool>(
                      contentPadding: EdgeInsets.zero,
                      value: true,
                      title: Text('Counts days since'),
                      subtitle: Text('Like Household: "Started using 12 Nov · 4 days"'),
                    ),
                  ],
                ),
              ),
            ],
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
            FilledButton(
              onPressed: () {
                final n = name.text.trim();
                if (n.isNotEmpty) Navigator.pop(ctx, DateCategory(name: n, since: since));
              },
              child: const Text('Add'),
            ),
          ],
        ),
      ),
    );
    if (created == null || !mounted) return;
    final taken = [..._builtIn, ...ref.read(dateCategoriesProvider)].any((c) => c.name.toLowerCase() == created.name.toLowerCase());
    if (taken) {
      showTopToast(context, '${created.name} already exists', icon: Icons.info, color: kToastBlue);
      return;
    }
    await ref.read(dateCategoriesProvider.notifier).save(created);
    if (mounted) setState(() => _category = created);
  }

  Future<void> _deleteCategory(DateCategory c) async {
    if (!await confirmYesNo(context, 'Delete category?', 'Remove "${c.name}"? Dates already saved in it are kept.')) return;
    await ref.read(dateCategoriesProvider.notifier).remove(c.name.toLowerCase());
    if (mounted && _category.name == c.name) setState(() => _category = _builtIn.first);
  }

  @override
  Widget build(BuildContext context) {
    final own = ref.watch(dateCategoriesProvider);
    final categories = [
      ..._builtIn,
      ...own,
      // An old date whose category was removed still shows its own chip.
      if (![..._builtIn, ...own].any((c) => c.name == _category.name)) _category,
    ];
    final since = _category.since;
    return ExtrasSheet(
      title: widget.date == null ? 'New date' : 'Edit date',
      onSave: _save,
      saveLabel: widget.date == null ? 'Save' : 'Update',
      onDelete: widget.date == null ? null : _delete,
      children: [
        SizedBox(
          height: 40,
          child: ListView(
            scrollDirection: Axis.horizontal,
            children: [
              for (final c in categories)
                Padding(
                  padding: const EdgeInsets.only(right: 6),
                  child: GestureDetector(
                    // Long-press your own categories to remove them.
                    onLongPress: own.contains(c) ? () => _deleteCategory(c) : null,
                    child: ChoiceChip(
                      label: Text('${_emoji(c.name)} ${c.name}'),
                      selected: _category.name == c.name,
                      onSelected: (_) => setState(() => _category = c),
                    ),
                  ),
                ),
              ActionChip(avatar: const Icon(Icons.add, size: 18), label: const Text('New'), onPressed: _newCategory),
            ],
          ),
        ),
        const SizedBox(height: 12),
        TextField(
          controller: _title,
          autofocus: widget.date == null,
          textCapitalization: TextCapitalization.words,
          decoration: InputDecoration(
            labelText: 'Name',
            hintText: since ? 'e.g. Gas used date' : "e.g. Amma's birthday",
            border: const OutlineInputBorder(),
          ),
        ),
        const SizedBox(height: 12),
        DateField(label: since ? 'Started on' : 'Date', value: _picked, onChanged: (d) => setState(() => _picked = d)),
        if (since) ...[
          const SizedBox(height: 12),
          DateField(
            label: 'Reminder date (optional)',
            value: _remindOn,
            clearable: true,
            firstDate: DateUtils.dateOnly(DateTime.now()),
            onChanged: _setReminderDate,
          ),
          if (_remindOn != null) ...[
            const SizedBox(height: 12),
            InkWell(
              borderRadius: BorderRadius.circular(4),
              onTap: _pickReminderTime,
              child: InputDecorator(
                decoration: const InputDecoration(
                  labelText: 'Reminder time',
                  border: OutlineInputBorder(),
                  suffixIcon: Icon(Icons.access_time, size: 18),
                ),
                child: Text(DateFormat('h:mm a').format(_remindOn!)),
              ),
            ),
          ],
          Padding(
            padding: const EdgeInsets.only(top: 4, left: 4),
            child: Text(
                _remindOn == null
                    ? 'Pick a date and time to get a notification'
                    : 'Notification on ${longDate(_remindOn!)} at ${DateFormat('h:mm a').format(_remindOn!)}',
                style: TextStyle(fontSize: 12, color: Theme.of(context).colorScheme.onSurface.withValues(alpha: 0.6))),
          ),
        ],
        if (since && widget.date != null && widget.date!.isHousehold) ...[
          const SizedBox(height: 8),
          OutlinedButton.icon(icon: const Icon(Icons.restart_alt), label: const Text('Started again today'), onPressed: _restartToday),
        ],
        if (since) const SizedBox(height: 12),
        if (!since)
          CheckboxListTile(
            contentPadding: EdgeInsets.zero,
            controlAffinity: ListTileControlAffinity.leading,
            title: const Text('I know the year'),
            subtitle: const Text('Shows the age / number of years'),
            value: _knowYear,
            onChanged: (v) => setState(() => _knowYear = v ?? false),
          ),
        if (!since)
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('Remind me the day before'),
            subtitle: const Text('At 7 PM, plus 9 AM on the day'),
            value: _dayBefore,
            onChanged: (v) => setState(() => _dayBefore = v),
          ),
        TextField(controller: _notes, decoration: const InputDecoration(labelText: 'Notes (optional)', border: OutlineInputBorder())),
      ],
    );
  }
}
