import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show HardwareKeyboard;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/legacy.dart';
import 'package:intl/intl.dart';

import '../models/todo_item.dart';
import '../providers/providers.dart';
import '../theme/app_theme.dart';
import 'add_todo_sheet.dart' show PeriodButton, dayLabel;
import 'paper.dart';

/// The todos picked out to move together: by dragging a box over them with
/// the mouse, or by long-pressing (then tapping) rows.
final selectedTodoIdsProvider = StateProvider<Set<String>>((ref) => const {});

/// Moves [todos] onto [day] and clears the selection. A repeating todo
/// follows its own days, so it stays put; the snack bar says how many did.
Future<void> moveTodosToDay(
  BuildContext context,
  WidgetRef ref,
  Iterable<TodoItem> todos,
  DateTime day,
) async {
  // The calendar hands over UTC midnights; the day is what matters.
  day = DateTime(day.year, day.month, day.day);
  final movable = [
    for (final t in todos)
      if (!t.isRepeating) t.id,
  ];
  final kept = todos.length - movable.length;
  ref.read(selectedTodoIdsProvider.notifier).state = const {};
  final messenger = ScaffoldMessenger.maybeOf(context);
  if (movable.isNotEmpty) {
    await ref.read(firestoreServiceProvider)?.moveTodosToDay(movable, day);
  }
  messenger?.showSnackBar(
    SnackBar(
      content: Text(
        [
          if (movable.isNotEmpty)
            '${movable.length}개를 ${DateFormat('M월 d일').format(day)}로 옮겼어요',
          if (kept > 0) '반복하는 할 일 $kept개는 그대로 뒀어요',
        ].join(' · '),
      ),
    ),
  );
}

/// Checks [todo] off on its day (or takes the check off). When a repeating
/// one has other days left unchecked (see [openDaysBesides]), a snack bar
/// offers to check those off too - all, or from one day to another - and
/// then to take that back.
void checkTodo(
  BuildContext context,
  WidgetRef ref,
  TodoItem todo,
  bool isDone,
) {
  final service = ref.read(firestoreServiceProvider);
  if (service == null) return;
  // Not awaited: offline, a write only finishes once it reaches the server.
  service.setDone(todo, isDone);
  if (!todo.isRepeating) return;
  final messenger = ScaffoldMessenger.maybeOf(context);
  // The row may be gone by the time the offer is taken up.
  final navigator = Navigator.of(context);
  // An offer from an earlier check may no longer be true.
  messenger?.clearSnackBars();
  final days = isDone
      ? openDaysBesides(todo, DateTime.now())
      : const <String>[];
  if (days.isEmpty) return;
  messenger?.showSnackBar(
    SnackBar(
      persist: false,
      duration: const Duration(seconds: 6),
      content: Text('체크 안 한 날이 ${days.length}일 더 있어요'),
      action: SnackBarAction(
        label: '한번에 체크',
        onPressed: () async {
          final picked = days.length == 1
              ? days
              : await _pickDaysToCheck(navigator.context, days);
          if (picked == null) return;
          service.setDaysDone(todo.id, picked, true);
          if (!messenger.mounted) return;
          messenger.showSnackBar(
            SnackBar(
              persist: false,
              duration: const Duration(seconds: 6),
              content: Text('${picked.length}일을 더 체크했어요'),
              action: SnackBarAction(
                label: '되돌리기',
                onPressed: () => service.setDaysDone(todo.id, picked, false),
              ),
            ),
          );
        },
      ),
    ),
  );
}

