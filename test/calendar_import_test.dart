import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:todo_on/models/category.dart';
import 'package:todo_on/models/todo_item.dart';
import 'package:todo_on/providers/providers.dart';
import 'package:todo_on/screens/calendar_import_screen.dart';
import 'package:todo_on/services/calendar_import.dart';
import 'package:todo_on/services/firestore_service.dart';

const _school = TodoCategory(id: 's', name: 'SCHOOL', colorValue: 1, order: 0);
const _gym = TodoCategory(id: 'g', name: '몸', colorValue: 2, order: 1);
const _project = TodoCategory(
  id: 'p',
  name: 'PROJECT',
  colorValue: 3,
  order: 2,
  isPrivate: true,
);
const _categories = [_school, _gym, _project];

TodoItem _todo(String title, String category, [DateTime? day]) => TodoItem(
  id: '$title/$day',
  title: title,
  categoryId: category,
  isDone: false,
  dueDate: day ?? DateTime(2026, 1, 1),
  createdAt: DateTime(2026),
  order: 0,
);

final _history = [
  _todo('헬스', 'g'),
  _todo('투두온 배포하기', 'p'),
  _todo('투두온 오류 고치기', 'p'),
  _todo('13:00 영상처리 과제', 's'),
  _todo('케이크 만들기', 'g'),
];

Map<Object?, Object?> _map(
  String title,
  DateTime begin,
  DateTime end, {
  bool allDay = false,
  int calendar = 1,
  String? note,
}) => {
  'calendarId': calendar,
  'title': title,
  'note': note,
  'begin': begin.millisecondsSinceEpoch,
  'end': end.millisecondsSinceEpoch,
  'allDay': allDay,
};

class _FakeService extends Fake implements FirestoreService {
  final added = <TodoItem>[];
  final deleted = <String>[];
  @override
  Future<void> addTodos(List<TodoItem> todos) async => added.addAll(todos);
  @override
  Future<void> deleteTodos(Iterable<String> ids) async => deleted.addAll(ids);
}

