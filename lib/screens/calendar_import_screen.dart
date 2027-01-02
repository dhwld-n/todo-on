import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/category.dart';
import '../models/todo_item.dart';
import '../providers/providers.dart';
import '../services/calendar_import.dart';
import '../widgets/add_todo_sheet.dart' show PeriodButton, dayLabel;

/// 캘린더에서 가져오기: the phone's events of a period, already sorted into
/// categories, to be looked over and brought in as todos.
class CalendarImportScreen extends ConsumerStatefulWidget {
  const CalendarImportScreen({super.key});

  @override
  ConsumerState<CalendarImportScreen> createState() =>
      _CalendarImportScreenState();
}

enum _Phase { loading, denied, failed, ready }

class _CalendarImportScreenState extends ConsumerState<CalendarImportScreen> {
  final _today = DateUtils.dateOnly(DateTime.now());
  late var _from = DateTime(_today.year, _today.month - 3, _today.day);
  late var _to = DateTime(_today.year, _today.month + 1, _today.day);
  var _phase = _Phase.loading;
  var _calendars = const <PhoneCalendar>[];
  final _calendarsOn = <int>{};
  var _events = const <PhoneEvent>[];
  // By title: events called the same are one row, whenever they are.
  final _off = <String>{};
  final _guesses = <String, String?>{};
  final _chosen = <String, String?>{};
  var _checkPast = true;
  // A calendar can hold what friends weren't meant to see.
  var _private = true;
  var _saving = false;
  // Only the latest load counts when the period changes mid-way.
  var _load = 0;

  @override
  void initState() {
    super.initState();
    _start();
  }

  Future<void> _start() async {
    final load = ++_load;
    setState(() => _phase = _Phase.loading);
    try {
      if (!await askCalendarPermission()) {
        if (mounted) setState(() => _phase = _Phase.denied);
        return;
      }
      final calendars = await readPhoneCalendars();
      final events = await readPhoneEvents(_from, _to);
      final categories = await ref.read(categoriesProvider.future);
      final todos = await ref.read(todosProvider.future);
      if (!mounted || load != _load) return;
      final guesser = CategoryGuesser(categories, todos);
      final names = {for (final c in calendars) c.id: c.name};
      setState(() {
        if (_calendars.isEmpty) {
          _calendarsOn.addAll([
            for (final c in calendars)
              if (c.writable) c.id,
          ]);
        }
        _calendars = calendars;
        _events = events;
        _guesses.clear();
        for (final e in events) {
          _guesses.putIfAbsent(
            e.title,
            () =>
                guesser.guess(e.title, calendar: names[e.calendarId] ?? '')?.id,
          );
        }
        _phase = _Phase.ready;
      });
      _moveTimesToNotes(events, todos);
    } catch (_) {
      if (mounted && load == _load) setState(() => _phase = _Phase.failed);
    }
  }

  /// Todos brought in by 1.7.23 have the time in front of the title; the
  /// ones in this period get it moved to the memo, like new ones.
  Future<void> _moveTimesToNotes(
    List<PhoneEvent> events,
    List<TodoItem> todos,
  ) async {
    final byId = {for (final t in todos) t.id: t};
    final texts = {
      for (final e in events)
        if (byId[e.todoId] case final t? when e.hasTimeInTitle(t))
          t.id: (title: e.title, note: e.todoNote),
    };
    if (texts.isEmpty) return;
    final messenger = ScaffoldMessenger.of(context);
    try {
      await ref.read(firestoreServiceProvider)?.retitleTodos(texts);
      messenger.showSnackBar(
        SnackBar(content: Text('전에 가져온 일정 ${texts.length}개의 시간을 메모로 옮겼어요')),
      );
    } catch (_) {
      // Tried again the next time the screen is opened.
    }
  }

  String? _categoryOf(String title) =>
      _chosen.containsKey(title) ? _chosen[title] : _guesses[title];