/// Asks from which day to which to check off, starting with all of [days]
/// (day keys, in order). Resolves to the ones in between, or null.
Future<List<String>?> _pickDaysToCheck(
  BuildContext context,
  List<String> days,
) {
  final first = DateTime.parse(days.first);
  final last = DateTime.parse(days.last);
  var from = first;
  var to = last;
  return showDialog<List<String>>(
    context: context,
    builder: (context) => StatefulBuilder(
      builder: (context, setState) {
        final picked = [
          for (final key in days)
            if (DateTime.parse(key) case final d
                when !d.isBefore(from) && !d.isAfter(to))
              key,
        ];
        return AlertDialog(
          title: const Text('어느 날을 체크할까요?'),
          content: Wrap(
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 6,
            children: [
              PeriodButton(
                label: dayLabel(from),
                tooltip: '시작하는 날',
                onPressed: () async {
                  final d = await showDatePicker(
                    context: context,
                    initialDate: from,
                    firstDate: first,
                    lastDate: to,
                  );
                  if (d != null && context.mounted) setState(() => from = d);
                },
              ),
              const Text('~'),
              PeriodButton(
                label: dayLabel(to),
                tooltip: '끝나는 날',
                onPressed: () async {
                  final d = await showDatePicker(
                    context: context,
                    initialDate: to,
                    firstDate: from,
                    lastDate: last,
                  );
                  if (d != null && context.mounted) setState(() => to = d);
                },
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(context).pop(),
              child: const Text('취소'),
            ),
            FilledButton(
              onPressed: picked.isEmpty
                  ? null
                  : () => Navigator.of(context).pop(picked),
              child: Text('${picked.length}일 체크'),
            ),
          ],
        );
      },
    ),
  );
}

/// Deletes [todos] after asking once, and clears the selection. Of a
/// repeating todo only the day shown goes; the dialog says so.
Future<void> deleteTodosAsking(
  BuildContext context,
  WidgetRef ref,
  List<TodoItem> todos,
) async {
  final repeats = [
    for (final t in todos)
      if (t.isRepeating) t,
  ];
  final messenger = ScaffoldMessenger.maybeOf(context);
  final ok = await showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      content: Text(
        [
          '할 일 ${todos.length}개를 삭제할까요?',
          if (repeats.isNotEmpty) '반복하는 할 일 ${repeats.length}개는 이 날만 삭제돼요.',
        ].join('\n'),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(false),
          child: const Text('취소'),
        ),
        FilledButton(
          onPressed: () => Navigator.of(context).pop(true),
          child: const Text('삭제'),
        ),
      ],
    ),
  );
  if (ok != true || !context.mounted) return;
  ref.read(selectedTodoIdsProvider.notifier).state = const {};
  final service = ref.read(firestoreServiceProvider);
  if (service == null) return;
  await Future.wait([
    service.deleteTodos([
      for (final t in todos)
        if (!t.isRepeating) t.id,
    ]),
    for (final t in repeats) service.skipRepeatOn(t.id, t.dueDate!),
  ]);
  messenger?.showSnackBar(SnackBar(content: Text('${todos.length}개를 삭제했어요')));
}

/// The todos in [ids], as they are now. A repeating one is listed once for
/// each of its days, so only the shown day's copy counts.
List<TodoItem> selectedTodos(WidgetRef ref, Set<String> ids) {
  final day = ref.read(selectedDateProvider);
  return [
    for (final t in ref.read(todosProvider).value ?? const <TodoItem>[])
      if (ids.contains(t.id) &&
          (!t.isRepeating || DateUtils.isSameDay(t.dueDate, day)))
        t,
  ];
}

/// Drag a box with the mouse, starting anywhere outside a row, and every
/// row it touches is selected. A click on the empty space clears it.
/// Ctrl/Shift adds to what's already selected.
class MarqueeSelect extends ConsumerStatefulWidget {
  final Widget child;

  const MarqueeSelect({super.key, required this.child});

  @override
  ConsumerState<MarqueeSelect> createState() => _MarqueeSelectState();
}

class _MarqueeSelectState extends ConsumerState<MarqueeSelect> {
  static const _slop = 6.0;
  final _items = <String, BuildContext>{};
  Offset? _start;
  Rect? _box;
  Set<String> _base = const {};

  void _register(String id, BuildContext context) => _items[id] = context;
  void _unregister(String id, BuildContext context) {
    if (_items[id] == context) _items.remove(id);
  }

  Rect? _rectOf(BuildContext context) {
    final box = context.findRenderObject();
    if (box is! RenderBox || !box.attached || !box.hasSize) return null;
    return box.localToGlobal(Offset.zero) & box.size;
  }

  bool _onARow(Offset global) =>
      _items.values.any((c) => _rectOf(c)?.contains(global) ?? false);

  void _down(PointerDownEvent e) {
    if (e.kind != PointerDeviceKind.mouse || e.buttons != kPrimaryButton) {
      return;
    }
    if (_onARow(e.position)) return;
    final keys = HardwareKeyboard.instance;
    _base = keys.isControlPressed || keys.isShiftPressed
        ? ref.read(selectedTodoIdsProvider)
        : const {};
    _start = e.position;
  }

  void _move(PointerMoveEvent e) {
    final start = _start;
    if (start == null) return;
    if (_box == null && (e.position - start).distance < _slop) return;
    // A todo's own drag (its handle) won the gesture.
    if (ref.read(draggingTodoIdProvider) != null) {
      _start = null;
      return;
    }
    final box = Rect.fromPoints(start, e.position);
    final hit = {
      for (final MapEntry(:key, :value) in _items.entries)
        if (_rectOf(value)?.overlaps(box) ?? false) key,
    };
    ref.read(selectedTodoIdsProvider.notifier).state = {..._base, ...hit};
    setState(() => _box = box);
  }

  void _up(PointerEvent e) {
    if (_start != null && _box == null && e is PointerUpEvent) {
      // A plain click on the empty space: let go of the selection.
      ref.read(selectedTodoIdsProvider.notifier).state = const {};
    }
    _start = null;
    if (_box != null) setState(() => _box = null);
  }

