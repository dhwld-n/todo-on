import 'dart:async';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:todo_on/providers/providers.dart';
import 'package:todo_on/services/firestore_service.dart';
import 'package:todo_on/widgets/friends_pane.dart';

class _Me extends Fake implements User {
  @override
  String get uid => 'me';
}

/// IDs held by everyone, like the `handles` collection.
class _FakePeople extends Fake implements FirestoreService {
  final handles = <String, FoundPerson>{
    'garam': const FoundPerson(uid: 'u_garam', handle: 'garam', nickname: '가람'),
    'garam.k': const FoundPerson(
      uid: 'u_garamk',
      handle: 'garam.k',
      nickname: '김가람',
    ),
    'sora': const FoundPerson(uid: 'u_sora', handle: 'sora', nickname: '소라'),
  };
  final profile = StreamController<Map<String, dynamic>?>.broadcast();
  final followed = <String>[];
  final unfollowed = <String>[];

  @override
  Future<bool> claimHandle(
    String handle, {
    String? oldHandle,
    required String nickname,
  }) async {
    final holder = handles[handle];
    if (holder != null && holder.uid != 'me') return false;
    handles.remove(oldHandle);
    handles[handle] = FoundPerson(
      uid: 'me',
      handle: handle,
      nickname: nickname,
    );
    profile.add({'nickname': nickname, 'handle': handle});
    return true;
  }

  @override
  Future<List<FoundPerson>> searchPeople(String query) async => [
    for (final p in handles.values)
      if (p.uid != 'me' &&
          (p.handle.startsWith(query.toLowerCase()) || p.nickname == query))
        p,
  ];

  @override
  Future<void> followUser(String targetUid) async => followed.add(targetUid);

  @override
  Future<void> unfollowUser(String targetUid) async =>
      unfollowed.add(targetUid);

  @override
  Future<FoundPerson?> findPerson(String personUid) async =>
      handles.values.where((p) => p.uid == personUid).firstOrNull;
}

/// Profiles I can read: friends, and people who asked me.
const _profiles = {
  'u_sora': {'nickname': '소라'},
  'u_garam': {'nickname': '가람', 'handle': 'garam'},
  'u_garamk': {'nickname': '김가람', 'handle': 'garam.k'},
};

Future<_FakePeople> _pump(
  WidgetTester tester, {
  String? myHandle,
  FriendLists lists = const (friends: ['u_sora'], incoming: [], outgoing: []),
  Widget pane = const AddFriendPane(),
}) async {
  tester.view.physicalSize = const Size(500, 900);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final service = _FakePeople();
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        authStateProvider.overrideWith((ref) => Stream.value(_Me())),
        firestoreServiceProvider.overrideWithValue(service),
        profileDocProvider.overrideWith((ref) async* {
          yield {'nickname': '지우', 'handle': ?myHandle};
          yield* service.profile.stream;
        }),
        followingProvider.overrideWith((ref) => Stream.value(lists.friends)),
        friendListsProvider.overrideWith((ref) => Stream.value(lists)),
        friendProfileProvider.overrideWith(
          (ref, uid) => Stream.value(_profiles[uid]),
        ),
      ],
      child: MaterialApp(home: Scaffold(body: pane)),
    ),
  );
  await tester.pumpAndSettle();
  return service;
}

