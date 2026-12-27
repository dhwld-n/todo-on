import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:uuid/uuid.dart';

import '../models/ledger_entry.dart';
import '../providers/providers.dart';
import '../theme/app_theme.dart';
import '../utils/close_own_route.dart';
import 'calendar_sidebar.dart' show showYearMonthPicker;
import 'paper.dart';

// Same range as the calendar.
final _firstDay = DateTime(2020);
final _lastDay = DateTime(2035, 12, 31);

/// The 가계부 tab: the calendar's month as income, spending and what's left,
/// where the money went, and every line written that month by day. Only its
/// owner ever sees it.
class LedgerPane extends ConsumerStatefulWidget {
  const LedgerPane({super.key});

  @override
  ConsumerState<LedgerPane> createState() => _LedgerPaneState();
}

class _LedgerPaneState extends ConsumerState<LedgerPane> {
  final _pickedHeading = GlobalKey();
  var _goToPicked = false;

  /// Brings the picked day's lines up, once they're laid out.
  void _scrollToPicked() => WidgetsBinding.instance.addPostFrameCallback((_) {
    final heading = _pickedHeading.currentContext;
    if (heading == null || !heading.mounted) return;
    Scrollable.ensureVisible(
      heading,
      duration: const Duration(milliseconds: 200),
    );
  });

  @override
  Widget build(BuildContext context) {
    final focused = ref.watch(focusedMonthProvider);
    final month = DateTime(focused.year, focused.month);
    bool inMonth(DateTime d) => d.year == month.year && d.month == month.month;
    void go(int months) => ref.read(focusedMonthProvider.notifier).state =
        DateTime(month.year, month.month + months);

    final selected = ref.watch(selectedDateProvider);
    final picked = selected != null && inMonth(selected) ? selected : null;
    // A day tapped on the calendar: its lines may be far down the month, or
    // in a month that has yet to load.
    ref.listen(selectedDateProvider, (_, _) => _goToPicked = true);

    // A new line goes on the picked day, as long as its month is showing.
    final now = DateTime.now();
    final newDay = picked ?? (inMonth(now) ? now : month);

    return Material(
      type: MaterialType.transparency,
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(
                  child: Row(
                    children: [
                      PaperIconButton(
                        icon: Icons.chevron_left,
                        tooltip: '이전 달',
                        size: 32,
                        onPressed: month.isAfter(_firstDay)
                            ? () => go(-1)
                            : null,
                      ),
                      const SizedBox(width: 10),
                      Flexible(
                        child: InkWell(
                          borderRadius: BorderRadius.circular(8),
                          onTap: () => showYearMonthPicker(context, ref, month),
                          child: FittedBox(
                            fit: BoxFit.scaleDown,
                            child: Text(
                              DateFormat.yMMMM('ko_KR').format(month),
                              style: const TextStyle(
                                fontFamily: 'GriunCocochoitoon',
                                fontSize: 20,
                              ),
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(width: 10),
                      PaperIconButton(
                        icon: Icons.chevron_right,
                        tooltip: '다음 달',
                        size: 32,
                        onPressed:
                            DateTime(
                              month.year,
                              month.month + 1,
                            ).isBefore(_lastDay)
                            ? () => go(1)
                            : null,
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 10),
                FilledButton.icon(
                  onPressed: () => showLedgerSheet(context, day: newDay),
                  icon: const Icon(Icons.add, size: 18),
                  label: const Text('적기'),
                ),
              ],
            ),
            const SizedBox(height: 20),
            Expanded(
              child: ref
                  .watch(ledgerMonthProvider(monthKeyFor(month)))
                  .when(
                    data: (entries) {
                      if (_goToPicked) {
                        _goToPicked = false;
                        _scrollToPicked();
                      }
                      final summary = _MonthSummary(entries: entries);
                      final days = _DayList(
                        entries: entries,
                        picked: picked,
                        pickedHeading: _pickedHeading,
                      );
                      return LayoutBuilder(
                        builder: (context, constraints) =>
                            constraints.maxWidth < 640
                            ? SingleChildScrollView(
                                child: Column(
                                  crossAxisAlignment:
                                      CrossAxisAlignment.stretch,
                                  children: [
                                    summary,
                                    const SizedBox(height: 28),
                                    days,
                                  ],
                                ),
                              )
                            : Row(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Expanded(
                                    flex: 3,
                                    child: SingleChildScrollView(child: days),
                                  ),
                                  const SizedBox(width: 32),
                                  Expanded(
                                    flex: 2,
                                    child: SingleChildScrollView(
                                      child: summary,
                                    ),
                                  ),
                                ],
                              ),
                      );
                    },
                    loading: () =>
                        const Center(child: CircularProgressIndicator()),
                    error: (e, _) => Center(child: Text('오류: $e')),
                  ),
            ),
          ],
        ),
      ),
    );
  }
}

/// The month in three numbers, then where it went: one bar per category,
/// biggest first. Purple is money out and blue is money in, here and in the
/// lines below.
class _MonthSummary extends StatelessWidget {
  final List<LedgerEntry> entries;

