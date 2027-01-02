import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:todo_on/models/category.dart';
import 'package:todo_on/models/todo_item.dart';
import 'package:todo_on/providers/providers.dart';
import 'package:todo_on/screens/home_screen.dart';
import 'package:todo_on/services/firestore_service.dart';
import 'package:todo_on/widgets/todo_selection.dart';
import 'package:todo_on/widgets/todo_tile.dart';

class _FakeMoves extends Fake implements FirestoreService {
  final moved = <String>[];
  DateTime? movedTo;

  @override
  Future<void> moveTodosToDay(Iterable<String> todoIds, DateTime day) async {
    moved.addAll(todoIds);
    movedTo = day;
  }

  final checked = <(List<String>, bool)>[];

  @override
  Future<void> setDone(TodoItem todo, bool isDone) async =>
      checked.add(([dateKeyFor(todo.dueDate!)], isDone));

  @override
  Future<void> setDaysDone(
    String todoId,
    List<String> keys,
    bool isDone,
  ) async => checked.add((keys, isDone));

  final together = <(List<String>, bool)>[];

  @override
  Future<void> setTodosDone(List<TodoItem> todos, bool isDone) async =>
      together.add(([for (final t in todos) t.id], isDone));

  final deleted = <String>[];
  final skipped = <(String, DateTime)>[];

  @override
  Future<void> deleteTodos(Iterable<String> todoIds) async =>
      deleted.addAll(todoIds);

  @override
  Future<void> skipRepeatOn(String todoId, DateTime day) async =>
      skipped.add((todoId, day));
}

final _day = DateTime(2026, 11, 14);

TodoItem _todo(String id, String title, int order, {bool repeat = false}) =>
    TodoItem(
      id: id,
      title: title,
      categoryId: 'study',
      isDone: false,
      dueDate: _day,
      createdAt: _day,
      order: order,
      repeatWeekdays: repeat ? const [6] : const [],
    );

