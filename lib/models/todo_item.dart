import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:intl/intl.dart';

String _dayKey(DateTime d) => DateFormat('yyyy-MM-dd').format(d);
DateTime _day(DateTime d) => DateTime(d.year, d.month, d.day);

class TodoItem {
  final String id;
  final String title;
  final String? categoryId;
  final bool isDone;
  final DateTime? dueDate;
  final DateTime createdAt;
  final int order;
  final String? note;
  // Denormalized from the category's own isPrivate flag at write time, so
  // friend-visible queries can filter on the todo directly instead of
  // needing read access to the (possibly private) category document.
  final bool categoryIsPrivate;
  // Hidden from friends on its own, whatever its category. Stored folded
  // into `categoryIsPrivate` too, so the friend query and security rules
  // (and older app versions) need only that one field.
  final bool isPrivate;

  // A repeating todo is one document: it shows up on every matching day from
  // its dueDate on, without anyone writing a todo for that day. Weekdays are
  // DateTime.monday..sunday (1-7); month days are 1-31.
  final List<int> repeatWeekdays;
  final List<int> repeatMonthDays;
  // yyyy-MM-dd keys: the days it was checked off, the days removed one by
  // one, and the last day it shows up (null = keeps going).
  final List<String> doneDates;
  final List<String> skipDates;
  final DateTime? repeatEnd;
  // Set only on one day's copy made by [expandRepeats]: the series' own
  // dueDate, which is what gets written back.
  final DateTime? seriesStart;
  // A quiet notification on the todo's day (each day, for a repeat) at
  // this many minutes after midnight; null = none.
  final int? remindMinutes;
  // When it was checked off, so checked-off todos list in that order. A
  // series keeps one per day in [doneTimes] (yyyy-MM-dd keys), and a day's
  // copy carries that day's here. Null if checked before times were kept.
  // Only ever used for list order: dragging rewrites it (see [placeDone]).
  final DateTime? doneAt;
  final Map<String, DateTime> doneTimes;

  const TodoItem({
    required this.id,
    required this.title,
    required this.categoryId,
    required this.isDone,
    required this.dueDate,
    required this.createdAt,
    required this.order,
    this.note,
    this.categoryIsPrivate = false,
    this.isPrivate = false,
    this.repeatWeekdays = const [],
    this.repeatMonthDays = const [],
    this.doneDates = const [],
    this.skipDates = const [],
    this.repeatEnd,
    this.seriesStart,
    this.remindMinutes,
    this.doneAt,
    this.doneTimes = const {},
  });

  bool get isRepeating =>
      repeatWeekdays.isNotEmpty || repeatMonthDays.isNotEmpty;

  /// Whether the series has a day on [day] (ignoring its start and end).
  bool repeatsOn(DateTime day) =>
      repeatWeekdays.contains(day.weekday) || repeatMonthDays.contains(day.day);

  factory TodoItem.fromFirestore(DocumentSnapshot<Map<String, dynamic>> doc) {
    final data = doc.data()!;
    final dueTimestamp = data['dueDate'] as Timestamp?;
    final createdTimestamp = data['createdAt'] as Timestamp?;
    List<T> list<T>(String key) => [
      for (final v in (data[key] as List?) ?? const [])
        if (v is T) v,
    ];
    return TodoItem(
      id: doc.id,
      title: data['title'] as String,
      categoryId: data['categoryId'] as String?,
      isDone: data['isDone'] as bool? ?? false,
      dueDate: dueTimestamp?.toDate(),
      createdAt: createdTimestamp?.toDate() ?? DateTime.now(),
      order: data['order'] as int? ?? 0,
      note: data['note'] as String?,
      categoryIsPrivate: data['categoryIsPrivate'] as bool? ?? false,
      isPrivate: data['isPrivate'] as bool? ?? false,
      repeatWeekdays: list<int>('repeatWeekdays'),
      repeatMonthDays: list<int>('repeatMonthDays'),
      doneDates: list<String>('doneDates'),
      skipDates: list<String>('skipDates'),
      repeatEnd: (data['repeatEnd'] as Timestamp?)?.toDate(),
      remindMinutes: data['remindMinutes'] as int?,
      doneAt: (data['doneAt'] as Timestamp?)?.toDate(),
      doneTimes: {
        for (final MapEntry(:key, :value)
            in ((data['doneTimes'] as Map?) ?? const {}).entries)
          if (key is String && value is Timestamp) key: value.toDate(),
      },
    );
  }

