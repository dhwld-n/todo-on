import 'package:cloud_firestore/cloud_firestore.dart' show Timestamp;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:intl/intl.dart';
import 'package:todo_on/models/todo_item.dart';
import 'package:todo_on/providers/providers.dart';
import 'package:todo_on/services/firestore_service.dart';
import 'package:todo_on/widgets/add_todo_sheet.dart';

TodoItem _series({
  List<int> weekdays = const [],
  List<int> monthDays = const [],
  List<String> done = const [],
  List<String> skip = const [],
  DateTime? end,
}) => TodoItem(
  id: 'gym',
  title: '헬스',
  categoryId: null,
  isDone: false,
  // A Monday, with a time of day like DateTime.now() leaves.
  dueDate: DateTime(2026, 10, 5, 14, 30),
  createdAt: DateTime(2026, 10, 5),
  order: 0,
  repeatWeekdays: weekdays,
  repeatMonthDays: monthDays,
  doneDates: done,
  skipDates: skip,
  repeatEnd: end,
);

List<String> _days(List<TodoItem> todos) => [
  for (final t in todos) dateKeyFor(t.dueDate!),
];

class _FakeService extends Fake implements FirestoreService {
  final added = <TodoItem>[];
  final skipped = <String>[];
  final updated = <TodoItem>[];

  @override
  Future<void> addTodo(TodoItem todo) async => added.add(todo);
  @override
  Future<void> updateTodo(TodoItem todo) async => updated.add(todo);
  @override
  Future<void> skipRepeatOn(String todoId, DateTime day) async =>
      skipped.add('$todoId ${dateKeyFor(day)}');
}