  const _MonthSummary({required this.entries});

  @override
  Widget build(BuildContext context) {
    final sum = sumLedger(entries);
    final muted = Diary.muted(context);
    // A step lighter on the dark page, where the pen's own purple sinks in.
    final bar = Theme.of(context).brightness == Brightness.dark
        ? const Color(0xFF8B7CFF)
        : kAccentPurple;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          spacing: 10,
          children: [
            for (final (label, won, pen) in [
              ('수입', sum.income, Diary.highlight(context, kAccentBlue)),
              ('지출', sum.expense, Diary.highlight(context, kAccentPurple)),
              ('남은 돈', sum.income - sum.expense, Diary.marker(context)),
            ])
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(label, style: TextStyle(fontSize: 13, color: muted)),
                    const SizedBox(height: 2),
                    FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Highlighted(
                        color: pen,
                        child: Text(
                          '${formatWon(won)}원',
                          style: const TextStyle(fontSize: 16),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
          ],
        ),
        if (sum.byCategory.isNotEmpty) ...[
          const SizedBox(height: 24),
          Text('분류별 지출', style: TextStyle(fontSize: 13, color: muted)),
          const SizedBox(height: 4),
          Table(
            columnWidths: const {
              0: IntrinsicColumnWidth(),
              1: FlexColumnWidth(),
              2: IntrinsicColumnWidth(),
            },
            defaultVerticalAlignment: TableCellVerticalAlignment.middle,
            children: [
              for (final (category, won) in sum.byCategory)
                TableRow(
                  children: [
                    Padding(
                      padding: const EdgeInsets.fromLTRB(0, 5, 10, 5),
                      child: Row(
                        children: [
                          Icon(
                            kExpenseCategories[category] ?? Icons.more_horiz,
                            size: 16,
                            color: muted,
                          ),
                          const SizedBox(width: 6),
                          Text(category),
                        ],
                      ),
                    ),
                    FractionallySizedBox(
                      alignment: Alignment.centerLeft,
                      // The smallest still shows as a sliver.
                      widthFactor: (won / sum.byCategory.first.$2).clamp(
                        0.015,
                        1.0,
                      ),
                      child: Container(
                        height: 12,
                        decoration: BoxDecoration(
                          color: bar,
                          borderRadius: const BorderRadius.horizontal(
                            right: Radius.circular(4),
                          ),
                        ),
                      ),
                    ),
                    Padding(
                      padding: const EdgeInsets.only(left: 10),
                      child: Text(
                        '${formatWon(won)}원',
                        textAlign: TextAlign.right,
                      ),
                    ),
                  ],
                ),
            ],
          ),
        ],
      ],
    );
  }
}

/// The month's lines under a heading per day, latest day first. The picked
/// day always has its heading, written on or not.
// ponytail: lays out the whole month at once so the picked day can be
// scrolled to; a lazy list if months run to many hundreds of lines.
class _DayList extends StatelessWidget {
  final List<LedgerEntry> entries;
  final DateTime? picked;
  final Key pickedHeading;

  const _DayList({
    required this.entries,
    required this.picked,
    required this.pickedHeading,
  });

  @override
  Widget build(BuildContext context) {
    final byDay = ledgerByDay(entries);
    final pickedKey = picked == null ? null : dateKeyFor(picked!);
    final days = {...byDay.keys, ?pickedKey}.toList()
      ..sort((a, b) => b.compareTo(a));
    final muted = Diary.muted(context);
    Widget none(String text) => Padding(
      padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 2),
      child: Text(text, style: TextStyle(color: muted)),
    );

