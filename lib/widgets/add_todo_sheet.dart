import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:uuid/uuid.dart';

import '../models/category.dart';
import '../models/todo_item.dart';
import '../providers/providers.dart';
import '../services/reminder_service.dart';
import '../utils/close_own_route.dart';
import 'paper.dart';

Future<void> showAddEditTodoSheet(
  BuildContext context,
  WidgetRef ref, {
  TodoItem? existing,
  DateTime? initialDate,
  String? initialCategoryId,
  bool archive = false,
}) {
  return showModalBottomSheet(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    // A page of the diary: paper with an inked top edge.
    backgroundColor: Theme.of(context).colorScheme.surface,
    shape: RoundedRectangleBorder(
      borderRadius: const BorderRadius.vertical(top: Radius.circular(18)),
      side: BorderSide(color: Diary.edge(context), width: 1.5),
    ),
    // The keyboard's room is added out here: only this padding follows the
    // keyboard frame by frame, not the whole form.
    builder: (context) => Theme(
      data: Diary.ruledFields(context),
      child: Padding(
        padding: EdgeInsets.only(
          bottom: MediaQuery.viewInsetsOf(context).bottom,
        ),
        child: SafeArea(
          child: AddEditTodoSheet(
            existing: existing,
            initialDate: initialDate,
            initialCategoryId: initialCategoryId,
            archive: archive,
          ),
        ),
      ),
    ),
  );
}

/// Deletes [todo] from its list. A repeating one asks first whether only
/// this day goes or this day and every one after it. Resolves to whether
/// anything was deleted.
Future<bool> deleteTodoAsking(
  BuildContext context,
  WidgetRef ref,
  TodoItem todo,
) async {
  final service = ref.read(firestoreServiceProvider);
  if (service == null) return false;
  if (!todo.isRepeating) {
    await service.deleteTodo(todo.id);
    return true;
  }
  final choice = await showDialog<String>(
    context: context,
    builder: (context) => SimpleDialog(
      title: const Text('반복하는 할 일이에요'),
      children: [
        SimpleDialogOption(
          onPressed: () => Navigator.pop(context, 'day'),
          child: const Text('이 날만 삭제'),
        ),
        SimpleDialogOption(
          onPressed: () => Navigator.pop(context, 'after'),
          child: const Text('이 날부터 모두 삭제'),
        ),
        SimpleDialogOption(
          onPressed: () => Navigator.pop(context),
          child: const Text('취소'),
        ),
      ],
    ),
  );
  switch (choice) {
    case 'day':
      await service.skipRepeatOn(todo.id, todo.dueDate!);
    case 'after':
      await service.endRepeatBefore(todo, todo.dueDate!);
    default:
      return false;
  }
  return true;
}

// A span is every day from one date to another; it is stored as a repeat on
// all seven weekdays that ends.
enum _Repeat { once, span, weekly, monthly }

const _weekdayNames = ['월', '화', '수', '목', '금', '토', '일'];

class AddEditTodoSheet extends ConsumerStatefulWidget {
  final TodoItem? existing;
  final DateTime? initialDate;
  final String? initialCategoryId;

  /// A new todo for 보관함: no day, so no repeat or reminder, and its
  /// category is picked here rather than coming from where it was opened.
  final bool archive;
  const AddEditTodoSheet({
    super.key,
    this.existing,
    this.initialDate,
    this.initialCategoryId,
    this.archive = false,
  });

  @override
  ConsumerState<AddEditTodoSheet> createState() => _AddEditTodoSheetState();
}

class _AddEditTodoSheetState extends ConsumerState<AddEditTodoSheet> {
  late final TextEditingController _titleController;
  late final TextEditingController _noteController;
  String? _categoryId;
  late DateTime _dueDate;
  // A repeat's first and last day (null = keeps going).
  late DateTime _repeatStart;
  DateTime? _repeatEnd;
  late bool _showNoteField;
  late bool _isPrivate;
  int? _remindMinutes;
  late _Repeat _repeat;
  late Set<int> _weekdays;
  late Set<int> _monthDays;
  // yyyy-MM-dd keys of the repeat's days taken off one by one.
  late Set<String> _skipDates;
  var _shownDays = 10;
  // yyyy-MM-dd keys of the repeat's days checked off.
  late Set<String> _doneDates;
  var _shownPastDays = 10;