void main() {
  group('expandRepeats', () {
    test('shows a weekly todo on its weekdays only, from its start', () {
      final out = expandRepeats([
        _series(weekdays: [DateTime.tuesday, DateTime.thursday]),
      ], until: DateTime(2026, 10, 18));
      expect(_days(out), [
        '2026-10-06',
        '2026-10-08',
        '2026-10-13',
        '2026-10-15',
      ]);
      expect(out.every((t) => t.id == 'gym'), isTrue);
    });

    test('each day has its own check, skip and end', () {
      final out = expandRepeats([
        _series(
          weekdays: [DateTime.monday, DateTime.wednesday],
          done: ['2026-10-07'],
          skip: ['2026-10-12'],
          end: DateTime(2026, 10, 14),
        ),
      ], until: DateTime(2026, 12, 31));
      expect(_days(out), ['2026-10-05', '2026-10-07', '2026-10-14']);
      expect([for (final t in out) t.isDone], [false, true, false]);
    });

    test('a month day that a month lacks is just skipped', () {
      final out = expandRepeats([
        _series(monthDays: [31]),
      ], until: DateTime(2027, 1, 31));
      expect(_days(out), ['2026-10-31', '2026-12-31', '2027-01-31']);
    });

    test('one-day todos pass through untouched', () {
      final once = _series();
      expect(expandRepeats([once]), [same(once)]);
    });

    test('a day copy writes back the series, not its own day', () {
      final day = expandRepeats([
        _series(weekdays: [DateTime.friday], done: ['2026-10-09']),
      ], until: DateTime(2026, 10, 9)).single;
      expect(day.isDone, isTrue);
      final data = day.copyWith(title: '헬스장').toFirestore();
      expect(
        (data['dueDate'] as Timestamp).toDate(),
        DateTime(2026, 10, 5, 14, 30),
      );
      expect(data['isDone'], isFalse);
      expect(data['doneDates'], ['2026-10-09']);
    });
  });

  Future<_FakeService> pumpSheet(
    WidgetTester tester, {
    TodoItem? existing,
    DateTime? initialDate,
  }) async {
    await initializeDateFormatting('ko_KR');
    tester.view.physicalSize = const Size(800, 1400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final service = _FakeService();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          firestoreServiceProvider.overrideWithValue(service),
          categoriesProvider.overrideWith((ref) => Stream.value(const [])),
        ],
        child: MaterialApp(
          home: Scaffold(
            body: AddEditTodoSheet(
              existing: existing,
              // A Monday.
              initialDate: initialDate ?? DateTime(2026, 10, 5),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    return service;
  }

  testWidgets('adding a todo that repeats on picked weekdays', (tester) async {
    final service = await pumpSheet(tester);
    await tester.enterText(find.byType(TextField).first, '알바');
    await tester.tap(find.text('요일마다'));
    await tester.pump();
    // Starts with its own day (Monday) picked; add Thursday.
    expect(find.textContaining('매주 월요일'), findsOneWidget);
    await tester.tap(find.text('목'));
    await tester.pump();
    // (With the year in front once 2026 is over.)
    expect(find.textContaining('10월 5일부터 매주 월, 목요일에 알아서 떠요'), findsOneWidget);
    await tester.tap(find.text('추가'));
    await tester.pumpAndSettle();

    final todo = service.added.single;
    expect(todo.repeatWeekdays, [DateTime.monday, DateTime.thursday]);
    expect(todo.repeatMonthDays, isEmpty);
  });

  testWidgets('adding a todo that repeats on days of the month', (
    tester,
  ) async {
    final service = await pumpSheet(tester);
    await tester.enterText(find.byType(TextField).first, '월세 내기');
    await tester.tap(find.text('매달 날짜'));
    await tester.pump();
    await tester.tap(find.text('25'));
    await tester.pump();
    await tester.tap(find.text('추가'));
    await tester.pumpAndSettle();

    expect(service.added.single.repeatMonthDays, [5, 25]);
  });

  testWidgets('just for the day stays a plain todo', (tester) async {
    final service = await pumpSheet(tester);
    await tester.enterText(find.byType(TextField).first, '장보기');
    await tester.tap(find.text('추가'));
    await tester.pumpAndSettle();

    expect(service.added.single.isRepeating, isFalse);
  });

  testWidgets('deleting one day of a repeat keeps the rest', (tester) async {
    final day = expandRepeats([
      _series(weekdays: [DateTime.wednesday]),
    ], until: DateTime(2026, 10, 7)).single;
    final service = await pumpSheet(tester, existing: day);
    expect(find.textContaining('10월 5일부터 매주 수요일에 알아서 떠요'), findsOneWidget);

    await tester.tap(find.byTooltip('삭제'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('이 날만 삭제'));
    await tester.pumpAndSettle();

    expect(service.skipped, ['gym 2026-10-07']);
  });

  // Far enough ahead that "today" never passes these days.
  final tuesday2030 = DateTime(2030, 1, 1);

  testWidgets('several days of a repeat go at once, and come back', (
    tester,
  ) async {
    final day = expandRepeats([
      TodoItem(
        id: 'gym',
        title: '헬스',
        categoryId: null,
        isDone: false,
        dueDate: tuesday2030,
        createdAt: tuesday2030,
        order: 0,
        repeatWeekdays: const [DateTime.tuesday, DateTime.thursday],
        skipDates: const ['2030-01-08'],
      ),
    ], until: DateTime(2030, 1, 3)).last;
    final service = await pumpSheet(tester, existing: day);

    Text label(String text) => tester.widget<Text>(find.text(text));
    expect(label('1/1 (화)').style?.decoration, isNull);
    // Taken off earlier with "이 날만 삭제": shown struck through.
    expect(label('1/8 (화)').style?.decoration, TextDecoration.lineThrough);

    await tester.tap(find.text('1/10 (목)'));
    await tester.tap(find.text('1/15 (화)'));
    await tester.tap(find.text('1/8 (화)'));
    await tester.pump();
    expect(label('1/10 (목)').style?.decoration, TextDecoration.lineThrough);
    expect(label('1/8 (화)').style?.decoration, isNull);

    // Ten at a time; more on request.
    expect(find.text('2/5 (화)'), findsNothing);
    await tester.tap(find.text('더 보기'));
    await tester.pump();
    expect(find.text('2/5 (화)'), findsOneWidget);

    await tester.tap(find.text('저장'));
    await tester.pumpAndSettle();
    expect(service.updated.single.skipDates, ['2030-01-10', '2030-01-15']);
  });

  testWidgets('several past days of a repeat are checked off at once', (
    tester,
  ) async {
    final now = DateTime.now();
    DateTime ago(int n) => DateTime(now.year, now.month, now.day - n);
    String chip(int n) => DateFormat('M/d (E)', 'ko').format(ago(n));
    Finder box(int n) => find.widgetWithText(ChoiceChip, chip(n));
    final checkedAt = DateTime(2026, 1, 1, 9);
    final today = expandRepeats([
      TodoItem(
        id: 'gym',
        title: '헬스',
        categoryId: null,
        isDone: false,
        dueDate: ago(14),
        createdAt: ago(14),
        order: 0,
        repeatWeekdays: const [1, 2, 3, 4, 5, 6, 7],
        doneDates: [dateKeyFor(ago(4)), dateKeyFor(ago(5))],
        doneTimes: {dateKeyFor(ago(5)): checkedAt},
        skipDates: [dateKeyFor(ago(3))],
      ),
    ], until: ago(0)).last;
    final service = await pumpSheet(tester, existing: today);

    // Nothing ahead of today, nor a day that was taken off.
    expect(box(-1), findsNothing);
    expect(box(3), findsNothing);
    // Ten at a time, the latest first; older on request.
    expect(box(10), findsOneWidget);
    expect(box(11), findsNothing);
    await tester.tap(find.text('이전 날짜 더 보기'));
    await tester.pump();
    expect(box(14), findsOneWidget);

    for (final n in [14, 2, 1, 4]) {
      await tester.ensureVisible(box(n));
      await tester.tap(box(n));
      await tester.pump();
    }
    // Nothing is written until saved, then all of it in one go.
    expect(service.updated, isEmpty);
    await tester.ensureVisible(find.text('저장'));
    await tester.tap(find.text('저장'));
    await tester.pumpAndSettle();
    final saved = service.updated.single;
    expect(saved.doneDates, [
      for (final n in [14, 5, 2, 1]) dateKeyFor(ago(n)),
    ]);
    expect(saved.doneTimes[dateKeyFor(ago(5))], checkedAt);
    expect(saved.doneTimes.keys, contains(dateKeyFor(ago(1))));
  });

  testWidgets('days can be taken off while making the repeat', (tester) async {
    final service = await pumpSheet(tester, initialDate: tuesday2030);
    await tester.enterText(find.byType(TextField).first, '헬스');
    await tester.tap(find.text('요일마다'));
    await tester.pump();
    await tester.tap(find.text('1/8 (화)'));
    await tester.pump();
    await tester.tap(find.text('추가'));
    await tester.pumpAndSettle();

    final todo = service.added.single;
    expect(todo.skipDates, ['2030-01-08']);
    expect(
      [
        for (final t in expandRepeats([todo], until: DateTime(2030, 1, 15)))
          dateKeyFor(t.dueDate!),
      ],
      ['2030-01-01', '2030-01-15'],
    );
  });

  testWidgets('a repeat can be given an end date', (tester) async {
    final service = await pumpSheet(tester, initialDate: tuesday2030);
    await tester.enterText(find.byType(TextField).first, '헬스');
    await tester.tap(find.text('요일마다'));
    await tester.pump();
    expect(find.text('계속'), findsOneWidget);

    await tester.tap(find.text('계속'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('15'));
    await tester.tap(find.text('OK'));
    await tester.pumpAndSettle();
    expect(
      find.text('2030년 1월 1일부터 2030년 1월 15일까지 매주 화요일에 알아서 떠요'),
      findsOneWidget,
    );
    // The list of days stops at the end too.
    expect(find.text('1/15 (화)'), findsOneWidget);
    expect(find.text('1/22 (화)'), findsNothing);

    await tester.tap(find.text('추가'));
    await tester.pumpAndSettle();
    final todo = service.added.single;
    expect(todo.repeatEnd, DateTime(2030, 1, 15));
    expect(
      [
        for (final t in expandRepeats([todo], until: DateTime(2030, 12, 31)))
          dateKeyFor(t.dueDate!),
      ],
      ['2030-01-01', '2030-01-08', '2030-01-15'],
    );
  });

  testWidgets('the start of a repeat moves, and its end can be taken off', (
    tester,
  ) async {
    final day = expandRepeats([
      TodoItem(
        id: 'gym',
        title: '헬스',
        categoryId: null,
        isDone: false,
        dueDate: tuesday2030,
        createdAt: tuesday2030,
        order: 0,
        repeatWeekdays: const [DateTime.tuesday],
        repeatEnd: DateTime(2030, 1, 29),
      ),
    ], until: DateTime(2030, 1, 15)).last;
    final service = await pumpSheet(tester, existing: day);

    await tester.tap(find.text('2030년 1월 1일'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('8'));
    await tester.tap(find.text('OK'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('끝나는 날 없애기'));
    await tester.pump();
    expect(find.text('계속'), findsOneWidget);

    await tester.tap(find.text('저장'));
    await tester.pumpAndSettle();
    final saved = service.updated.single;
    expect(saved.repeatEnd, isNull);
    expect(
      (saved.toFirestore()['dueDate'] as Timestamp).toDate(),
      DateTime(2030, 1, 8),
    );
    expect(saved.toFirestore()['repeatEnd'], isNull);
  });

  testWidgets('a todo can cover every day of a period', (tester) async {
    final service = await pumpSheet(tester, initialDate: tuesday2030);
    await tester.enterText(find.byType(TextField).first, '헬스');

    // Backing out of the last day leaves it a one-day todo.
    await tester.tap(find.text('기간'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(find.textContaining('매일 떠요'), findsNothing);

    await tester.tap(find.text('기간'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('4'));
    await tester.tap(find.text('OK'));
    await tester.pumpAndSettle();
    expect(find.text('2030년 1월 1일부터 2030년 1월 4일까지 매일 떠요'), findsOneWidget);
    expect(find.byTooltip('끝나는 날 없애기'), findsNothing);

    await tester.tap(find.text('추가'));
    await tester.pumpAndSettle();
    final days = expandRepeats([
      service.added.single,
    ], until: DateTime(2030, 12, 31));
    expect(_days(days), [
      '2030-01-01',
      '2030-01-02',
      '2030-01-03',
      '2030-01-04',
    ]);

    // Opened again, it is still a period.
    await tester.pumpWidget(const SizedBox());
    await pumpSheet(tester, existing: days[1]);
    expect(find.text('2030년 1월 1일부터 2030년 1월 4일까지 매일 떠요'), findsOneWidget);
  });

  testWidgets('a period turned back into one day keeps no end', (tester) async {
    final service = await pumpSheet(tester, initialDate: tuesday2030);
    await tester.enterText(find.byType(TextField).first, '헬스');
    await tester.tap(find.text('기간'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('4'));
    await tester.tap(find.text('OK'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('하루만'));
    await tester.pump();
    await tester.tap(find.text('추가'));
    await tester.pumpAndSettle();
    expect(service.added.single.isRepeating, isFalse);
    expect(service.added.single.repeatEnd, isNull);
  });
}