  Future<void> _pickDay({required bool start}) async {
    final picked = await showDatePicker(
      context: context,
      initialDate: start ? _from : _to,
      firstDate: start ? DateTime(2000) : _from,
      lastDate: start ? _to : DateTime(_today.year + 3, _today.month),
    );
    if (picked == null || !mounted) return;
    start ? _from = picked : _to = picked;
    _start();
  }

  Future<void> _import(
    List<PhoneEvent> events,
    Map<String, TodoCategory> categories,
  ) async {
    final service = ref.read(firestoreServiceProvider);
    if (service == null || _saving) return;
    setState(() => _saving = true);
    final messenger = ScaffoldMessenger.of(context);
    final navigator = Navigator.of(context);
    final order = DateTime.now().millisecondsSinceEpoch;
    final todos = [
      for (final (i, e) in events.indexed)
        e.toTodo(
          category: categories[_categoryOf(e.title)],
          isPrivate: _private,
          checkPast: _checkPast,
          today: _today,
          order: order + i,
        ),
    ];
    try {
      await service.addTodos(todos);
      if (mounted) navigator.pop();
      messenger.showSnackBar(
        SnackBar(
          persist: false,
          duration: const Duration(seconds: 8),
          content: Text('일정 ${todos.length}개를 가져왔어요'),
          action: SnackBarAction(
            label: '되돌리기',
            onPressed: () => service.deleteTodos([for (final t in todos) t.id]),
          ),
        ),
      );
    } catch (_) {
      messenger.showSnackBar(
        const SnackBar(content: Text('가져오지 못했어요. 다시 눌러주세요')),
      );
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    // Listened to from the start: unheard, a stream stays paused and
    // [_start] would wait for it forever.
    final categories = ref.watch(categoriesProvider).value ?? const [];
    final todos = ref.watch(todosProvider).value ?? const [];
    return Scaffold(
      appBar: AppBar(title: const Text('캘린더에서 가져오기')),
      body: SafeArea(
        child: switch (_phase) {
          _Phase.loading => const Center(child: CircularProgressIndicator()),
          _Phase.denied => _message(
            '캘린더를 보려면 권한이 필요해요.\n폰 설정의 권한에서 캘린더를 허용해 주세요.',
            '설정 열기',
            openCalendarPermissionSettings,
          ),
          _Phase.failed => _message('캘린더를 읽지 못했어요.', null, null),
          _Phase.ready => _ready(context, categories, todos),
        },
      ),
    );
  }

  Widget _message(String text, String? label, VoidCallback? onPressed) =>
      Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(text, textAlign: TextAlign.center),
              const SizedBox(height: 16),
              if (label != null) ...[
                FilledButton(onPressed: onPressed, child: Text(label)),
                const SizedBox(height: 8),
              ],
              TextButton(onPressed: _start, child: const Text('다시 시도')),
            ],
          ),
        ),
      );

  Widget _ready(
    BuildContext context,
    List<TodoCategory> categories,
    List<TodoItem> todos,
  ) {
    final byId = <String, TodoCategory>{for (final c in categories) c.id: c};
    final fresh = newEvents([
      for (final e in _events)
        if (_calendarsOn.contains(e.calendarId)) e,
    ], todos);
    final byTitle = <String, List<PhoneEvent>>{};
    for (final e in fresh) {
      (byTitle[e.title] ??= []).add(e);
    }
    final picked = [
      for (final e in fresh)
        if (!_off.contains(e.title)) e,
    ];
    // What couldn't be sorted comes first: that's what needs a look.
    final sections = [
      for (final c in <TodoCategory?>[null, ...categories])
        (
          c,
          [
            for (final t in byTitle.keys)
              if (byId[_categoryOf(t)]?.id == c?.id) t,
          ],
        ),
    ];
    final small = Theme.of(context).textTheme.bodySmall;
    final rows = <Widget Function()>[
      () => _options(context),
      if (byTitle.isEmpty)
        () => const Padding(
          padding: EdgeInsets.all(32),
          child: Text('이 기간에 새로 가져올 일정이 없어요', textAlign: TextAlign.center),
        ),
      for (final (category, titles) in sections)
        if (titles.isNotEmpty) ...[
          () => Padding(
            padding: const EdgeInsets.fromLTRB(16, 20, 16, 4),
            child: Row(
              children: [
                if (category != null) ...[
                  _Dot(category.colorValue),
                  const SizedBox(width: 8),
                ],
                Flexible(
                  child: Text(
                    category?.name ?? '카테고리를 못 정했어요',
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                ),
                const SizedBox(width: 8),
                Text('${titles.length}', style: small),
              ],
            ),
          ),
          for (final title in titles)
            () => _row(title, byTitle[title]!, categories, category),
        ],
    ];
    return Column(
      children: [
        Expanded(
          child: ListView.builder(
            itemCount: rows.length,
            itemBuilder: (_, i) => rows[i](),
          ),
        ),
        Padding(
          padding: const EdgeInsets.all(16),
          child: SizedBox(
            width: double.infinity,
            child: FilledButton(
              onPressed: picked.isEmpty || _saving
                  ? null
                  : () => _import(picked, byId),
              child: Text(_saving ? '가져오는 중…' : '${picked.length}개 가져오기'),
            ),
          ),
        ),
      ],
    );
  }

  Widget _options(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 16),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Wrap(
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: 6,
          children: [
            PeriodButton(
              label: dayLabel(_from),
              tooltip: '시작하는 날',
              onPressed: () => _pickDay(start: true),
            ),
            const Text('~'),
            PeriodButton(
              label: dayLabel(_to),
              tooltip: '끝나는 날',
              onPressed: () => _pickDay(start: false),
            ),
          ],
        ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 6,
          children: [
            for (final c in _calendars)
              ChoiceChip(
                label: Text(c.name),
                showCheckmark: false,
                selected: _calendarsOn.contains(c.id),
                onSelected: (on) => setState(
                  () => on ? _calendarsOn.add(c.id) : _calendarsOn.remove(c.id),
                ),
              ),
          ],
        ),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          value: _checkPast,
          onChanged: (v) => setState(() => _checkPast = v),
          title: const Text('지난 일정은 체크해서 가져오기'),
        ),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          value: _private,
          onChanged: (v) => setState(() => _private = v),
          title: const Text('나만 보기'),
          subtitle: const Text('끄면 친구에게도 보여요'),
        ),
      ],
    ),
  );

  Widget _row(
    String title,
    List<PhoneEvent> events,
    List<TodoCategory> categories,
    TodoCategory? category,
  ) {
    final first = events.first;
    final more = events.length - 1;
    return CheckboxListTile(
      key: ValueKey(title),
      controlAffinity: ListTileControlAffinity.leading,
      value: !_off.contains(title),
      onChanged: (on) =>
          setState(() => on! ? _off.remove(title) : _off.add(title)),
      title: Text(title),
      subtitle: Text(
        [
          dayLabel(first.firstDay),
          if (first.lastDay.isAfter(first.firstDay))
            '~ ${dayLabel(first.lastDay)}',
          if (more > 0) '외 $more번',
        ].join(' '),
      ),
      secondary: PopupMenuButton<String>(
        tooltip: '카테고리 바꾸기',
        // '' for none: a menu can't tell a null choice from backing out.
        initialValue: category?.id ?? '',
        onSelected: (id) =>
            setState(() => _chosen[title] = id.isEmpty ? null : id),
        itemBuilder: (_) => [
          for (final c in categories)
            PopupMenuItem(
              value: c.id,
              child: Row(
                children: [
                  _Dot(c.colorValue),
                  const SizedBox(width: 8),
                  Flexible(child: Text(c.name)),
                ],
              ),
            ),
          const PopupMenuItem(value: '', child: Text('카테고리 없음')),
        ],
        icon: const Icon(Icons.sell_outlined),
      ),
    );
  }
}

class _Dot extends StatelessWidget {
  final int color;
  const _Dot(this.color);

  @override
  Widget build(BuildContext context) => Container(
    width: 10,
    height: 10,
    decoration: BoxDecoration(color: Color(color), shape: BoxShape.circle),
  );
}