  @override
  void initState() {
    super.initState();
    _titleController = TextEditingController(
      text: widget.existing?.title ?? '',
    );
    _noteController = TextEditingController(text: widget.existing?.note ?? '');
    _categoryId = widget.existing?.categoryId ?? widget.initialCategoryId;
    _dueDate = widget.existing?.dueDate ?? widget.initialDate ?? DateTime.now();
    _repeatStart = widget.existing?.seriesStart ?? _dueDate;
    _repeatEnd = widget.existing?.repeatEnd;
    // Adding a new todo starts with just the title field; note can be
    // expanded on demand. Editing shows the note if one already exists.
    _showNoteField = widget.existing != null && widget.existing!.note != null;
    _isPrivate = widget.existing?.isPrivate ?? false;
    _remindMinutes = widget.existing?.remindMinutes;
    _weekdays = {...?widget.existing?.repeatWeekdays};
    _monthDays = {...?widget.existing?.repeatMonthDays};
    _skipDates = {...?widget.existing?.skipDates};
    _doneDates = {...?widget.existing?.doneDates};
    final isSpan = _weekdays.length == 7 && _repeatEnd != null;
    if (isSpan) _weekdays.clear();
    _repeat = isSpan
        ? _Repeat.span
        : _weekdays.isNotEmpty
        ? _Repeat.weekly
        : _monthDays.isNotEmpty
        ? _Repeat.monthly
        : _Repeat.once;
  }

  /// The days to repeat on, as they get stored.
  List<int> get _pickedWeekdays => switch (_repeat) {
    _Repeat.span => const [1, 2, 3, 4, 5, 6, 7],
    _Repeat.weekly => _weekdays.toList()..sort(),
    _ => const [],
  };
  List<int> get _pickedMonthDays =>
      _repeat == _Repeat.monthly ? (_monthDays.toList()..sort()) : const [];

  /// Switching to a repeat starts with the todo's own day picked, so one
  /// tap already makes a working repeat. A span needs its last day, so that
  /// is asked right away; backing out leaves things as they were.
  Future<void> _setRepeat(_Repeat repeat) async {
    if (repeat == _Repeat.span && _repeatEnd == null) {
      await _pickRepeatEnd();
      if (!mounted || _repeatEnd == null) return;
    }
    setState(() {
      _repeat = repeat;
      if (repeat == _Repeat.weekly && _weekdays.isEmpty) {
        _weekdays.add(_repeatStart.weekday);
      }
      if (repeat == _Repeat.monthly && _monthDays.isEmpty) {
        _monthDays.add(_repeatStart.day);
      }
    });
  }

  Future<void> _pickRemindTime() async {
    final current = _remindMinutes;
    final picked = await showTimePicker(
      context: context,
      initialTime: current == null
          ? const TimeOfDay(hour: 9, minute: 0)
          : TimeOfDay(hour: current ~/ 60, minute: current % 60),
    );
    if (picked == null || !mounted) return;
    setState(() => _remindMinutes = picked.hour * 60 + picked.minute);
    // Ask right away, while it's clear what the permission is for.
    askReminderPermission(context);
  }