void main() {
  late _FakeMoves service;
  late ProviderContainer container;

  Future<void> pumpHome(WidgetTester tester, {bool android = false}) async {
    await initializeDateFormatting('ko_KR');
    tester.view.physicalSize = android
        ? const Size(400, 800)
        : const Size(1400, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    service = _FakeMoves();
    container = ProviderContainer(
      overrides: [
        authStateProvider.overrideWith((ref) => Stream.value(null)),
        userProfileProvider.overrideWith((ref) => Stream.value(null)),
        firestoreServiceProvider.overrideWithValue(service),
        updateInfoProvider.overrideWith((ref) => Future.value(null)),
        isAndroidPlatformProvider.overrideWithValue(android),
        profileDocProvider.overrideWith((ref) => Stream.value(null)),
        selectedDateProvider.overrideWith((ref) => _day),
        focusedMonthProvider.overrideWith((ref) => _day),
        categoriesProvider.overrideWith(
          (ref) => Stream.value(const [
            TodoCategory(
              id: 'study',
              name: 'STUDY',
              colorValue: 0xFF42A5F5,
              order: 0,
            ),
          ]),
        ),
        todosProvider.overrideWith(
          // As the app gets them: the repeat once for each of its days.
          (ref) => Stream.value(
            expandRepeats([
              _todo('a', '영어 단어', 0),
              _todo('b', '수학 문제', 1),
              _todo('c', '독서', 2),
              _todo('r', '헬스', 3, repeat: true),
            ], until: DateTime(2026, 12, 31)),
          ),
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
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
  }

  Finder row(String id) =>
      find.byWidgetPredicate((w) => w is TodoTile && w.todo.id == id);

  testWidgets('a box dragged with the mouse selects the rows it touches', (
    tester,
  ) async {
    await pumpHome(tester);
    final a = tester.getRect(row('a'));
    final b = tester.getRect(row('b'));
    // From the empty margin left of the rows, down across a and b.
    final gesture = await tester.startGesture(
      Offset(a.left + 6, a.top + 4),
      kind: PointerDeviceKind.mouse,
    );
    await gesture.moveTo(Offset(a.left + 8, a.top + 20));
    await gesture.moveTo(Offset(b.left + 40, b.center.dy));
    await tester.pump();
    await gesture.up();
    await tester.pump();

    expect(container.read(selectedTodoIdsProvider), {'a', 'b'});
    expect(tester.widget<TodoTile>(row('a')).selected, isTrue);
    expect(tester.widget<TodoTile>(row('c')).selected, isFalse);
    expect(find.text('2개 선택'), findsOneWidget);
  });

  testWidgets('다음 날로 moves the selection; a repeat stays put', (tester) async {
    await pumpHome(tester);
    container.read(selectedTodoIdsProvider.notifier).state = {'a', 'c', 'r'};
    await tester.pump();

    await tester.tap(find.text('다음 날로'));
    await tester.pump();

    expect(service.moved, ['a', 'c']);
    expect(service.movedTo, DateTime(2026, 11, 15));
    expect(container.read(selectedTodoIdsProvider), isEmpty);
    expect(find.textContaining('반복하는 할 일 1개는 그대로'), findsOneWidget);
  });

  testWidgets('삭제 asks once, then deletes; a repeat loses only that day', (
    tester,
  ) async {
    await pumpHome(tester);
    container.read(selectedTodoIdsProvider.notifier).state = {'a', 'c', 'r'};
    await tester.pump();

    await tester.tap(find.text('삭제'));
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.textContaining('할 일 3개를 삭제할까요?'), findsOneWidget);
    expect(find.textContaining('반복하는 할 일 1개는 이 날만'), findsOneWidget);
    await tester.tap(find.text('취소'));
    await tester.pump(const Duration(milliseconds: 300));
    expect(service.deleted, isEmpty);
    expect(service.skipped, isEmpty);
    expect(container.read(selectedTodoIdsProvider), {'a', 'c', 'r'});

    await tester.tap(find.text('삭제'));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tap(find.widgetWithText(FilledButton, '삭제'));
    await tester.pump(const Duration(milliseconds: 300));
    expect(service.deleted, ['a', 'c']);
    expect(service.skipped, [('r', _day)]);
    expect(container.read(selectedTodoIdsProvider), isEmpty);
  });

  testWidgets('a mouse drag across the rows picks them, 체크 checks them', (
    tester,
  ) async {
    await pumpHome(tester);
    final gesture = await tester.startGesture(
      tester.getCenter(row('b')),
      kind: PointerDeviceKind.mouse,
    );
    await gesture.moveTo(tester.getCenter(row('c')));
    await tester.pump();
    await gesture.moveTo(tester.getCenter(row('r')));
    await tester.pump();
    await gesture.up();
    await tester.pump();
    // Picked, and no row opened.
    expect(container.read(selectedTodoIdsProvider), {'b', 'c', 'r'});
    expect(find.text('할 일 수정'), findsNothing);

    await tester.tap(find.text('체크'));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(container.read(selectedTodoIdsProvider), isEmpty);
    expect(find.text('3개를 체크했어요'), findsOneWidget);
    await tester.tap(find.text('되돌리기'));
    expect(
      service.together.toString(),
      [
        (['b', 'c', 'r'], true),
        (['b', 'c', 'r'], false),
      ].toString(),
    );
  });

  testWidgets('on a phone, a long press then a drag picks the rows passed', (
    tester,
  ) async {
    await pumpHome(tester, android: true);
    Future<void> settle() async {
      for (var i = 0; i < 10; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
    }

    await tester.tap(find.text('14'));
    await settle();
    final gesture = await tester.startGesture(tester.getCenter(row('a')));
    await settle();
    expect(container.read(selectedTodoIdsProvider), {'a'});
    final start = tester.getTopLeft(row('a'));
    await gesture.moveTo(tester.getCenter(row('b')));
    await tester.pump();
    await gesture.moveTo(tester.getCenter(row('c')));
    await tester.pump();
    expect(container.read(selectedTodoIdsProvider), {'a', 'b', 'c'});
    // Going back lets go of the ones left behind.
    await gesture.moveTo(tester.getCenter(row('b')));
    await tester.pump();
    expect(container.read(selectedTodoIdsProvider), {'a', 'b'});
    await gesture.up();
    await settle();
    // Neither the list nor the day moved along.
    expect(tester.getTopLeft(row('a')), start);
    expect(container.read(selectedTodoIdsProvider), {'a', 'b'});

    await tester.tap(find.text('체크').hitTestable());
    await settle();
    expect(service.together.single.toString(), (['a', 'b'], true).toString());
    expect(find.text('2개를 체크했어요').hitTestable(), findsOneWidget);

    // A plain swipe still only scrolls.
    await tester.drag(
      find.byWidget(tester.widget(row('a'))),
      const Offset(0, -60),
    );
    await settle();
    expect(container.read(selectedTodoIdsProvider), isEmpty);
  });

  testWidgets('long press picks a row, then a tap picks another', (
    tester,
  ) async {
    await pumpHome(tester);
    await tester.longPress(
      find.descendant(of: row('a'), matching: find.text('영어 단어')),
    );
    await tester.pump();
    await tester.tap(find.descendant(of: row('c'), matching: find.text('독서')));
    await tester.pump();
    expect(container.read(selectedTodoIdsProvider), {'a', 'c'});
    // A click on the empty space lets go.
    final c = tester.getRect(row('c'));
    final click = await tester.startGesture(
      Offset(c.left + 40, c.bottom + 120),
      kind: PointerDeviceKind.mouse,
    );
    await click.up();
    await tester.pump();
    expect(container.read(selectedTodoIdsProvider), isEmpty);
  });

  testWidgets('dragging a picked row onto a calendar day moves them all', (
    tester,
  ) async {
    await pumpHome(tester);
    container.read(selectedTodoIdsProvider.notifier).state = {'a', 'b'};
    await tester.pump();

    final handle = find.descendant(
      of: row('a'),
      matching: find.byIcon(Icons.drag_indicator),
    );
    final target = find.text('20').first;
    final gesture = await tester.startGesture(tester.getCenter(handle));
    await tester.pump();
    await gesture.moveTo(tester.getCenter(target));
    await tester.pump();
    await gesture.up();
    await tester.pump();

    expect(service.moved, unorderedEquals(['a', 'b']));
    expect(service.movedTo, DateTime(2026, 11, 20));
  });

  for (final android in [false, true]) {
    testWidgets('checking a repeat offers its other open days, with undo '
        '(${android ? 'phone' : 'desktop'})', (tester) async {
      await pumpHome(tester, android: android);
      // The home screen never stops animating, so no pumpAndSettle.
      Future<void> settle() async {
        for (var i = 0; i < 10; i++) {
          await tester.pump(const Duration(milliseconds: 100));
        }
      }

      if (android) {
        // On a phone the list is in a sheet over the calendar.
        await tester.tap(find.text('14'));
        await settle();
      }
      // Every Saturday since 11/14, seen from 11/14 itself.
      final open = openDaysBesides(
        tester.widget<TodoTile>(row('r')).todo,
        DateTime.now(),
      );
      Finder cat(String id) =>
          find.descendant(of: row(id), matching: find.byType(CatCheckbox));

      await tester.tap(cat('a'));
      await settle();
      expect(find.text('한번에 체크'), findsNothing);

      await tester.tap(cat('r'));
      await settle();
      await tester.tap(find.text('한번에 체크'));
      await settle();
      // All of them to begin with; end it at the second one instead.
      expect(find.text('${open.length}일 체크'), findsOneWidget);
      await tester.tap(find.byTooltip('끝나는 날').hitTestable());
      await settle();
      while (find.text('November 2026').evaluate().isEmpty) {
        await tester.tap(find.byTooltip('Previous month'));
        await settle();
      }
      await tester.tap(
        find.descendant(
          of: find.byType(DatePickerDialog),
          matching: find.text('28'),
        ),
      );
      await tester.tap(find.text('OK'));
      await settle();
      await tester.tap(find.text('2일 체크'));
      await settle();
      await tester.tap(find.text('되돌리기'));
      await settle();
      expect(
        service.checked.skip(1).toList().toString(),
        [
          (['2026-11-14'], true),
          (['2026-11-21', '2026-11-28'], true),
          (['2026-11-21', '2026-11-28'], false),
        ].toString(),
      );
    });
  }

  test('open days leave out checked, skipped and its own', () {
    final days = expandRepeats([
      TodoItem(
        id: 'r',
        title: '헬스',
        categoryId: null,
        isDone: false,
        dueDate: DateTime(2026, 11, 2, 14, 30),
        createdAt: _day,
        order: 0,
        repeatWeekdays: const [1, 2, 3, 4, 5, 6, 7],
        doneDates: const ['2026-11-03'],
        skipDates: const ['2026-11-04'],
        repeatEnd: DateTime(2026, 11, 8),
      ),
    ]);
    final friday = days.firstWhere((t) => t.dueDate!.day == 6);
    // With an end, the days still to come count too: on the first day of a
    // period the rest of it can be checked off.
    expect(openDaysBesides(friday, DateTime(2026, 11, 2, 9)), [
      '2026-11-02',
      '2026-11-05',
      '2026-11-07',
      '2026-11-08',
    ]);
    // Never past the end.
    expect(openDaysBesides(friday, DateTime(2026, 12, 1)).last, '2026-11-08');
  });

  test('a repeat without an end stops at today', () {
    final first = TodoItem(
      id: 'r',
      title: '헬스',
      categoryId: null,
      isDone: false,
      dueDate: DateTime(2026, 11, 2),
      createdAt: _day,
      order: 0,
      repeatWeekdays: const [1, 2, 3, 4, 5, 6, 7],
    );
    expect(openDaysBesides(first, DateTime(2026, 11, 2, 9)), isEmpty);
    expect(openDaysBesides(first, DateTime(2026, 11, 4, 9)), [
      '2026-11-03',
      '2026-11-04',
    ]);
  });
}