  Map<String, dynamic> toFirestore() {
    final due = seriesStart ?? dueDate;
    return {
      'title': title,
      'categoryId': categoryId,
      // A series has no single done state; each day's is in doneDates.
      'isDone': isRepeating ? false : isDone,
      'dueDate': due != null ? Timestamp.fromDate(due) : null,
      'createdAt': Timestamp.fromDate(createdAt),
      'order': order,
      'note': note,
      'categoryIsPrivate': categoryIsPrivate || isPrivate,
      'isPrivate': isPrivate,
      'repeatWeekdays': repeatWeekdays,
      'repeatMonthDays': repeatMonthDays,
      'doneDates': doneDates,
      'skipDates': skipDates,
      'repeatEnd': repeatEnd != null ? Timestamp.fromDate(repeatEnd!) : null,
      'remindMinutes': remindMinutes,
      'doneAt': isRepeating || doneAt == null
          ? null
          : Timestamp.fromDate(doneAt!),
      'doneTimes': {
        for (final e in doneTimes.entries) e.key: Timestamp.fromDate(e.value),
      },
    };
  }

  TodoItem copyWith({
    String? title,
    String? categoryId,
    bool clearCategory = false,
    bool? isDone,
    DateTime? dueDate,
    bool clearDueDate = false,
    int? order,
    String? note,
    bool clearNote = false,
    bool? categoryIsPrivate,
    bool? isPrivate,
    List<int>? repeatWeekdays,
    List<int>? repeatMonthDays,
    DateTime? seriesStart,
    bool clearSeriesStart = false,
    DateTime? repeatEnd,
    bool clearRepeatEnd = false,
    int? remindMinutes,
    bool clearRemind = false,
    List<String>? skipDates,
    List<String>? doneDates,
    Map<String, DateTime>? doneTimes,
  }) {
    return TodoItem(
      id: id,
      title: title ?? this.title,
      categoryId: clearCategory ? null : (categoryId ?? this.categoryId),
      isDone: isDone ?? this.isDone,
      dueDate: clearDueDate ? null : (dueDate ?? this.dueDate),
      createdAt: createdAt,
      order: order ?? this.order,
      note: clearNote ? null : (note ?? this.note),
      categoryIsPrivate: categoryIsPrivate ?? this.categoryIsPrivate,
      isPrivate: isPrivate ?? this.isPrivate,
      repeatWeekdays: repeatWeekdays ?? this.repeatWeekdays,
      repeatMonthDays: repeatMonthDays ?? this.repeatMonthDays,
      doneDates: doneDates ?? this.doneDates,
      skipDates: skipDates ?? this.skipDates,
      repeatEnd: clearRepeatEnd ? null : (repeatEnd ?? this.repeatEnd),
      seriesStart: clearSeriesStart ? null : (seriesStart ?? this.seriesStart),
      remindMinutes: clearRemind ? null : (remindMinutes ?? this.remindMinutes),
      doneAt: doneAt,
      doneTimes: doneTimes ?? this.doneTimes,
    );
  }
}

/// The `doneAt` of a checked-off todo that was dragged in among the ones
/// still to do: it stays at its [TodoItem.order] there. Checking it off
/// again writes a real time, which ends that.
final heldDoneAt = DateTime.fromMillisecondsSinceEpoch(0);

/// List order within a category: what's still to do on top, in the order
/// it was dragged into; checked-off ones below, in the order they were
/// checked (ones checked before times were kept first, as dragged) -
/// unless dragging put them elsewhere (see [placeDone]).
int compareTodosForList(TodoItem a, TodoItem b) {
  bool below(TodoItem t) =>
      t.isDone && !(t.doneAt?.isAtSameMomentAs(heldDoneAt) ?? false);
  if (below(a) != below(b)) return below(a) ? 1 : -1;
  if (below(a)) {
    final byCheck = (a.doneAt?.microsecondsSinceEpoch ?? 0).compareTo(
      b.doneAt?.microsecondsSinceEpoch ?? 0,
    );
    if (byCheck != 0) return byCheck;
  }
  return a.order.compareTo(b.order);
}