    if (days.isEmpty) return none('이 달은 아직 적은 게 없어요');
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final day in days) ...[
          _DayHeading(
            key: day == pickedKey ? pickedHeading : null,
            day: DateTime.parse(day),
            picked: day == pickedKey,
            spent: sumLedger(byDay[day] ?? const []).expense,
          ),
          for (final entry in byDay[day] ?? const <LedgerEntry>[])
            _EntryRow(entry: entry),
          if (!byDay.containsKey(day)) none('이 날은 아직 적은 게 없어요'),
          const SizedBox(height: 20),
        ],
      ],
    );
  }
}

class _DayHeading extends StatelessWidget {
  final DateTime day;
  final bool picked;
  final int spent;

  const _DayHeading({
    super.key,
    required this.day,
    required this.picked,
    required this.spent,
  });

  @override
  Widget build(BuildContext context) {
    final date = Text(
      DateFormat('M월 d일 (E)', 'ko_KR').format(day),
      style: const TextStyle(
        fontFamily: 'OwnglyphParkDaHyun',
        fontWeight: FontWeight.w700,
        fontSize: 16,
      ),
    );
    return Container(
      padding: const EdgeInsets.fromLTRB(2, 0, 2, 6),
      decoration: BoxDecoration(
        border: Border(
          bottom: BorderSide(color: Diary.edge(context), width: 1.5),
        ),
      ),
      child: Row(
        children: [
          Expanded(
            child: Align(
              alignment: Alignment.centerLeft,
              child: picked
                  ? Highlighted(color: Diary.marker(context), child: date)
                  : date,
            ),
          ),
          if (spent > 0)
            Text(
              '-${formatWon(spent)}원',
              style: TextStyle(color: Diary.muted(context)),
            ),
        ],
      ),
    );
  }
}

/// One line in the account book; tapped, it opens to be changed.
class _EntryRow extends StatelessWidget {
  final LedgerEntry entry;

  const _EntryRow({required this.entry});

  @override
  Widget build(BuildContext context) {
    final muted = Diary.muted(context);
    final memo = entry.memo;
    final amount = Text(
      '${entry.isIncome ? '+' : '-'}${formatWon(entry.amount)}원',
      style: const TextStyle(fontSize: 15),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        InkWell(
          onTap: () => showLedgerSheet(
            context,
            day: DateTime.parse(entry.dateKey),
            existing: entry,
          ),
          borderRadius: BorderRadius.circular(8),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 2),
            child: Row(
              children: [
                Icon(entry.icon, size: 18, color: muted),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        memo ?? entry.category,
                        style: const TextStyle(fontSize: 15),
                      ),
                      if (memo != null)
                        Text(
                          entry.category,
                          style: TextStyle(fontSize: 12, color: muted),
                        ),
                    ],
                  ),
                ),
                const SizedBox(width: 10),
                entry.isIncome
                    ? Highlighted(
                        color: Diary.highlight(context, kAccentBlue),
                        child: amount,
                      )
                    : amount,
              ],
            ),
          ),
        ),
        const DashedRule(),
      ],
    );
  }
}

/// Writes a new line on [day], or opens [existing] to change or delete it.
Future<void> showLedgerSheet(
  BuildContext context, {
  required DateTime day,
  LedgerEntry? existing,
}) {
  return showModalBottomSheet(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (context) => Theme(
      data: Diary.ruledFields(context),
      child: Padding(
        padding: EdgeInsets.only(
          bottom: MediaQuery.viewInsetsOf(context).bottom,
        ),
        // Clear of the back and home buttons, on phones that show them.
        child: SafeArea(
          child: LedgerSheet(day: day, existing: existing),
        ),
      ),
    ),
  );
}

class LedgerSheet extends ConsumerStatefulWidget {
  final DateTime day;
  final LedgerEntry? existing;

  const LedgerSheet({super.key, required this.day, this.existing});

  @override
  ConsumerState<LedgerSheet> createState() => _LedgerSheetState();
}

class _LedgerSheetState extends ConsumerState<LedgerSheet> {
  late final _amount = TextEditingController(
    text: widget.existing?.amount.toString(),
  );
  late final _memo = TextEditingController(text: widget.existing?.memo);
  late var _isIncome = widget.existing?.isIncome ?? false;
  late var _category = widget.existing?.category ?? kOtherCategory;
  late var _day = widget.day;