void main() {
  test('IDs are lower case, 3-20 of a-z 0-9 . _', () {
    expect(normalizeHandle(' @Jiwoo_01 '), 'jiwoo_01');
    expect(normalizeHandle('ab'), isNull);
    expect(normalizeHandle('지우'), isNull);
    expect(normalizeHandle('a' * 21), isNull);
    expect(normalizeHandle('ji woo'), isNull);
  });

  testWidgets('search by ID finds people and adds one as a friend', (
    tester,
  ) async {
    final service = await _pump(tester);
    await tester.enterText(find.byType(TextField), 'gar');
    await tester.tap(find.widgetWithText(FilledButton, '검색'));
    await tester.pumpAndSettle();

    expect(find.text('@garam'), findsOneWidget);
    expect(find.text('@garam.k'), findsOneWidget);
    await tester.tap(find.widgetWithText(FilledButton, '친구 요청').first);
    await tester.pumpAndSettle();
    expect(service.followed, ['u_garam']);
    expect(find.text('가람님에게 친구 요청을 보냈어요'), findsOneWidget);
  });

  testWidgets('search by exact nickname; a friend already shows as 친구', (
    tester,
  ) async {
    await _pump(tester);
    await tester.enterText(find.byType(TextField), '소라');
    await tester.tap(find.widgetWithText(FilledButton, '검색'));
    await tester.pumpAndSettle();
    expect(find.text('@sora'), findsOneWidget);
    expect(find.text('친구'), findsOneWidget);
    expect(find.widgetWithText(FilledButton, '친구 요청'), findsNothing);
  });

  testWidgets('nobody found says so', (tester) async {
    await _pump(tester);
    await tester.enterText(find.byType(TextField), 'nobody');
    await tester.tap(find.widgetWithText(FilledButton, '검색'));
    await tester.pumpAndSettle();
    expect(find.textContaining('찾는 사람이 없어요'), findsOneWidget);
  });

  testWidgets('the friend-code way is still there', (tester) async {
    await _pump(tester);
    await tester.tap(find.text('친구 코드'));
    await tester.pumpAndSettle();
    expect(find.text('내 친구 코드'), findsOneWidget);
    expect(find.text('me'), findsOneWidget);
    expect(find.text('코드로 친구 추가'), findsOneWidget);
    expect(find.text('친구 찾기'), findsNothing);
  });

  testWidgets('an ID someone else has is refused; a free one is mine', (
    tester,
  ) async {
    final service = await _pump(tester);
    await tester.tap(find.text('만들기'));
    await tester.pumpAndSettle();
    final field = find.descendant(
      of: find.byType(AlertDialog),
      matching: find.byType(TextField),
    );

    await tester.enterText(field, 'Garam');
    await tester.tap(find.text('저장'));
    await tester.pumpAndSettle();
    expect(find.text('이미 누가 쓰고 있는 아이디예요'), findsOneWidget);
    expect(service.handles['garam']!.uid, 'u_garam');

    await tester.enterText(field, 'x');
    await tester.tap(find.text('저장'));
    await tester.pumpAndSettle();
    expect(find.textContaining('3~20자'), findsOneWidget);

    await tester.enterText(field, 'Jiwoo');
    await tester.tap(find.text('저장'));
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsNothing);
    expect(service.handles['jiwoo']!.uid, 'me');
    expect(find.text('@jiwoo'), findsOneWidget);
    expect(find.text('바꾸기'), findsOneWidget);
  });

  test('a friend takes both sides; one side alone is a request', () async {
    final following = StreamController<List<String>>();
    final followers = StreamController<List<String>>();
    final seen = <FriendLists>[];
    final sub = friendListsFrom(
      following.stream,
      followers.stream,
    ).listen(seen.add);

    following.add(['u_sora', 'u_garam']);
    await Future<void>.delayed(Duration.zero);
    expect(seen, isEmpty, reason: 'waits for both lists');

    followers.add(['u_sora', 'u_mallory']);
    await Future<void>.delayed(Duration.zero);
    expect(seen.last.friends, ['u_sora']);
    expect(seen.last.incoming, ['u_mallory']);
    expect(seen.last.outgoing, ['u_garam']);

    followers.add(['u_sora', 'u_mallory', 'u_garam']);
    await Future<void>.delayed(Duration.zero);
    expect(seen.last.friends, ['u_sora', 'u_garam']);
    expect(seen.last.outgoing, isEmpty);

    await sub.cancel();
    expect(following.hasListener, isFalse);
    expect(followers.hasListener, isFalse);
  });

  testWidgets('a friend request waits above my friends: accept or decline', (
    tester,
  ) async {
    final service = await _pump(
      tester,
      pane: const FriendsPane(),
      lists: (
        friends: const ['u_sora'],
        incoming: const ['u_garam', 'u_garamk'],
        outgoing: const [],
      ),
    );
    expect(find.text('가람'), findsOneWidget);
    expect(find.text('@garam'), findsOneWidget);
    expect(
      tester.getTopLeft(find.text('받은 친구 요청')).dy,
      lessThan(tester.getTopLeft(find.text('내 친구')).dy),
    );
    expect(
      tester.getTopLeft(find.text('김가람')).dy,
      lessThan(tester.getTopLeft(find.text('소라')).dy),
    );

    await tester.tap(find.byTooltip('수락').first);
    await tester.tap(find.byTooltip('거절').last);
    await tester.pump();
    expect(service.followed, ['u_garam']);
    expect(service.unfollowed, ['u_garamk']);
  });

  testWidgets('no requests: just my friends, no request heading', (
    tester,
  ) async {
    await _pump(tester, pane: const FriendsPane());
    expect(find.text('받은 친구 요청'), findsNothing);
    expect(find.text('소라'), findsOneWidget);
    expect(find.byTooltip('친구 삭제'), findsOneWidget);
  });

  testWidgets('search shows who asked me and who I asked', (tester) async {
    final service = await _pump(
      tester,
      lists: (
        friends: const ['u_sora'],
        incoming: const ['u_garam'],
        outgoing: const ['u_garamk'],
      ),
    );
    await tester.enterText(find.byType(TextField), 'gar');
    await tester.tap(find.widgetWithText(FilledButton, '검색'));
    await tester.pumpAndSettle();

    final asked = find.ancestor(
      of: find.text('@garam.k').first,
      matching: find.byType(ListTile),
    );
    expect(
      find.descendant(of: asked, matching: find.text('요청됨')),
      findsOneWidget,
    );
    await tester.tap(find.widgetWithText(FilledButton, '수락'));
    await tester.pumpAndSettle();
    expect(service.followed, ['u_garam']);
    expect(find.text('가람님과 친구가 됐어요'), findsOneWidget);
  });

  testWidgets('requests I sent are listed, named, and can be taken back', (
    tester,
  ) async {
    final service = await _pump(
      tester,
      lists: (
        friends: const ['u_sora'],
        incoming: const [],
        outgoing: const ['u_garamk', 'u_nohandle'],
      ),
    );
    expect(find.text('보낸 요청'), findsOneWidget);
    expect(find.text('김가람'), findsOneWidget);
    expect(find.text('u_nohand'), findsOneWidget);

    await tester.tap(find.widgetWithText(TextButton, '취소').first);
    await tester.pump();
    expect(service.unfollowed, ['u_garamk']);
  });

  testWidgets("a code from someone who asked me accepts them", (tester) async {
    final service = await _pump(
      tester,
      lists: (
        friends: const [],
        incoming: const ['u_garam'],
        outgoing: const [],
      ),
    );
    await tester.tap(find.text('친구 코드'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'u_garam');
    await tester.tap(find.widgetWithText(FilledButton, '요청'));
    await tester.pumpAndSettle();
    expect(service.followed, ['u_garam']);
    expect(find.text('친구가 됐어요'), findsOneWidget);
  });
}