void main() {
  test('events go where todos like them went', () {
    final g = CategoryGuesser(_categories, _history);
    expect(g.guess('헬스'), _gym);
    expect(g.guess('헬스장 재등록'), _gym);
    expect(g.guess('투두온 회의'), _project);
    expect(g.guess('영상처리 시험'), _school);
    // Nothing like it before, but the category's name says it.
    expect(g.guess('기말 대체 레포트'), _school);
    expect(g.guess('project 미팅'), _project);
    // Left for a person to say, not guessed from '만들기'.
    expect(g.guess('증명사진 만들기'), isNull);
    expect(g.guess('미용실'), isNull);
  });

  test('the calendar own name helps', () {
    final g = CategoryGuesser(_categories, const []);
    expect(g.guess('오리엔테이션', calendar: 'School'), _school);
  });

  TodoItem todo(PhoneEvent e, {bool checkPast = true}) => e.toTodo(
    category: _project,
    isPrivate: false,
    checkPast: checkPast,
    today: DateTime(2026, 5, 10),
    order: 0,
  );

  test('a timed event keeps its time in front and a past one is checked', () {
    final e = PhoneEvent.fromMap(
      _map('회의', DateTime(2026, 5, 9, 23), DateTime(2026, 5, 10, 1)),
    );
    final t = todo(e);
    expect(t.title, '23:00 회의');
    // Past midnight, but still that evening's.
    expect(t.dueDate, DateTime(2026, 5, 9));
    expect(t.isRepeating, isFalse);
    expect(t.isDone, isTrue);
    expect(t.categoryIsPrivate, isTrue);
    expect(todo(e, checkPast: false).isDone, isFalse);
  });

  test('all-day events keep their date in any time zone', () {
    final one = todo(
      PhoneEvent.fromMap(
        _map(
          '개교기념일',
          DateTime.utc(2026, 5, 15),
          DateTime.utc(2026, 5, 16),
          allDay: true,
        ),
      ),
    );
    expect(one.title, '개교기념일');
    expect(one.dueDate, DateTime(2026, 5, 15));
    expect(one.isRepeating, isFalse);
    expect(one.isDone, isFalse);

    final trip = todo(
      PhoneEvent.fromMap(
        _map(
          'MT',
          DateTime.utc(2026, 5, 8),
          DateTime.utc(2026, 5, 12),
          allDay: true,
        ),
      ),
    );
    final days = expandRepeats([trip]);
    expect(
      [for (final d in days) (d.dueDate!.day, d.isDone)],
      [(8, true), (9, true), (10, false), (11, false)],
    );
  });

  test('what is there already is left out', () {
    final a = PhoneEvent.fromMap(
      _map('회의', DateTime(2026, 5, 9, 13), DateTime(2026, 5, 9, 14)),
    );
    final copy = PhoneEvent.fromMap(
      _map(
        '회의',
        DateTime(2026, 5, 9, 13),
        DateTime(2026, 5, 9, 14),
        calendar: 2,
      ),
    );
    expect(newEvents([a, copy], const []), [a]);
    expect(newEvents([a], [todo(a)]), isEmpty);
    // Written by hand.
    expect(
      newEvents([a], [_todo('13:00 회의', 'p', DateTime(2026, 5, 9))]),
      isEmpty,
    );
    expect(newEvents([a], [_todo('회의', 'p', DateTime(2026, 5, 8))]), [a]);
  });

  testWidgets('events come sorted, can be changed, brought in and undone', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(400, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final now = DateTime.now();
    DateTime at(int days) => DateTime(now.year, now.month, now.day + days, 13);
    Map<Object?, Object?> event(String title, int day, [int calendar = 1]) =>
        _map(
          title,
          at(day),
          at(day).add(const Duration(hours: 1)),
          calendar: calendar,
        );
    const channel = MethodChannel('todo_on/calendar');
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      channel,
      (call) async => switch (call.method) {
        'askPermission' => true,
        'calendars' => [
          {'id': 1, 'name': '내 캘린더', 'writable': true},
          {'id': 2, 'name': '공휴일', 'writable': false},
        ],
        _ => [
          event('헬스장', -7),
          event('헬스장', 1),
          event('미용실', -1),
          event('청소', 2),
          _map(
            '연휴',
            DateTime.utc(now.year, now.month, now.day + 3),
            DateTime.utc(now.year, now.month, now.day + 6),
            allDay: true,
            calendar: 2,
          ),
        ],
      },
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        channel,
        null,
      ),
    );
    final service = _FakeService();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          firestoreServiceProvider.overrideWithValue(service),
          categoriesProvider.overrideWith((ref) => Stream.value(_categories)),
          todosProvider.overrideWith((ref) => Stream.value(_history)),
        ],
        child: MaterialApp(
          home: Builder(
            builder: (context) => Scaffold(
              body: TextButton(
                onPressed: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) => const CalendarImportScreen(),
                  ),
                ),
                child: const Text('열기'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('열기'));
    await tester.pumpAndSettle();

    // Holidays only if asked for, with the days they take.
    expect(find.text('연휴'), findsNothing);
    await tester.tap(find.text('공휴일'));
    await tester.pump();
    expect(find.text('연휴'), findsOneWidget);
    expect(find.textContaining(' ~ '), findsOneWidget);
    await tester.tap(find.text('공휴일'));
    await tester.pump();
    expect(find.text('4개 가져오기'), findsOneWidget);
    expect(find.textContaining('외 1번'), findsOneWidget);
    expect(find.text('카테고리를 못 정했어요'), findsOneWidget);

    await tester.tap(find.text('청소'));
    await tester.pump();
    await tester.tap(
      find.descendant(
        of: find.byKey(const ValueKey('미용실')),
        matching: find.byIcon(Icons.sell_outlined),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('SCHOOL').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('3개 가져오기'));
    await tester.pumpAndSettle();

    expect(
      [for (final t in service.added) (t.title, t.categoryId, t.isDone)],
      [
        ('13:00 헬스장', 'g', true),
        ('13:00 헬스장', 'g', false),
        ('13:00 미용실', 's', true),
      ],
    );
    expect(service.added.every((t) => t.isPrivate), isTrue);

    await tester.tap(find.text('되돌리기'));
    await tester.pumpAndSettle();
    expect(service.deleted, [for (final t in service.added) t.id]);
  });
}