  /// One sheet, one line: pressed again after a write that failed on the way
  /// back, it goes over that line instead of adding a copy.
  late final _id = widget.existing?.id ?? const Uuid().v4();
  var _saving = false;
  var _failed = false;

  @override
  void dispose() {
    _amount.dispose();
    _memo.dispose();
    super.dispose();
  }

  /// One press, one write: it takes a moment to reach the server, and
  /// presses in the meantime must not add copies. Closes once it's through;
  /// if it isn't, what was typed stays.
  Future<void> _write(Future<void> Function() write) async {
    if (_saving) return;
    setState(() {
      _saving = true;
      _failed = false;
    });
    try {
      await write();
      // Only this sheet: already closed by hand, the pop would take the whole
      // screen under it.
      if (mounted) closeOwnRoute(context);
    } catch (_) {
      if (mounted) setState(() => _failed = true);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _save() async {
    final won = parseWon(_amount.text);
    final service = ref.read(firestoreServiceProvider);
    if (won == null || service == null) return;
    final memo = _memo.text.trim();
    await _write(
      () => service.saveLedgerEntry(
        LedgerEntry(
          id: _id,
          dateKey: dateKeyFor(_day),
          amount: won,
          isIncome: _isIncome,
          category: _category,
          memo: memo.isEmpty ? null : memo,
          createdAt: widget.existing?.createdAt ?? DateTime.now(),
        ),
      ),
    );
  }

  Future<void> _delete() async {
    final service = ref.read(firestoreServiceProvider);
    if (service == null) return;
    await _write(() => service.deleteLedgerEntry(widget.existing!.id));
  }

  Future<void> _pickDay() async {
    final picked = await showDatePicker(
      context: context,
      initialDate: _day,
      firstDate: _firstDay,
      lastDate: _lastDay,
    );
    if (picked != null) setState(() => _day = picked);
  }

  @override
  Widget build(BuildContext context) {
    final won = parseWon(_amount.text);
    final categories = _isIncome ? kIncomeCategories : kExpenseCategories;
    return Padding(
      padding: const EdgeInsets.all(20),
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
                        widget.existing == null ? '가계부 적기' : '가계부 수정',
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
                    onPressed: _saving ? null : _delete,
                  ),
              ],
            ),
            const SizedBox(height: 16),
            SegmentedButton<bool>(
              segments: const [
                ButtonSegment(value: false, label: Text('지출')),
                ButtonSegment(value: true, label: Text('수입')),
              ],
              selected: {_isIncome},
              showSelectedIcon: false,
              onSelectionChanged: (s) => setState(() {
                _isIncome = s.single;
                _category = kOtherCategory;
              }),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _amount,
              autofocus: widget.existing == null,
              keyboardType: TextInputType.number,
              textInputAction: TextInputAction.next,
              style: const TextStyle(fontSize: 20),
              // The commas go underneath, not into the field: rewriting it
              // while a Korean letter is being composed breaks the input on
              // Windows.
              decoration: InputDecoration(
                labelText: '금액',
                suffixText: '원',
                helperText: won == null ? ' ' : '${formatWon(won)}원',
                errorText: won == null && _amount.text.isNotEmpty
                    ? '0보다 큰 숫자만 적어주세요'
                    : null,
              ),
              onChanged: (_) => setState(() {}),
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                for (final category in categories.keys)
                  ChoiceChip(
                    label: Text(category),
                    showCheckmark: false,
                    selected: _category == category,
                    onSelected: (_) => setState(() => _category = category),
                  ),
              ],
            ),
            const SizedBox(height: 8),
            TextField(
              controller: _memo,
              decoration: const InputDecoration(labelText: '메모 (선택)'),
              textInputAction: TextInputAction.done,
              onSubmitted: (_) => _save(),
            ),
            const SizedBox(height: 16),
            OutlinedButton.icon(
              onPressed: _saving ? null : _pickDay,
              icon: const Icon(Icons.calendar_today, size: 18),
              label: Text(DateFormat('yyyy년 M월 d일 (E)', 'ko_KR').format(_day)),
            ),
            if (_failed) ...[
              const SizedBox(height: 12),
              Text(
                '저장하지 못했어요. 다시 눌러주세요.',
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
            ],
            const SizedBox(height: 16),
            FilledButton(
              onPressed: _saving || won == null ? null : _save,
              child: Text(widget.existing == null ? '추가' : '저장'),
            ),
          ],
        ),
      ),
    );
  }
}
