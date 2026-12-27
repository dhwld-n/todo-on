import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:todo_on/models/todo_item.dart';
import 'package:todo_on/providers/providers.dart';
import 'package:todo_on/services/firestore_service.dart';
import 'package:todo_on/widgets/add_todo_sheet.dart';
import 'package:todo_on/widgets/manage_categories_sheet.dart';
import 'package:todo_on/widgets/manage_habits_sheet.dart';
import 'package:todo_on/widgets/todo_selection.dart';

/// Answers a write only when told to, like a slow network.
class _SlowService extends Fake implements FirestoreService {
  var server = Completer<void>();

  @override
  Future<void> addTodo(TodoItem todo) => server.future;
  @override
  Future<void> deleteTodo(String todoId) => server.future;
}

final _todo = TodoItem(
  id: 't',
  title: '운동',
  categoryId: null,
  isDone: false,
  dueDate: DateTime(2026, 12, 27),
  createdAt: DateTime(2026, 12, 27),
  order: 0,
);

/// A phone screen with one button that opens [open]'s sheet.
Future<_SlowService> _openSheet(
  WidgetTester tester,
  void Function(BuildContext context, WidgetRef ref) open,
) async {
  await initializeDateFormatting('ko_KR');
  tester.view.physicalSize = const Size(400, 900);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final service = _SlowService();
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        firestoreServiceProvider.overrideWithValue(service),
        categoriesProvider.overrideWith((ref) => Stream.value(const [])),
        habitsProvider.overrideWith((ref) => Stream.value(const [])),
      ],
      child: MaterialApp(
        home: Scaffold(
          body: Center(
            child: Consumer(
              builder: (context, ref, _) => TextButton(
                onPressed: () => open(context, ref),
                child: const Text('열기'),
              ),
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

/// The sheet closed by hand, with the write coming through as it slides away.
Future<void> _closeByHand(WidgetTester tester, _SlowService service) async {
  await tester.tapAt(const Offset(200, 5));
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 50));
  service.server.complete();
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('a saved todo closes its own sheet and nothing else', (
    tester,
  ) async {
    final service = await _openSheet(
      tester,
      (context, ref) => showAddEditTodoSheet(context, ref),
    );
    await tester.enterText(find.byType(TextField).first, '운동');
    await tester.tap(find.text('추가'));
    await tester.pump();
    await _closeByHand(tester, service);
    expect(find.text('열기'), findsOneWidget);
  });

  testWidgets('a deleted todo closes its own sheet and nothing else', (
    tester,
  ) async {
    final service = await _openSheet(
      tester,
      (context, ref) => showAddEditTodoSheet(context, ref, existing: _todo),
    );
    await tester.tap(find.byTooltip('삭제'));
    await tester.pump();
    await _closeByHand(tester, service);
    expect(find.text('열기'), findsOneWidget);
  });

  // The three buttons at the foot of an Android screen lie over the app.
  for (final (name, open) in [
    ('todo', (BuildContext c, WidgetRef ref) => showAddEditTodoSheet(c, ref)),
    ('category', (BuildContext c, WidgetRef _) => showManageCategoriesSheet(c)),
    ('habit', (BuildContext c, WidgetRef _) => showManageHabitsSheet(c)),
  ]) {
    testWidgets("the $name sheet's button stays clear of the phone's own "
        'bottom bar', (tester) async {
      tester.view.padding = tester.view.viewPadding = const FakeViewPadding(
        bottom: 48,
      );
      await _openSheet(tester, open);
      final button = tester.getRect(find.byType(FilledButton).last);
      expect(button.bottom, lessThanOrEqualTo(900 - 48));
    });
  }

  testWidgets("the bar for picked todos stays clear of the phone's own bottom "
      'bar', (tester) async {
    tester.view.padding = tester.view.viewPadding = const FakeViewPadding(
      bottom: 48,
    );
    await _openSheet(tester, (context, ref) {
      ref.read(selectedTodoIdsProvider.notifier).state = {'t'};
      showModalBottomSheet<void>(
        context: context,
        builder: (_) => TodoSelectionBar(day: DateTime(2026, 12, 27)),
      );
    });
    final close = tester.getRect(find.byTooltip('선택 해제'));
    expect(close.bottom, lessThanOrEqualTo(900 - 48));
  });
}
