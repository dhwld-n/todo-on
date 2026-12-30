import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:todo_on/models/category.dart';
import 'package:todo_on/models/todo_item.dart';
import 'package:todo_on/providers/providers.dart';
import 'package:todo_on/screens/home_screen.dart';
import 'package:todo_on/widgets/todo_tile.dart';

final _day = DateTime(2026, 9, 28);

TodoItem _todo(String title, int order, {bool done = false}) => TodoItem(
  id: title,
  title: title,
  categoryId: 'school',
  isDone: done,
  dueDate: _day,
  createdAt: _day,
  order: order,
);

void main() {
  test('unchecked todos come first, each part in its own order', () {
    final list = [
      _todo('개인회고', 0, done: true),
      _todo('AIP 과제5 제출', 3),
      _todo('멘토링회고', 1, done: true),
      _todo('AIP 과제 002', 2),
    ]..sort(compareTodosForList);
    expect(
      [for (final t in list) t.title],
      ['AIP 과제 002', 'AIP 과제5 제출', '개인회고', '멘토링회고'],
    );
  });

  test('checked todos list in the order they were checked', () {
    TodoItem checkedAt(String title, int order, int minute) => TodoItem(
      id: title,
      title: title,
      categoryId: 'school',
      isDone: true,
      dueDate: _day,
      createdAt: _day,
      order: order,
      doneAt: _day.add(Duration(hours: 9, minutes: minute)),
    );
    // A daily series, checked at 9:20 on this day (and 9:00 the next).
    final daily = expandRepeats([
      TodoItem(
        id: '운동',
        title: '운동',
        categoryId: 'school',
        isDone: false,
        dueDate: _day,
        createdAt: _day,
        order: 0,
        repeatWeekdays: const [1, 2, 3, 4, 5, 6, 7],
        doneDates: const ['2026-09-28', '2026-09-29'],
        doneTimes: {
          '2026-09-28': _day.add(const Duration(hours: 9, minutes: 20)),
          '2026-09-29': _day.add(const Duration(days: 1, hours: 9)),
        },
      ),
    ], until: _day).single;
    final list = [
      checkedAt('멘토링회고', 0, 30),
      daily,
      _todo('AIP 과제 002', 3),
      checkedAt('개인회고', 1, 10),
      // Checked before check times were kept.
      _todo('예전에 체크', 2, done: true),
    ]..sort(compareTodosForList);
    expect(
      [for (final t in list) t.title],
      ['AIP 과제 002', '예전에 체크', '개인회고', '운동', '멘토링회고'],
    );
  });

  group('a dragged checked-off todo stays where it was put', () {
    TodoItem at(
      String id, {
      bool done = true,
      DateTime? doneAt,
      int order = 0,
    }) => TodoItem(
      id: id,
      title: id,
      categoryId: 'school',
      isDone: done,
      dueDate: _day,
      createdAt: _day,
      order: order,
      doneAt: doneAt,
    );
    DateTime clock(int minute) => _day.add(Duration(hours: 9, minutes: minute));
    final u1 = at('u1', done: false);
    final u2 = at('u2', done: false);
    final d1 = at('d1', doneAt: clock(10));
    final d2 = at('d2', doneAt: clock(20));
    final d3 = at('d3', doneAt: clock(30));
    final old1 = at('old1'), old2 = at('old2');

    // What moveTodo writes, read back and sorted the way the list does.
    List<TodoItem> saved(List<TodoItem> dropped) {
      final places = placeDone(dropped);
      return [
        for (final (i, t) in dropped.indexed)
          at(t.id, done: t.isDone, order: i, doneAt: places[t.id] ?? t.doneAt),
      ];
    }

    List<String> ids(Iterable<TodoItem> list) => [for (final t in list) t.id];

    for (final dropped in [
      [u1, u2, d3, d1, d2], // among the checked-off ones
      [d3, u1, u2, d1, d2], // to the very top
      [u1, d2, u2, d1, d3], // between two still to do
      [u2, d1, d2, u1, d3], // one still to do, down among the checked
      [u1, old2, d1, old1], // checked before times were kept
      [d2, d1], // nothing left to do
    ]) {
      test(ids(dropped).join(' '), () {
        final after = saved(dropped);
        expect(
          ids(after.reversed.toList()..sort(compareTodosForList)),
          ids(dropped),
        );
        // Dropping it into the same spot again changes nothing.
        expect(placeDone(after), isEmpty);
      });
    }

    test('one checked later still goes to the bottom', () {
      final after = saved([d2, u1, u2, d3, d1]);
      final checked = at('u1', doneAt: clock(40), order: 1);
      expect(
        ids(
          [for (final t in after) t.id == 'u1' ? checked : t]
            ..sort(compareTodosForList),
        ),
        ['d2', 'u2', 'd3', 'd1', 'u1'],
      );
    });

    test('dragging what is still to do leaves the check times alone', () {
      expect(placeDone([u2, u1, d1, d2, d3]), isEmpty);
    });
  });

  testWidgets('the day list shows unchecked todos above checked ones', (
    tester,
  ) async {
    await initializeDateFormatting('ko_KR');
    tester.view.physicalSize = const Size(1400, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    final container = ProviderContainer(
      overrides: [
        authStateProvider.overrideWith((ref) => Stream.value(null)),
        userProfileProvider.overrideWith((ref) => Stream.value(null)),
        firestoreServiceProvider.overrideWithValue(null),
        updateInfoProvider.overrideWith((ref) => Future.value(null)),
        isAndroidPlatformProvider.overrideWithValue(false),
        selectedDateProvider.overrideWith((ref) => _day),
        categoriesProvider.overrideWith(
          (ref) => Stream.value(const [
            TodoCategory(
              id: 'school',
              name: 'SCHOOL',
              colorValue: 0xFF78909C,
              order: 0,
            ),
          ]),
        ),
        // The screenshot's order: two checked ones dragged to the top.
        todosProvider.overrideWith(
          (ref) => Stream.value([
            _todo('개인회고', 0, done: true),
            _todo('멘토링회고', 1, done: true),
            _todo('AIP 과제 002', 2),
            _todo('AIP 과제5 제출', 3),
          ]),
        ),
      ],
    );
    addTearDown(container.dispose);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(home: HomeScreen()),
      ),
    );
    // Not pumpAndSettle: the app bar's BlinkingDot repeats forever.
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));

    final shown = tester
        .widgetList<TodoTile>(find.byType(TodoTile))
        .map((t) => t.todo.title)
        .toList();
    expect(shown, ['AIP 과제 002', 'AIP 과제5 제출', '개인회고', '멘토링회고']);
  });
}