/// The `doneAt`s to write, by id, for [list] to stay in the order it was
/// dragged into once each todo's `order` is its index: checked-off todos
/// above one still to do are held there, and the ones below them all get
/// times that rise down the list. Ones that already fit are left out.
Map<String, DateTime> placeDone(List<TodoItem> list) {
  final lastOpen = list.lastIndexWhere((t) => !t.isDone);
  final out = <String, DateTime>{};
  var previous = heldDoneAt;
  for (final (i, t) in list.indexed) {
    if (!t.isDone) continue;
    var at = t.doneAt;
    if (i < lastOpen) {
      at = heldDoneAt;
    } else {
      if (at == null || !at.isAfter(previous)) {
        at = previous.add(const Duration(milliseconds: 1));
      }
      previous = at;
    }
    if (at != t.doneAt) out[t.id] = at;
  }
  return out;
}

/// Every day from [start] (through [end], if given) that falls on one of
/// [weekdays] or [monthDays], days skipped one by one included. Without an
/// [end] it never runs out, so take what you need.
Iterable<DateTime> repeatDays({
  required DateTime start,
  required List<int> weekdays,
  required List<int> monthDays,
  DateTime? end,
}) sync* {
  if (weekdays.isEmpty && monthDays.isEmpty) return;
  // Calendar days, not 24h steps, so DST shifts can't skip or repeat one.
  for (
    var d = _day(start);
    end == null || !d.isAfter(end);
    d = DateTime(d.year, d.month, d.day + 1)
  ) {
    if (weekdays.contains(d.weekday) || monthDays.contains(d.day)) yield d;
  }
}

/// The day keys, through [today], that a repeating todo still has unchecked
/// besides the day [todo] itself is on.
List<String> openDaysBesides(TodoItem todo, DateTime today) {
  final own = _dayKey(todo.dueDate!);
  final end = todo.repeatEnd;
  return [
    for (final key in repeatDays(
      start: todo.seriesStart ?? todo.dueDate!,
      weekdays: todo.repeatWeekdays,
      monthDays: todo.repeatMonthDays,
      end: end != null && end.isBefore(today) ? end : _day(today),
    ).map(_dayKey))
      if (key != own &&
          !todo.doneDates.contains(key) &&
          !todo.skipDates.contains(key))
        key,
  ];
}

/// [todos] with every repeating one replaced by a copy for each day it
/// shows up on, so date filters, calendars and stats treat those copies
/// like ordinary todos. Copies keep the series' id.
// ponytail: expands up to a year past today; a calendar paged further ahead
// shows no repeats there. Widen [until] if anyone plans that far.
List<TodoItem> expandRepeats(List<TodoItem> todos, {DateTime? until}) {
  final today = _day(DateTime.now());
  final last = _day(until ?? today.add(const Duration(days: 366)));
  final out = <TodoItem>[];
  for (final t in todos) {
    final start = t.dueDate;
    if (!t.isRepeating || start == null) {
      out.add(t);
      continue;
    }
    final end = t.repeatEnd != null && t.repeatEnd!.isBefore(last)
        ? _day(t.repeatEnd!)
        : last;
    for (final d in repeatDays(
      start: start,
      weekdays: t.repeatWeekdays,
      monthDays: t.repeatMonthDays,
      end: end,
    )) {
      final key = _dayKey(d);
      if (t.skipDates.contains(key)) continue;
      out.add(
        TodoItem(
          id: t.id,
          title: t.title,
          categoryId: t.categoryId,
          isDone: t.doneDates.contains(key),
          dueDate: d,
          createdAt: t.createdAt,
          order: t.order,
          note: t.note,
          categoryIsPrivate: t.categoryIsPrivate,
          isPrivate: t.isPrivate,
          repeatWeekdays: t.repeatWeekdays,
          repeatMonthDays: t.repeatMonthDays,
          doneDates: t.doneDates,
          skipDates: t.skipDates,
          repeatEnd: t.repeatEnd,
          seriesStart: start,
          remindMinutes: t.remindMinutes,
          doneAt: t.doneTimes[key],
          doneTimes: t.doneTimes,
        ),
      );
    }
  }
  return out;
}