  @override
  Widget build(BuildContext context) {
    final box = _box;
    final me = context.findRenderObject();
    Rect? local;
    if (box != null && me is RenderBox && me.attached) {
      local = Rect.fromPoints(
        me.globalToLocal(box.topLeft),
        me.globalToLocal(box.bottomRight),
      );
    }
    return _MarqueeScope(
      state: this,
      child: Listener(
        behavior: HitTestBehavior.translucent,
        onPointerDown: _down,
        onPointerMove: _move,
        onPointerUp: _up,
        onPointerCancel: _up,
        child: Stack(
          children: [
            widget.child,
            if (local != null)
              Positioned.fromRect(
                rect: local,
                child: IgnorePointer(
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      color: kAccentBlue.withValues(alpha: 0.12),
                      border: Border.all(color: kAccentBlue, width: 1.5),
                      borderRadius: BorderRadius.circular(4),
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _MarqueeScope extends InheritedWidget {
  final _MarqueeSelectState state;

  const _MarqueeScope({required this.state, required super.child});

  @override
  bool updateShouldNotify(_MarqueeScope old) => false;
}

/// A row the box can select, by [id].
class MarqueeItem extends StatefulWidget {
  final String id;
  final Widget child;

  const MarqueeItem({super.key, required this.id, required this.child});

  @override
  State<MarqueeItem> createState() => _MarqueeItemState();
}

class _MarqueeItemState extends State<MarqueeItem> {
  _MarqueeSelectState? _scope;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _scope?._unregister(widget.id, context);
    _scope = context.getInheritedWidgetOfExactType<_MarqueeScope>()?.state;
    _scope?._register(widget.id, context);
  }

  @override
  void didUpdateWidget(MarqueeItem old) {
    super.didUpdateWidget(old);
    if (old.id != widget.id) {
      _scope?._unregister(old.id, context);
      _scope?._register(widget.id, context);
    }
  }

  @override
  void dispose() {
    _scope?._unregister(widget.id, context);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

/// Shown while todos are selected: move them all to another day, park them
/// in 보관함, delete them, or let go.
class TodoSelectionBar extends ConsumerWidget {
  /// The day the list shows, for "다음 날로".
  final DateTime? day;

  const TodoSelectionBar({super.key, required this.day});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final ids = ref.watch(selectedTodoIdsProvider);
    if (ids.isEmpty) return const SizedBox.shrink();
    final day = this.day ?? DateTime.now();
    return Padding(
      // Clear of the phone's own bottom bar, at the foot of a sheet.
      padding:
          const EdgeInsets.fromLTRB(16, 8, 16, 16) +
          EdgeInsets.only(bottom: MediaQuery.paddingOf(context).bottom),
      child: Paper(
        small: true,
        padding: const EdgeInsets.fromLTRB(16, 6, 6, 6),
        child: Wrap(
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: 4,
          children: [
            Padding(
              padding: const EdgeInsets.only(right: 8),
              child: Highlighted(
                color: Diary.highlight(context, kAccentBlue, 1.3),
                child: Text('${ids.length}개 선택'),
              ),
            ),
            TextButton.icon(
              icon: const Icon(Icons.redo, size: 18),
              label: const Text('다음 날로'),
              onPressed: () => moveTodosToDay(
                context,
                ref,
                selectedTodos(ref, ids),
                DateTime(day.year, day.month, day.day + 1),
              ),
            ),
            TextButton.icon(
              icon: const Icon(Icons.calendar_today_outlined, size: 18),
              label: const Text('날짜 골라 옮기기'),
              onPressed: () async {
                final picked = await showDatePicker(
                  context: context,
                  initialDate: day,
                  firstDate: DateTime(2020),
                  lastDate: DateTime(2035, 12, 31),
                );
                if (picked == null || !context.mounted) return;
                await moveTodosToDay(
                  context,
                  ref,
                  selectedTodos(ref, ids),
                  picked,
                );
              },
            ),
            TextButton.icon(
              icon: const Icon(Icons.inventory_2_outlined, size: 18),
              label: const Text('보관함으로'),
              onPressed: () async {
                final todos = selectedTodos(ref, ids);
                final movable = [
                  for (final t in todos)
                    if (!t.isRepeating) t.id,
                ];
                ref.read(selectedTodoIdsProvider.notifier).state = const {};
                if (movable.isEmpty) return;
                await ref.read(firestoreServiceProvider)?.archiveTodos(movable);
              },
            ),
            TextButton.icon(
              icon: const Icon(Icons.delete_outline, size: 18),
              label: const Text('삭제'),
              style: TextButton.styleFrom(
                foregroundColor: Theme.of(context).colorScheme.error,
                iconColor: Theme.of(context).colorScheme.error,
              ),
              onPressed: () =>
                  deleteTodosAsking(context, ref, selectedTodos(ref, ids)),
            ),
            IconButton(
              icon: const Icon(Icons.close),
              tooltip: '선택 해제',
              onPressed: () =>
                  ref.read(selectedTodoIdsProvider.notifier).state = const {},
            ),
          ],
        ),
      ),
    );
  }
}