  /// The repeat's days up to today as checkboxes, so several missed ones
  /// can be checked off at once. Starts with the latest ten.
  List<Widget> _pastDays(BuildContext context) {
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final end = _repeatEnd;
    final days = [
      for (final d in repeatDays(
        start: _repeatStart,
        weekdays: _pickedWeekdays,
        monthDays: _pickedMonthDays,
        end: end != null && end.isBefore(today) ? end : today,
      ))
        if (!_skipDates.contains(dateKeyFor(d))) d,
    ];
    if (days.isEmpty) return const [];
    final hidden = days.length - _shownPastDays;
    return [
      const SizedBox(height: 12),
      Text('한 날 체크', style: Theme.of(context).textTheme.titleSmall),
      Text(
        '한 날짜를 여러 개 누르고 저장하면 한꺼번에 체크돼요',
        style: Theme.of(context).textTheme.bodySmall,
      ),
      const SizedBox(height: 8),
      Wrap(
        spacing: 6,
        // The chips bring their own room for a finger above and below.
        runSpacing: 0,
        children: [
          for (final d in days.skip(hidden > 0 ? hidden : 0))
            ChoiceChip(
              label: Text(DateFormat('M/d (E)', 'ko').format(d)),
              showCheckmark: false,
              selected: _doneDates.contains(dateKeyFor(d)),
              onSelected: (on) => setState(() {
                final key = dateKeyFor(d);
                on ? _doneDates.add(key) : _doneDates.remove(key);
              }),
            ),
        ],
      ),
      if (hidden > 0)
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton(
            onPressed: () => setState(() => _shownPastDays += 10),
            child: const Text('이전 날짜 더 보기'),
          ),
        ),
    ];
  }

  /// The repeat's next days as toggles: tap one to take that day off (or
  /// put it back), so several days can go at once and none is lost for good.
  List<Widget> _upcomingDays(BuildContext context) {
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final start = _repeatStart;
    final days = repeatDays(
      start: start.isAfter(today) ? start : today,
      weekdays: _pickedWeekdays,
      monthDays: _pickedMonthDays,
      end: _repeatEnd,
    ).take(_shownDays + 1).toList();
    if (days.isEmpty) return const [];
    return [
      const SizedBox(height: 12),
      Text('앞으로 뜰 날', style: Theme.of(context).textTheme.titleSmall),
      Text(
        '날짜를 누르면 그날만 빠지고, 다시 누르면 돌아와요',
        style: Theme.of(context).textTheme.bodySmall,
      ),
      const SizedBox(height: 8),
      Wrap(
        spacing: 6,
        runSpacing: 6,
        children: [
          for (final d in days.take(_shownDays))
            _DateToggle(
              label: DateFormat('M/d (E)', 'ko').format(d),
              on: !_skipDates.contains(dateKeyFor(d)),
              onTap: () => setState(() {
                final key = dateKeyFor(d);
                if (!_skipDates.remove(key)) _skipDates.add(key);
              }),
            ),
        ],
      ),
      if (days.length > _shownDays)
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton(
            onPressed: () => setState(() => _shownDays += 10),
            child: const Text('더 보기'),
          ),
        ),
    ];
  }

  /// 'M월 d일', with the year when it isn't this one.
  static String _dayLabel(DateTime d) => DateFormat(
    d.year == DateTime.now().year ? 'M월 d일' : 'yyyy년 M월 d일',
  ).format(d);

  Future<void> _pickRepeatStart() async {
    final now = DateTime.now();
    final yearAgo = DateTime(now.year - 1, now.month, now.day);
    final picked = await showDatePicker(
      context: context,
      initialDate: _repeatStart,
      firstDate: _repeatStart.isBefore(yearAgo) ? _repeatStart : yearAgo,
      // Never past the end, so the period can't turn inside out.
      lastDate: _repeatEnd ?? DateTime(now.year + 3, now.month, now.day),
    );
    if (picked != null) setState(() => _repeatStart = picked);
  }

  Future<void> _pickRepeatEnd() async {
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final from = _repeatStart.isAfter(today) ? _repeatStart : today;
    final picked = await showDatePicker(
      context: context,
      initialDate: _repeatEnd ?? from,
      firstDate: _repeatStart,
      lastDate: DateTime(from.year + 5, from.month, from.day),
    );
    if (picked != null) setState(() => _repeatEnd = picked);
  }

  String _repeatSummary() {
    final start = _dayLabel(_repeatStart);
    final end = _repeatEnd;
    final period = end == null ? '$start부터' : '$start부터 ${_dayLabel(end)}까지';
    if (_repeat == _Repeat.span) return '$period 매일 떠요';
    if (_repeat == _Repeat.weekly) {
      if (_weekdays.isEmpty) return '요일을 골라주세요';
      final days = (_weekdays.toList()..sort())
          .map((d) => _weekdayNames[d - 1])
          .join(', ');
      return '$period 매주 $days요일에 알아서 떠요';
    }
    if (_monthDays.isEmpty) return '날짜를 골라주세요';
    final days = (_monthDays.toList()..sort()).join(', ');
    return '$period 매달 $days일에 알아서 떠요';
  }

  bool _categoryIsPrivate(List<TodoCategory> categories) =>
      _categoryId != null &&
      categories.any((c) => c.id == _categoryId && c.isPrivate);

  @override
  void dispose() {
    _titleController.dispose();
    _noteController.dispose();
    super.dispose();
  }

  Future<void> _pickDueDate() async {
    final picked = await showDatePicker(
      context: context,
      initialDate: _dueDate,
      firstDate: DateTime.now().subtract(const Duration(days: 365)),
      lastDate: DateTime.now().add(const Duration(days: 365 * 3)),
    );
    if (picked != null) setState(() => _dueDate = picked);
  }

  bool _saving = false;

  /// One press, one item: the write takes a moment to reach the server,
  /// and presses in the meantime must not add copies.
  Future<void> _save() async {
    if (_saving) return;
    setState(() => _saving = true);
    try {
      await _saveOnce();
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _saveOnce() async {
    final title = _titleController.text.trim();
    if (title.isEmpty) return;
    final note = _noteController.text.trim();
    final service = ref.read(firestoreServiceProvider);
    if (service == null) return;

    final isPrivate = _categoryIsPrivate(
      ref.read(categoriesProvider).value ?? const <TodoCategory>[],
    );
    final weekdays = _pickedWeekdays;
    final monthDays = _pickedMonthDays;

    if (widget.existing == null) {
      final todo = TodoItem(
        id: const Uuid().v4(),
        title: title,
        categoryId: _categoryId,
        isDone: false,
        dueDate: widget.archive
            ? null
            : weekdays.isEmpty && monthDays.isEmpty
            ? _dueDate
            : _repeatStart,
        createdAt: DateTime.now(),
        order: DateTime.now().millisecondsSinceEpoch,
        note: note.isEmpty ? null : note,
        categoryIsPrivate: isPrivate,
        isPrivate: _isPrivate,
        repeatWeekdays: weekdays,
        repeatMonthDays: monthDays,
        remindMinutes: _remindMinutes,
        skipDates: _skipDates.toList()..sort(),
        repeatEnd: _repeat == _Repeat.once ? null : _repeatEnd,
      );
      await service.addTodo(todo);
    } else {
      final existing = widget.existing!;
      final now = DateTime.now();
      final updated = existing.copyWith(
        doneDates: _doneDates.toList()..sort(),
        doneTimes: {
          ...existing.doneTimes,
          for (final key in _doneDates)
            if (!existing.doneDates.contains(key)) key: now,
        },
        title: title,
        categoryId: _categoryId,
        clearCategory: _categoryId == null,
        dueDate: _dueDate,
        note: note.isEmpty ? null : note,
        clearNote: note.isEmpty,
        categoryIsPrivate: isPrivate,
        isPrivate: _isPrivate,
        repeatWeekdays: weekdays,
        repeatMonthDays: monthDays,
        remindMinutes: _remindMinutes,
        skipDates: _skipDates.toList()..sort(),
        clearRemind: _remindMinutes == null,
        // Back to one day: it stays on the day it was opened from.
        clearSeriesStart: weekdays.isEmpty && monthDays.isEmpty,
        seriesStart: _repeatStart,
        repeatEnd: _repeatEnd,
        clearRepeatEnd:
            _repeatEnd == null || (weekdays.isEmpty && monthDays.isEmpty),
      );
      await service.updateTodo(updated);
    }
    if (mounted) closeOwnRoute(context);
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.only(left: 20, right: 20, top: 20, bottom: 20),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(
                  child: Align(
                    alignment: Alignment.centerLeft,
                    child: Highlighted(
                      color: Diary.marker(context),
                      child: Text(
                        widget.existing != null
                            ? '할 일 수정'
                            : widget.archive
                            ? '보관함에 추가'
                            : '할 일 추가',
                        style: Theme.of(context).textTheme.titleLarge,
                      ),
                    ),
                  ),
                ),
                if (widget.existing != null)
                  IconButton(
                    icon: Icon(
                      Icons.delete_outline,
                      color: Theme.of(context).colorScheme.error,
                    ),
                    tooltip: '삭제',
                    onPressed: () async {
                      final deleted = await deleteTodoAsking(
                        context,
                        ref,
                        widget.existing!,
                      );
                      if (deleted && context.mounted) closeOwnRoute(context);
                    },
                  ),
              ],
            ),
            const SizedBox(height: 16),
            TextField(
              controller: _titleController,
              autofocus: true,
              decoration: const InputDecoration(labelText: '할 일'),
              textInputAction: TextInputAction.done,
              onSubmitted: (_) => _save(),
            ),
            if (_showNoteField) ...[
              const SizedBox(height: 12),
              TextField(
                controller: _noteController,
                autofocus: widget.existing == null,
                minLines: 2,
                maxLines: 5,
                decoration: const InputDecoration(
                  labelText: '메모',
                  alignLabelWithHint: true,
                ),
              ),
            ] else ...[
              const SizedBox(height: 4),
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton.icon(
                  onPressed: () => setState(() => _showNoteField = true),
                  icon: const Icon(Icons.add, size: 16),
                  label: const Text('메모 추가'),
                  style: TextButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                    padding: EdgeInsets.zero,
                  ),
                ),
              ),
            ],
            if (widget.archive) ...[
              const SizedBox(height: 12),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  for (final c
                      in ref.watch(categoriesProvider).value ??
                          const <TodoCategory>[])
                    ChoiceChip(
                      label: Text(c.name),
                      showCheckmark: false,
                      selected: _categoryId == c.id,
                      onSelected: (on) =>
                          setState(() => _categoryId = on ? c.id : null),
                    ),
                ],
              ),
            ] else ...[
              const SizedBox(height: 12),
              SegmentedButton<_Repeat>(
                segments: const [
                  ButtonSegment(value: _Repeat.once, label: Text('하루만')),
                  ButtonSegment(value: _Repeat.span, label: Text('기간')),
                  ButtonSegment(value: _Repeat.weekly, label: Text('요일마다')),
                  ButtonSegment(
                    value: _Repeat.monthly,
                    label: FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Text('매달 날짜'),
                    ),
                  ),
                ],
                selected: {_repeat},
                showSelectedIcon: false,
                onSelectionChanged: (s) => _setRepeat(s.single),
              ),
              if (_repeat != _Repeat.once) ...[
                if (_repeat != _Repeat.span) ...[
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: [
                      for (
                        var i = 1;
                        i <= (_repeat == _Repeat.weekly ? 7 : 31);
                        i++
                      )
                        _DayToggle(
                          label: _repeat == _Repeat.weekly
                              ? _weekdayNames[i - 1]
                              : '$i',
                          selected:
                              (_repeat == _Repeat.weekly
                                      ? _weekdays
                                      : _monthDays)
                                  .contains(i),
                          onTap: () => setState(() {
                            final set = _repeat == _Repeat.weekly
                                ? _weekdays
                                : _monthDays;
                            if (!set.remove(i)) set.add(i);
                          }),
                        ),
                    ],
                  ),
                ],
                const SizedBox(height: 6),
                Text(
                  _repeatSummary(),
                  style: Theme.of(context).textTheme.bodySmall,
                ),
                const SizedBox(height: 8),
                Row(
                  children: [
                    const Icon(Icons.date_range, size: 18),
                    const SizedBox(width: 6),
                    const Text('기간'),
                    const SizedBox(width: 8),
                    _PeriodButton(
                      label: _dayLabel(_repeatStart),
                      tooltip: '시작하는 날',
                      onPressed: _pickRepeatStart,
                    ),
                    const Padding(
                      padding: EdgeInsets.symmetric(horizontal: 6),
                      child: Text('~'),
                    ),
                    _PeriodButton(
                      label: _repeatEnd == null ? '계속' : _dayLabel(_repeatEnd!),
                      tooltip: '끝나는 날',
                      onPressed: _pickRepeatEnd,
                    ),
                    if (_repeatEnd != null && _repeat != _Repeat.span)
                      IconButton(
                        icon: const Icon(Icons.close, size: 18),
                        tooltip: '끝나는 날 없애기',
                        visualDensity: VisualDensity.compact,
                        onPressed: () => setState(() => _repeatEnd = null),
                      ),
                  ],
                ),
                if (widget.existing?.isRepeating ?? false)
                  ..._pastDays(context),
                ..._upcomingDays(context),
              ],
            ],
            // A repeat follows its days; only a one-day todo moves by date.
            if (widget.existing != null && _repeat == _Repeat.once) ...[
              const SizedBox(height: 12),
              Builder(
                builder: (context) {
                  final now = DateTime.now();
                  final today = DateTime(now.year, now.month, now.day);
                  final tomorrow = today.add(const Duration(days: 1));
                  final dueDay = DateTime(
                    _dueDate.year,
                    _dueDate.month,
                    _dueDate.day,
                  );
                  return Row(
                    children: [
                      ChoiceChip(
                        label: const Text('오늘 하기'),
                        showCheckmark: false,
                        selected: dueDay == today,
                        onSelected: (_) => setState(() => _dueDate = today),
                      ),
                      const SizedBox(width: 8),
                      ChoiceChip(
                        label: const Text('내일 하기'),
                        showCheckmark: false,
                        selected: dueDay == tomorrow,
                        onSelected: (_) => setState(() => _dueDate = tomorrow),
                      ),
                    ],
                  );
                },
              ),
              const SizedBox(height: 8),
              OutlinedButton.icon(
                onPressed: _pickDueDate,
                style: OutlinedButton.styleFrom(
                  iconColor: Theme.of(context).colorScheme.primary,
                ),
                icon: const Icon(Icons.calendar_today, size: 18),
                label: Text(DateFormat('yyyy년 M월 d일').format(_dueDate)),
              ),
            ],
            const SizedBox(height: 8),
            if (!widget.archive)
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.notifications_none),
                title: const Text('알림'),
                subtitle: const Text('그 시간에 폰 잠금 화면과 알림창에 소리 없이 떠요'),
                onTap: _pickRemindTime,
                trailing: _remindMinutes == null
                    ? TextButton(
                        onPressed: _pickRemindTime,
                        child: const Text('시간 정하기'),
                      )
                    : InputChip(
                        label: Text(
                          TimeOfDay(
                            hour: _remindMinutes! ~/ 60,
                            minute: _remindMinutes! % 60,
                          ).format(context),
                        ),
                        onPressed: _pickRemindTime,
                        deleteButtonTooltipMessage: '알림 끄기',
                        onDeleted: () => setState(() => _remindMinutes = null),
                      ),
              ),
            Builder(
              builder: (context) {
                final inPrivateCategory = _categoryIsPrivate(
                  ref.watch(categoriesProvider).value ?? const [],
                );
                return SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  value: _isPrivate || inPrivateCategory,
                  onChanged: inPrivateCategory
                      ? null
                      : (v) => setState(() => _isPrivate = v),
                  secondary: const Icon(Icons.lock_outline),
                  title: const Text('나만 보기'),
                  subtitle: Text(
                    inPrivateCategory
                        ? '비공개 카테고리라 이미 친구에게 안 보여요'
                        : '켜면 친구에게 이 할 일이 보이지 않아요',
                  ),
                );
              },
            ),
            const SizedBox(height: 12),
            FilledButton(
              onPressed: _saving ? null : _save,
              child: Text(widget.existing == null ? '추가' : '저장'),
            ),
          ],
        ),
      ),
    );
  }
}

