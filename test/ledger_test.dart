import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:todo_on/models/ledger_entry.dart';
import 'package:todo_on/models/todo_item.dart';
import 'package:todo_on/providers/providers.dart';
import 'package:todo_on/services/firestore_service.dart';
import 'package:todo_on/widgets/calendar_sidebar.dart';
import 'package:todo_on/widgets/ledger_pane.dart';

LedgerEntry _line(
  String dateKey,
  int amount, {
  bool income = false,
  String category = '식비',
  String? memo,
  int minute = 0,
}) => LedgerEntry(
  id: '$dateKey-$amount-$memo',
  dateKey: dateKey,
  amount: amount,
  isIncome: income,
  category: category,
  memo: memo,
  createdAt: DateTime(2026, 12, 1, 0, minute),
);

/// Writes down what it's asked to save, and answers when [server] does.
class _FakeService extends Fake implements FirestoreService {
  var server = Completer<void>();
  final saved = <LedgerEntry>[];
  final deleted = <String>[];

  @override
  Future<void> saveLedgerEntry(LedgerEntry entry) {
    saved.add(entry);
    return server.future;
  }

  @override
  Future<void> deleteLedgerEntry(String entryId) async => deleted.add(entryId);
}

/// The sheet, opened the way the pane opens it.
Future<_FakeService> _openSheet(
  WidgetTester tester, {
  LedgerEntry? existing,
}) async {
  await initializeDateFormatting('ko_KR');
  tester.view.physicalSize = const Size(400, 900);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final service = _FakeService();
  await tester.pumpWidget(
    ProviderScope(
      overrides: [firestoreServiceProvider.overrideWithValue(service)],
      child: MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () => showLedgerSheet(
                context,
                day: DateTime(2026, 12, 27),
                existing: existing,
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
  return service;
}

FilledButton _button(WidgetTester tester, String label) =>
    tester.widget(find.widgetWithText(FilledButton, label));

Future<ProviderContainer> _pump(
  WidgetTester tester,
  Widget child,
  List<LedgerEntry> lines, {
  Size size = const Size(400, 700),
  List<TodoItem> todos = const [],
}) async {
  await initializeDateFormatting('ko_KR');
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final container = ProviderContainer(
    overrides: [
      authStateProvider.overrideWith((ref) => Stream.value(null)),
      firestoreServiceProvider.overrideWithValue(null),
      todosProvider.overrideWith((ref) => Stream.value(todos)),
      categoriesProvider.overrideWith((ref) => Stream.value(const [])),
      selectedDateProvider.overrideWith((ref) => DateTime(2026, 12, 27)),
      focusedMonthProvider.overrideWith((ref) => DateTime(2026, 12, 27)),
      // What the server's month query gives back.
      ledgerMonthProvider.overrideWith(
        (ref, month) => Stream.value([
          for (final l in lines)
            if (l.dateKey.startsWith(month)) l,
        ]),
      ),
    ],
  );
  addTearDown(container.dispose);
  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: MaterialApp(home: Scaffold(body: child)),
    ),
  );
  await tester.pumpAndSettle();
  return container;
}

void main() {
  test('an amount is whole won above zero, or refused', () {
    expect(parseWon('12000'), 12000);
    expect(parseWon('12,000원'), 12000);
    expect(parseWon(' 5 000 '), 5000);
    expect(parseWon('999999999999'), 999999999999);
    // Never quietly turned into another amount.
    for (final typed in ['', '0', '12.5', '-500', '12000ㅁ', '1' * 13]) {
      expect(parseWon(typed), isNull, reason: "'$typed'");
    }
    expect(formatWon(1234567), '1,234,567');
  });

  test('a month adds up, by category and by day', () {
    final lines = [
      _line('2026-12-03', 9000, memo: '점심', minute: 1),
      _line('2026-12-20', 1500, category: '교통'),
      _line('2026-12-03', 4500, category: '카페', minute: 2),
      _line('2026-12-10', 2500000, income: true, category: '월급'),
      _line('2026-12-20', 12000),
    ];
    final sum = sumLedger(lines);
    expect(sum.income, 2500000);
    expect(sum.expense, 27000);
    // Biggest first, and income isn't a kind of spending.
    expect(sum.byCategory, [('식비', 21000), ('카페', 4500), ('교통', 1500)]);

    final byDay = ledgerByDay(lines);
    expect(byDay.keys, ['2026-12-20', '2026-12-10', '2026-12-03']);
    expect([for (final l in byDay['2026-12-03']!) l.amount], [4500, 9000]);
  });

  testWidgets('writing a line: many presses, one line', (tester) async {
    final service = await _openSheet(tester);
    expect(_button(tester, '추가').onPressed, isNull);

    await tester.enterText(find.byType(TextField).first, '12000');
    await tester.enterText(find.byType(TextField).last, ' 점심 ');
    await tester.tap(find.text('식비'));
    await tester.pump();
    expect(find.text('12,000원'), findsOneWidget);
    for (var i = 0; i < 3; i++) {
      await tester.tap(find.text('추가'), warnIfMissed: false);
      await tester.pump();
    }
    expect(service.saved, hasLength(1));
    final line = service.saved.single;
    expect(line.dateKey, '2026-12-27');
    expect(line.amount, 12000);
    expect(line.isIncome, isFalse);
    expect(line.category, '식비');
    expect(line.memo, '점심');

    service.server.complete();
    await tester.pumpAndSettle();
    expect(service.saved, hasLength(1));
    expect(find.byType(LedgerSheet), findsNothing);
  });

  testWidgets('income has categories of its own', (tester) async {
    final service = await _openSheet(tester);
    await tester.tap(find.text('식비'));
    await tester.pump();
    await tester.tap(find.text('수입'));
    await tester.pump();
    expect(find.text('식비'), findsNothing);
    await tester.enterText(find.byType(TextField).first, '2500000');
    await tester.pump();
    await tester.tap(find.text('추가'));
    // 식비 was for spending: it doesn't come along.
    expect(service.saved.single.category, kOtherCategory);
    expect(service.saved.single.isIncome, isTrue);
  });

  testWidgets("an amount that isn't one can't be saved", (tester) async {
    final service = await _openSheet(tester);
    await tester.enterText(find.byType(TextField).first, '12000ㅁ');
    await tester.pump();
    expect(find.text('0보다 큰 숫자만 적어주세요'), findsOneWidget);
    expect(_button(tester, '추가').onPressed, isNull);
    // Enter in the memo saves too, but not this.
    await tester.showKeyboard(find.byType(TextField).last);
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pump();
    expect(service.saved, isEmpty);
  });

  testWidgets('a write that fails keeps what was typed', (tester) async {
    final service = await _openSheet(tester);
    await tester.enterText(find.byType(TextField).first, '12000');
    await tester.pump();
    await tester.tap(find.text('추가'));
    service.server.completeError(StateError('denied'));
    await tester.pumpAndSettle();
    expect(find.text('저장하지 못했어요. 다시 눌러주세요.'), findsOneWidget);
    expect(find.text('12000'), findsOneWidget);

    service.server = Completer()..complete();
    await tester.tap(find.text('추가'));
    await tester.pumpAndSettle();
    expect(find.byType(LedgerSheet), findsNothing);
    // The first may have reached the server after all: same line, no copy.
    expect({for (final l in service.saved) l.id}, hasLength(1));
  });

  testWidgets('a write closes its own sheet and nothing else', (tester) async {
    Future<void> writeLine() async {
      await tester.enterText(find.byType(TextField).first, '12000');
      await tester.pump();
      await tester.tap(find.text('추가'));
      await tester.pump();
    }

    // The date pressed while the write is on its way.
    final service = await _openSheet(tester);
    await writeLine();
    await tester.tap(find.byIcon(Icons.calendar_today), warnIfMissed: false);
    await tester.pump();
    service.server.complete();
    await tester.pumpAndSettle();
    expect(find.byType(LedgerSheet), findsNothing);
    expect(find.byType(DatePickerDialog), findsNothing);

    // Closed by hand, and the write comes through as it slides away.
    service.server = Completer();
    await tester.tap(find.text('열기'));
    await tester.pumpAndSettle();
    await writeLine();
    await tester.tapAt(const Offset(200, 5));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    expect(find.byType(LedgerSheet), findsOneWidget);
    service.server.complete();
    await tester.pumpAndSettle();
    expect(find.text('열기'), findsOneWidget);
  });

  testWidgets("the button stays clear of the phone's own bottom bar", (
    tester,
  ) async {
    tester.view.padding = tester.view.viewPadding = const FakeViewPadding(
      bottom: 48,
    );
    await _openSheet(tester);
    final button = tester.getRect(find.byType(FilledButton));
    expect(button.bottom, lessThanOrEqualTo(900 - 48));
  });

  testWidgets('a line opens as written, to change or delete', (tester) async {
    final line = _line('2026-12-27', 4500, category: '카페', memo: '라떼');
    final service = await _openSheet(tester, existing: line);
    service.server.complete();
    expect(find.text('4500'), findsOneWidget);
    expect(find.text('라떼'), findsOneWidget);
    await tester.enterText(find.byType(TextField).first, '5000');
    await tester.pump();
    await tester.tap(find.text('저장'));
    await tester.pumpAndSettle();
    final changed = service.saved.single;
    expect(changed.id, line.id);
    expect(changed.createdAt, line.createdAt);
    expect(changed.amount, 5000);
    expect(changed.category, '카페');

    await tester.tap(find.text('열기'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('삭제'));
    await tester.pumpAndSettle();
    expect(service.deleted, [line.id]);
    expect(find.byType(LedgerSheet), findsNothing);
  });

  testWidgets('the tab adds up the month and lists its lines', (tester) async {
    await _pump(tester, const LedgerPane(), [
      _line('2026-12-03', 9000, memo: '점심'),
      _line('2026-12-10', 100000, income: true, category: '용돈'),
      _line('2026-11-30', 777, memo: '지난달'),
    ]);
    expect(find.text('100,000원'), findsOneWidget);
    expect(find.text('91,000원'), findsOneWidget);
    expect(find.text('+100,000원'), findsOneWidget);
    expect(find.text('점심'), findsOneWidget);
    // The picked day has its heading even with nothing on it.
    expect(find.text('12월 27일 (일)'), findsOneWidget);
    expect(find.text('이 날은 아직 적은 게 없어요'), findsOneWidget);
    expect(find.text('지난달'), findsNothing);

    await tester.tap(find.byTooltip('이전 달'));
    await tester.pumpAndSettle();
    expect(find.text('2026년 11월'), findsOneWidget);
    expect(find.text('지난달'), findsOneWidget);
    expect(find.text('점심'), findsNothing);
  });

  testWidgets('a day picked on the calendar brings its lines up, in another '
      'month too', (tester) async {
    final container = await _pump(tester, const LedgerPane(), [
      for (final month in ['2026-11', '2026-12'])
        for (var day = 1; day <= 26; day++)
          _line('$month-${'$day'.padLeft(2, '0')}', day * 100, memo: '장보기'),
    ]);
    expect(find.text('12월 5일 (토)').hitTestable(), findsNothing);
    for (final (day, heading) in [
      (DateTime(2026, 12, 5), '12월 5일 (토)'),
      (DateTime(2026, 11, 7), '11월 7일 (토)'),
    ]) {
      container.read(focusedMonthProvider.notifier).state = day;
      container.read(selectedDateProvider.notifier).state = day;
      await tester.pumpAndSettle();
      expect(find.text(heading).hitTestable(), findsOneWidget);
    }
  });

  testWidgets('the calendar shows what each day cost', (tester) async {
    TodoItem todo(int i) => TodoItem(
      id: 't$i',
      title: '할 일 $i',
      categoryId: null,
      isDone: false,
      dueDate: DateTime(2026, 12, 25),
      createdAt: DateTime(2026),
      order: i,
    );
    // Phone width, on the fullest day there is: a holiday with more todos
    // than fit.
    await _pump(
      tester,
      const CalendarSidebar(),
      [
        _line('2026-12-03', 9000),
        _line('2026-12-03', 4500),
        _line('2026-12-10', 100000, income: true),
        _line('2026-12-25', 1234567),
      ],
      size: const Size(328, 900),
      todos: [for (var i = 1; i <= 5; i++) todo(i)],
    );
    expect(tester.takeException(), isNull);
    expect(find.text('-13,500'), findsOneWidget);
    expect(find.text('-1,234,567'), findsOneWidget);
    // Money in isn't money spent.
    expect(find.byKey(const ValueKey('spent-2026-12-10')), findsNothing);
    // The spending took one todo's line; the rest are counted.
    expect(find.text('할 일 2'), findsOneWidget);
    expect(find.text('할 일 3'), findsNothing);
    expect(find.text('+3'), findsOneWidget);
  });
}