/// One round weekday or month-day button: seven fit on a phone's row.
class _DayToggle extends StatelessWidget {
  final String label;
  final bool selected;
  final VoidCallback onTap;

  const _DayToggle({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final edge = Diary.edge(context);
    return Semantics(
      button: true,
      selected: selected,
      child: InkWell(
        onTap: onTap,
        customBorder: const CircleBorder(),
        child: Container(
          width: 38,
          height: 38,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: selected ? edge : null,
            border: Border.all(color: edge, width: 1.5),
          ),
          child: Text(
            label,
            style: TextStyle(color: selected ? scheme.surface : null),
          ),
        ),
      ),
    );
  }
}

/// One upcoming day of a repeat: outlined while it's on, struck through and
/// faded once taken off.
class _DateToggle extends StatelessWidget {
  final String label;
  final bool on;
  final VoidCallback onTap;

  const _DateToggle({
    required this.label,
    required this.on,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Semantics(
      button: true,
      toggled: on,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(16),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(16),
            border: Border.all(
              color: on ? Diary.edge(context) : Diary.rule(context),
              width: 1.5,
            ),
          ),
          child: Text(
            label,
            style: TextStyle(
              color: on ? null : theme.disabledColor,
              decoration: on ? null : TextDecoration.lineThrough,
            ),
          ),
        ),
      ),
    );
  }
}

/// One end of a repeat's period: a small outlined button with the date.
class _PeriodButton extends StatelessWidget {
  final String label;
  final String tooltip;
  final VoidCallback onPressed;

  const _PeriodButton({
    required this.label,
    required this.tooltip,
    required this.onPressed,
  });

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: tooltip,
      child: OutlinedButton(
        onPressed: onPressed,
        style: OutlinedButton.styleFrom(
          visualDensity: VisualDensity.compact,
          padding: const EdgeInsets.symmetric(horizontal: 12),
        ),
        child: Text(label),
      ),
    );
  }
}
