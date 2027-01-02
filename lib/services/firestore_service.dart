import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';

import '../models/category.dart';
import '../models/chat_message.dart';
import '../models/dday.dart';
import '../models/diary_entry.dart';
import '../models/diary_group.dart';
import '../models/group_chat.dart';
import '../models/habit.dart';
import '../models/habit_log.dart';
import '../models/shared_diary_entry.dart';
import '../models/todo_item.dart';
import '../providers/providers.dart' show dateKeyFor;

class FirestoreService {
  final FirebaseFirestore _db = FirebaseFirestore.instance;
  final String uid;

  FirestoreService(this.uid);

  CollectionReference<Map<String, dynamic>> get _categories =>
      _db.collection('users').doc(uid).collection('categories');

  CollectionReference<Map<String, dynamic>> get _todos =>
      _db.collection('users').doc(uid).collection('todos');

  CollectionReference<Map<String, dynamic>> get _diary =>
      _db.collection('users').doc(uid).collection('diary');

  CollectionReference<Map<String, dynamic>> get _habits =>
      _db.collection('users').doc(uid).collection('habits');

  CollectionReference<Map<String, dynamic>> get _habitLogs =>
      _db.collection('users').doc(uid).collection('habit_logs');

  DocumentReference<Map<String, dynamic>> get _profile =>
      _db.collection('users').doc(uid);

  Stream<List<TodoCategory>> watchCategories() {
    return _categories
        .orderBy('order')
        .snapshots()
        .map((snap) => snap.docs.map(TodoCategory.fromFirestore).toList());
  }

  Stream<List<TodoItem>> watchTodos() {
    return _todos
        .orderBy('order')
        .snapshots()
        .map(
          (snap) =>
              expandRepeats(snap.docs.map(TodoItem.fromFirestore).toList()),
        );
  }

  Future<void> addCategory(TodoCategory category) {
    return _categories.doc(category.id).set(category.toFirestore());
  }

  Future<void> updateCategory(TodoCategory category) {
    return _categories.doc(category.id).update(category.toFirestore());
  }

  /// Updates the category's privacy and cascades the denormalized
  /// `categoryIsPrivate` flag onto every todo currently under it. Todos made
  /// private on their own stay hidden when the category goes public.
  Future<void> setCategoryPrivate(String categoryId, bool isPrivate) async {
    final batch = _db.batch();
    batch.update(_categories.doc(categoryId), {'isPrivate': isPrivate});
    final affected = await _todos
        .where('categoryId', isEqualTo: categoryId)
        .get();
    for (final doc in affected.docs) {
      batch.update(doc.reference, {
        'categoryIsPrivate': isPrivate || doc.data()['isPrivate'] == true,
      });
    }
    await batch.commit();
  }

  /// Persists a new drag-and-drop order for all categories.
  Future<void> reorderCategories(List<String> orderedIds) async {
    final batch = _db.batch();
    for (var i = 0; i < orderedIds.length; i++) {
      batch.update(_categories.doc(orderedIds[i]), {'order': i});
    }
    await batch.commit();
  }

  Future<void> deleteCategory(String categoryId) async {
    final batch = _db.batch();
    batch.delete(_categories.doc(categoryId));
    final affected = await _todos
        .where('categoryId', isEqualTo: categoryId)
        .get();
    for (final doc in affected.docs) {
      batch.update(doc.reference, {
        'categoryId': null,
        'categoryIsPrivate': doc.data()['isPrivate'] == true,
      });
    }
    await batch.commit();
  }

  /// One-time self-heal for todos written before `categoryIsPrivate` existed
  /// (or left stale by a category-privacy change made outside the app).
  Future<void> backfillTodoCategoryPrivacy() async {
    final categoriesSnap = await _categories.get();
    final privacyById = {
      for (final doc in categoriesSnap.docs)
        doc.id: doc.data()['isPrivate'] as bool? ?? false,
    };
    final todosSnap = await _todos.get();
    final batch = _db.batch();
    var hasChanges = false;
    for (final doc in todosSnap.docs) {
      final data = doc.data();
      final categoryId = data['categoryId'] as String?;
      final expected =
          data['isPrivate'] == true ||
          (categoryId != null && (privacyById[categoryId] ?? false));
      final current = data['categoryIsPrivate'] as bool?;
      if (current != expected) {
        batch.update(doc.reference, {'categoryIsPrivate': expected});
        hasChanges = true;
      }
    }
    if (hasChanges) await batch.commit();
  }

  /// One-time self-heal for accounts whose nickname only ever made it into
  /// Firebase Auth's displayName (e.g. signed up before `saveProfile` was
  /// wired into signup) - friend/chat/diary features read the Firestore
  /// copy, so without this they fall back to showing a raw uid.
  Future<void> backfillNicknameFromAuth(String? authDisplayName) async {
    final trimmed = authDisplayName?.trim();
    if (trimmed == null || trimmed.isEmpty) return;
    final doc = await _profile.get();
    final existing = (doc.data()?['nickname'] as String?)?.trim();
    if (existing == null || existing.isEmpty) {
      await saveProfile(nickname: trimmed);
    }
  }

  Future<void> addTodo(TodoItem todo) {
    return _todos.doc(todo.id).set(todo.toFirestore());
  }

  /// Adds many at once. A batch holds at most 500 writes.
  Future<void> addTodos(List<TodoItem> todos) async {
    for (var i = 0; i < todos.length; i += 500) {
      final batch = _db.batch();
      for (final t in todos.skip(i).take(500)) {
        batch.set(_todos.doc(t.id), t.toFirestore());
      }
      await batch.commit();
    }
  }

  /// Rewrites only the title and memo of todos, by id.
  Future<void> retitleTodos(
    Map<String, ({String title, String? note})> texts,
  ) async {
    final entries = texts.entries.toList();
    for (var i = 0; i < entries.length; i += 500) {
      final batch = _db.batch();
      for (final MapEntry(:key, :value) in entries.skip(i).take(500)) {
        batch.update(_todos.doc(key), {
          'title': value.title,
          'note': value.note,
        });
      }
      await batch.commit();
    }
  }

  Future<void> updateTodo(TodoItem todo) {
    return _todos.doc(todo.id).update(todo.toFirestore());
  }

  Future<void> deleteTodo(String todoId) {
    return _todos.doc(todoId).delete();
  }

  /// Puts todos in 보관함: with no day they show up nowhere until taken
  /// out again.
  Future<void> archiveTodos(Iterable<String> todoIds) {
    final batch = _db.batch();
    for (final id in todoIds) {
      batch.update(_todos.doc(id), {'dueDate': null});
    }
    return batch.commit();
  }

  /// Takes todos out of 보관함 onto [day], to be done again.
  Future<void> unarchiveTodos(Iterable<String> todoIds, DateTime day) {
    final due = Timestamp.fromDate(DateTime(day.year, day.month, day.day));
    final batch = _db.batch();
    for (final id in todoIds) {
      batch.update(_todos.doc(id), {'dueDate': due, 'isDone': false});
    }
    return batch.commit();
  }

  /// Moves one-day todos onto [day], done or not as they were.
  Future<void> moveTodosToDay(Iterable<String> todoIds, DateTime day) {
    final due = Timestamp.fromDate(DateTime(day.year, day.month, day.day));
    final batch = _db.batch();
    for (final id in todoIds) {
      batch.update(_todos.doc(id), {'dueDate': due});
    }
    return batch.commit();
  }

  Future<void> deleteTodos(Iterable<String> todoIds) async {
    final ids = todoIds.toList();
    for (var i = 0; i < ids.length; i += 500) {
      final batch = _db.batch();
      for (final id in ids.skip(i).take(500)) {
        batch.delete(_todos.doc(id));
      }
      await batch.commit();
    }
  }

  /// Checks [todo] off on its day, noting when, so checked-off todos list
  /// in that order. A repeating todo keeps one done state (and time) per
  /// day, so only that day's key goes in or out.
  Future<void> setDone(TodoItem todo, bool isDone) {
    // The device's clock: a server timestamp reads null until the write
    // lands, which would make the row jump.
    final now = Timestamp.fromDate(DateTime.now());
    if (!todo.isRepeating) {
      return _todos.doc(todo.id).update({
        'isDone': isDone,
        if (isDone) 'doneAt': now,
      });
    }
    return setDaysDone(todo.id, [dateKeyFor(todo.dueDate!)], isDone);
  }

  /// [setDone] for many at once, all or none. Checked off together, they
  /// keep the order they're given in.
  Future<void> setTodosDone(List<TodoItem> todos, bool isDone) {
    final now = DateTime.now();
    final batch = _db.batch();
    for (final (i, t) in todos.indexed) {
      final at = Timestamp.fromDate(now.add(Duration(milliseconds: i)));
      final key = t.isRepeating ? dateKeyFor(t.dueDate!) : null;
      batch.update(_todos.doc(t.id), {
        if (key == null) ...{
          'isDone': isDone,
          if (isDone) 'doneAt': at,
        } else ...{
          'doneDates': isDone
              ? FieldValue.arrayUnion([key])
              : FieldValue.arrayRemove([key]),
          if (isDone) 'doneTimes.$key': at,
        },
      });
    }
    return batch.commit();
  }

  /// Checks several days ([dateKeyFor] keys) of one repeating todo off, or
  /// takes those checks off again.
  Future<void> setDaysDone(String todoId, List<String> keys, bool isDone) {
    final now = Timestamp.fromDate(DateTime.now());
    return _todos.doc(todoId).update({
      'doneDates': isDone
          ? FieldValue.arrayUnion(keys)
          : FieldValue.arrayRemove(keys),
      if (isDone)
        for (final key in keys) 'doneTimes.$key': now,
    });
  }

  /// Takes a repeating todo off [day] only; the other days stay.
  Future<void> skipRepeatOn(String todoId, DateTime day) {
    return _todos.doc(todoId).update({
      'skipDates': FieldValue.arrayUnion([dateKeyFor(day)]),
    });
  }

  /// Ends a repeating todo before [day], keeping the days already past.
  /// Ending it on or before its first day just deletes it.
  Future<void> endRepeatBefore(TodoItem todo, DateTime day) {
    final start = todo.seriesStart ?? todo.dueDate!;
    final lastDay = DateTime(day.year, day.month, day.day - 1);
    if (lastDay.isBefore(DateTime(start.year, start.month, start.day))) {
      return deleteTodo(todo.id);
    }
    return _todos.doc(todo.id).update({
      'repeatEnd': Timestamp.fromDate(lastDay),
    });
  }

  /// Reassigns [todoId] to [categoryId] and rewrites the `order` of every
  /// todo in [destination] (which must include [todoId] at its new position)
  /// to match that list's order - and, where checked-off ones would
  /// otherwise sort back, their done times.
  Future<void> moveTodo({
    required String todoId,
    required String? categoryId,
    required bool categoryIsPrivate,
    required List<TodoItem> destination,
  }) async {
    final batch = _db.batch();
    final doneAts = placeDone(destination);
    for (final (i, t) in destination.indexed) {
      final data = <String, dynamic>{'order': i};
      if (t.id == todoId) {
        data['categoryId'] = categoryId;
        data['categoryIsPrivate'] = categoryIsPrivate;
      }
      if (doneAts[t.id] case final at?) {
        final field = t.isRepeating
            ? 'doneTimes.${dateKeyFor(t.dueDate!)}'
            : 'doneAt';
        data[field] = Timestamp.fromDate(at);
      }
      batch.update(_todos.doc(t.id), data);
    }
    await batch.commit();
  }

  Stream<DiaryEntry?> watchDiaryEntry(String dateKey) {
    return _diary
        .doc(dateKey)
        .snapshots()
        .map((doc) => doc.exists ? DiaryEntry.fromFirestore(doc) : null);
  }

  /// Date keys of the entries in [entries] that actually have text - clearing
  /// a diary saves '' rather than deleting the doc.
  Stream<Set<String>> _datesWithContent(
    CollectionReference<Map<String, dynamic>> entries,
  ) => entries.snapshots().map(
    (snap) => {
      for (final doc in snap.docs)
        if (((doc.data()['content'] as String?) ?? '').trim().isNotEmpty)
          doc.id,
    },
  );

  Stream<Set<String>> watchDiaryDates() => _datesWithContent(_diary);

  Stream<Set<String>> watchSharedDiaryDates(String otherUid) =>
      _datesWithContent(_sharedDiaryEntries(otherUid));

  Stream<Set<String>> watchDiaryGroupDates(String groupId) =>
      _datesWithContent(_diaryGroupEntries(groupId));

  Future<void> saveDiaryEntry(String dateKey, String content) {
    return _diary.doc(dateKey).set({
      'content': content,
      'updatedAt': Timestamp.fromDate(DateTime.now()),
    }, SetOptions(merge: true));
  }

  /// The two participants' uids, sorted so both sides derive the same id
  /// for their shared diary regardless of who started it.
  String sharedDiaryId(String otherUid) {
    final ids = [uid, otherUid]..sort();
    return ids.join('_');
  }

  CollectionReference<Map<String, dynamic>> _sharedDiaryEntries(
    String otherUid,
  ) => _db
      .collection('sharedDiaries')
      .doc(sharedDiaryId(otherUid))
      .collection('entries');

  Stream<SharedDiaryEntry?> watchSharedDiaryEntry(
    String otherUid,
    String dateKey,
  ) {
    return _sharedDiaryEntries(otherUid)
        .doc(dateKey)
        .snapshots()
        .map((doc) => doc.exists ? SharedDiaryEntry.fromFirestore(doc) : null);
  }

  Future<void> saveSharedDiaryEntry(
    String otherUid,
    String dateKey,
    String content,
    List<DiarySegment> segments,
  ) {
    return _sharedDiaryEntries(otherUid).doc(dateKey).set({
      'content': content,
      'updatedAt': Timestamp.fromDate(DateTime.now()),
      'updatedBy': uid,
      'segments': segments.map((s) => s.toMap()).toList(),
    }, SetOptions(merge: true));
  }

  /// Date keys (sorted) of shared entries [otherUid] edited after I last
  /// saw them, across every date.
  Stream<List<String>> watchUnseenSharedDiaryDates(String otherUid) {
    return _sharedDiaryEntries(otherUid)
        .where('updatedBy', isEqualTo: otherUid)
        .snapshots()
        .map(
          (snap) => [
            for (final doc in snap.docs)
              if (SharedDiaryEntry.fromFirestore(doc).hasUnseenEditFor(uid))
                doc.id,
          ]..sort(),
        );
  }

  /// Records that I've seen the edit made at [editedAt] (the entry's own
  /// updatedAt, so it compares exactly regardless of either device's clock).
  Future<void> markSharedDiarySeen(
    String otherUid,
    String dateKey,
    DateTime editedAt,
  ) {
    return _sharedDiaryEntries(otherUid).doc(dateKey).set({
      'seenAt': {uid: Timestamp.fromDate(editedAt)},
    }, SetOptions(merge: true));
  }

  // A multi-member exchange diary - separate top-level collection like
  // groupChats, for the same reason: no fixed pairId to key a doc off of.
  DocumentReference<Map<String, dynamic>> _diaryGroupDoc(String groupId) =>
      _db.collection('diaryGroups').doc(groupId);

  CollectionReference<Map<String, dynamic>> _diaryGroupEntries(
    String groupId,
  ) => _diaryGroupDoc(groupId).collection('entries');

  Future<String> createDiaryGroup({
    required List<String> memberUids,
    String? name,
  }) async {
    final doc = await _db.collection('diaryGroups').add({
      'name': name,
      'members': [uid, ...memberUids],
      'createdBy': uid,
      'createdAt': Timestamp.fromDate(DateTime.now()),
    });
    return doc.id;
  }

  Stream<List<DiaryGroup>> watchMyDiaryGroups() {
    return _db
        .collection('diaryGroups')
        .where('members', arrayContains: uid)
        .snapshots()
        .map((snap) => snap.docs.map(DiaryGroup.fromFirestore).toList());
  }

  Future<void> leaveDiaryGroup(String groupId) {
    return _diaryGroupDoc(groupId).update({
      'members': FieldValue.arrayRemove([uid]),
    });
  }

  Stream<SharedDiaryEntry?> watchDiaryGroupEntry(
    String groupId,
    String dateKey,
  ) {
    return _diaryGroupEntries(groupId)
        .doc(dateKey)
        .snapshots()
        .map((doc) => doc.exists ? SharedDiaryEntry.fromFirestore(doc) : null);
  }

  Future<void> saveDiaryGroupEntry(
    String groupId,
    String dateKey,
    String content,
    List<DiarySegment> segments,
  ) {
    return _diaryGroupEntries(groupId).doc(dateKey).set({
      'content': content,
      'updatedAt': Timestamp.fromDate(DateTime.now()),
      'updatedBy': uid,
      'segments': segments.map((s) => s.toMap()).toList(),
    }, SetOptions(merge: true));
  }

  /// Date keys (sorted) of group entries edited by someone else after I
  /// last saw them, across every date.
  Stream<List<String>> watchUnseenDiaryGroupDates(String groupId) {
    return _diaryGroupEntries(groupId).snapshots().map(
      (snap) => [
        for (final doc in snap.docs)
          if (SharedDiaryEntry.fromFirestore(doc).hasUnseenEditFor(uid)) doc.id,
      ]..sort(),
    );
  }

  Future<void> markDiaryGroupSeen(
    String groupId,
    String dateKey,
    DateTime editedAt,
  ) {
    return _diaryGroupEntries(groupId).doc(dateKey).set({
      'seenAt': {uid: Timestamp.fromDate(editedAt)},
    }, SetOptions(merge: true));
  }

  // Same pair id as the shared diary - one deterministic 1:1 space per
  // friend pair, just a different subcollection under it.
  DocumentReference<Map<String, dynamic>> _chatDoc(String otherUid) =>
      _db.collection('chats').doc(sharedDiaryId(otherUid));

  CollectionReference<Map<String, dynamic>> _chatMessages(String otherUid) =>
      _chatDoc(otherUid).collection('messages');

  /// Per-user last-read timestamp for this chat, keyed by uid so both
  /// sides' read state lives on the same doc without clobbering each other.
  Stream<DateTime?> watchChatLastRead(String otherUid) {
    return _chatDoc(otherUid).snapshots().where(_knownDoc).map((doc) {
      final lastRead = doc.data()?['lastRead'] as Map<String, dynamic>?;
      return (lastRead?[uid] as Timestamp?)?.toDate();
    });
  }

  /// False for a cache snapshot of a doc the cache never held: it may well
  /// exist on the server, so "missing" there would read as "never read".
  static bool _knownDoc(DocumentSnapshot<Map<String, dynamic>> doc) =>
      doc.exists || !doc.metadata.isFromCache;

  Future<void> markChatRead(String otherUid) {
    return _chatDoc(otherUid).set({
      'lastRead': {uid: Timestamp.fromDate(DateTime.now())},
    }, SetOptions(merge: true));
  }

  /// The other side's last-read timestamp, so a sent message can show a
  /// "읽음" receipt once they've caught up to it.
  Stream<DateTime?> watchFriendLastRead(String otherUid) {
    return _chatDoc(otherUid).snapshots().map((doc) {
      final lastRead = doc.data()?['lastRead'] as Map<String, dynamic>?;
      return (lastRead?[otherUid] as Timestamp?)?.toDate();
    });
  }

  Stream<List<ChatMessage>> watchChatMessages(String otherUid) {
    return _chatMessages(otherUid)
        .orderBy('createdAt')
        .snapshots()
        .map((snap) => snap.docs.map(ChatMessage.fromFirestore).toList());
  }

  Future<void> sendChatMessage(
    String otherUid,
    String text, {
    String? imageBase64,
    String? replyToId,
  }) {
    return _chatMessages(otherUid).add({
      'senderUid': uid,
      'text': text,
      'imageBase64': ?imageBase64,
      'replyToId': ?replyToId,
      'createdAt': Timestamp.fromDate(DateTime.now()),
    });
  }

  Future<void> updateChatMessage(
    String otherUid,
    String messageId,
    String text,
  ) {
    return _chatMessages(otherUid).doc(messageId).update({
      'text': text,
      'editedAt': Timestamp.fromDate(DateTime.now()),
    });
  }

  Future<void> deleteChatMessage(String otherUid, String messageId) {
    return _chatMessages(otherUid).doc(messageId).delete();
  }

  // ---- Group chats (separate collection: pair chats key security rules
  // off pairId.split('_'), which a multi-member group id can't satisfy).

  DocumentReference<Map<String, dynamic>> _groupChatDoc(String groupId) =>
      _db.collection('groupChats').doc(groupId);

  CollectionReference<Map<String, dynamic>> _groupMessages(String groupId) =>
      _groupChatDoc(groupId).collection('messages');

  Future<String> createGroupChat({
    required List<String> memberUids,
    String? name,
  }) async {
    final doc = await _db.collection('groupChats').add({
      'name': name,
      'members': [uid, ...memberUids],
      'createdBy': uid,
      'createdAt': Timestamp.fromDate(DateTime.now()),
    });
    return doc.id;
  }

  Stream<List<GroupChat>> watchMyGroupChats() {
    return _db
        .collection('groupChats')
        .where('members', arrayContains: uid)
        .snapshots()
        .map((snap) => snap.docs.map(GroupChat.fromFirestore).toList());
  }

  /// Empty or null goes back to the default title (the members' names).
  Future<void> renameGroupChat(String groupId, String? name) {
    final trimmed = name?.trim();
    return _groupChatDoc(
      groupId,
    ).update({'name': (trimmed == null || trimmed.isEmpty) ? null : trimmed});
  }

  Future<void> leaveGroupChat(String groupId) {
    return _groupChatDoc(groupId).update({
      'members': FieldValue.arrayRemove([uid]),
    });
  }

  Stream<Map<String, DateTime>> watchGroupLastRead(String groupId) {
    return _groupChatDoc(groupId).snapshots().where(_knownDoc).map((doc) {
      final lastRead = doc.data()?['lastRead'] as Map<String, dynamic>?;
      if (lastRead == null) return const {};
      return lastRead.map((k, v) => MapEntry(k, (v as Timestamp).toDate()));
    });
  }

  Future<void> markGroupRead(String groupId) {
    return _groupChatDoc(groupId).set({
      'lastRead': {uid: Timestamp.fromDate(DateTime.now())},
    }, SetOptions(merge: true));
  }

  Stream<List<ChatMessage>> watchGroupMessages(String groupId) {
    return _groupMessages(groupId)
        .orderBy('createdAt')
        .snapshots()
        .map((snap) => snap.docs.map(ChatMessage.fromFirestore).toList());
  }

  Future<void> sendGroupMessage(
    String groupId,
    String text, {
    String? imageBase64,
    String? replyToId,
  }) {
    return _groupMessages(groupId).add({
      'senderUid': uid,
      'text': text,
      'imageBase64': ?imageBase64,
      'replyToId': ?replyToId,
      'createdAt': Timestamp.fromDate(DateTime.now()),
    });
  }

  Future<void> updateGroupMessage(
    String groupId,
    String messageId,
    String text,
  ) {
    return _groupMessages(groupId).doc(messageId).update({
      'text': text,
      'editedAt': Timestamp.fromDate(DateTime.now()),
    });
  }

  Future<void> deleteGroupMessage(String groupId, String messageId) {
    return _groupMessages(groupId).doc(messageId).delete();
  }

  Stream<List<Habit>> watchHabits() {
    return _habits
        .orderBy('order')
        .snapshots()
        .map((snap) => snap.docs.map(Habit.fromFirestore).toList());
  }

  Future<void> addHabit(Habit habit) {
    return _habits.doc(habit.id).set(habit.toFirestore());
  }

  Future<void> updateHabit(Habit habit) {
    return _habits.doc(habit.id).update(habit.toFirestore());
  }

  Future<void> deleteHabit(String habitId) {
    return _habits.doc(habitId).delete();
  }

  Stream<List<HabitLog>> watchHabitLogs() {
    return _habitLogs.snapshots().map(
      (snap) => snap.docs.map(HabitLog.fromFirestore).toList(),
    );
  }

  Future<void> setHabitLog({
    required String habitId,
    required String dateKey,
    required bool completed,
  }) {
    final docId = '${habitId}_$dateKey';
    if (completed) {
      return _habitLogs.doc(docId).set({
        'habitId': habitId,
        'dateKey': dateKey,
      });
    }
    return _habitLogs.doc(docId).delete();
  }

  Stream<Map<String, dynamic>?> watchProfile() {
    return _profile.snapshots().map((doc) => doc.data());
  }

  Future<void> saveProfile({
    String? nickname,
    String? bio,
    String? photoBase64,
  }) async {
    final data = <String, dynamic>{};
    if (nickname != null) data['nickname'] = nickname;
    if (bio != null) data['bio'] = bio;
    if (photoBase64 != null) data['photoBase64'] = photoBase64;
    await _profile.set(data, SetOptions(merge: true));
    if (nickname != null) {
      // Search by nickname reads the public ID card, so keep it in step.
      final handle = (await _profile.get()).data()?['handle'] as String?;
      if (handle != null) {
        await _handles.doc(handle).update({'nickname': nickname});
      }
    }
  }

  /// `handles/{id}` is the public card someone finds me by: one doc per
  /// ID, so an ID taken by anyone else can't be created again (the rules
  /// only let the owner change or delete it).
  CollectionReference<Map<String, dynamic>> get _handles =>
      _db.collection('handles');

  /// Takes [handle] as my ID, giving up [oldHandle]. False if it's
  /// someone else's.
  Future<bool> claimHandle(
    String handle, {
    String? oldHandle,
    required String nickname,
  }) {
    final ref = _handles.doc(handle);
    return _db.runTransaction((tx) async {
      final existing = await tx.get(ref);
      if (existing.exists && existing.data()?['uid'] != uid) return false;
      tx.set(ref, {'uid': uid, 'handle': handle, 'nickname': nickname});
      if (oldHandle != null && oldHandle != handle) {
        tx.delete(_handles.doc(oldHandle));
      }
      tx.set(_profile, {'handle': handle}, SetOptions(merge: true));
      return true;
    });
  }

  /// IDs starting with [query], plus anyone whose nickname is exactly it.
  /// Only people who made an ID can be found.
  Future<List<FoundPerson>> searchPeople(String query) async {
    final q = query.trim();
    if (q.isEmpty) return const [];
    final id = q.toLowerCase().replaceFirst('@', '');
    final results = await Future.wait([
      _handles
          .where('handle', isGreaterThanOrEqualTo: id)
          .where('handle', isLessThan: '$id')
          .limit(10)
          .get(),
      _handles.where('nickname', isEqualTo: q).limit(10).get(),
    ]);
    final byUid = <String, FoundPerson>{};
    for (final doc in [...results[0].docs, ...results[1].docs]) {
      final data = doc.data();
      final personUid = data['uid'] as String?;
      if (personUid == null || personUid == uid) continue;
      byUid[personUid] = FoundPerson(
        uid: personUid,
        handle: data['handle'] as String? ?? doc.id,
        nickname: data['nickname'] as String? ?? '',
      );
    }
    return byUid.values.toList();
  }

  /// [personUid]'s public ID card, if they made one: names someone I asked,
  /// whose profile stays closed until they accept.
  Future<FoundPerson?> findPerson(String personUid) async {
    final snap = await _handles
        .where('uid', isEqualTo: personUid)
        .limit(1)
        .get();
    if (snap.docs.isEmpty) return null;
    final doc = snap.docs.first;
    return FoundPerson(
      uid: personUid,
      handle: doc.data()['handle'] as String? ?? doc.id,
      nickname: doc.data()['nickname'] as String? ?? '',
    );
  }

  Future<void> saveThemeMode(String themeMode) {
    return _profile.set({'themeMode': themeMode}, SetOptions(merge: true));
  }

  /// Writes the whole D-day list, retiring the old single-D-day fields.
  Future<void> saveDdays(List<Dday> ddays) {
    return _profile.set({
      'ddays': [for (final d in ddays) d.toMap()],
      'ddayLabel': FieldValue.delete(),
      'ddayDate': FieldValue.delete(),
    }, SetOptions(merge: true));
  }

  CollectionReference<Map<String, dynamic>> get _following =>
      _db.collection('users').doc(uid).collection('following');

  CollectionReference<Map<String, dynamic>> get _followers =>
      _db.collection('users').doc(uid).collection('followers');

  /// My friends and friend requests. Adding someone puts them in my own
  /// `following` (only I can write it, and it's what lets them read my
  /// things) and me in their `followers`, the inbox of who added them.
  /// Both of us added: friends. Only they did: a request to me. Only I did:
  /// my request, waiting on them.
  Stream<FriendLists> watchFriendLists() {
    Stream<List<String>> ids(CollectionReference<Map<String, dynamic>> col) =>
        col.snapshots().map((snap) => [for (final d in snap.docs) d.id]);
    return friendListsFrom(ids(_following), ids(_followers));
  }

  /// Adds [targetUid] on my side: a friend request, or the accept if they
  /// already added me. Their side is theirs to write, so a code alone
  /// never makes anyone my friend.
  Future<void> followUser(String targetUid) async {
    final now = Timestamp.fromDate(DateTime.now());
    final batch = _db.batch();
    batch.set(_following.doc(targetUid), {'addedAt': now});
    batch.set(
      _db.collection('users').doc(targetUid).collection('followers').doc(uid),
      {'addedAt': now},
    );
    await batch.commit();
  }

  /// Unfriends, declines a request or cancels mine: clears both sides
  /// (the rules let each of us delete the docs that name us).
  Future<void> unfollowUser(String targetUid) async {
    final targetDoc = _db.collection('users').doc(targetUid);
    final batch = _db.batch();
    batch.delete(_following.doc(targetUid));
    batch.delete(_followers.doc(targetUid));
    batch.delete(targetDoc.collection('following').doc(uid));
    batch.delete(targetDoc.collection('followers').doc(uid));
    await batch.commit();
  }

  Stream<Map<String, dynamic>?> watchFriendProfile(String friendUid) {
    return _db
        .collection('users')
        .doc(friendUid)
        .snapshots()
        .map((doc) => doc.data());
  }

  /// A Firestore list query fails entirely if even one document it could
  /// match would be denied by the security rules. `categoryIsPrivate` is
  /// denormalized onto each todo precisely so this query can filter on the
  /// todo itself instead of needing (unreadable) access to private
  /// category documents to know which ones to exclude.
  Stream<List<TodoItem>> watchFriendTodos(String friendUid) {
    return _db
        .collection('users')
        .doc(friendUid)
        .collection('todos')
        .where('categoryIsPrivate', isEqualTo: false)
        .snapshots()
        .map(
          (snap) =>
              expandRepeats(snap.docs.map(TodoItem.fromFirestore).toList()),
        );
  }

  Stream<List<TodoCategory>> watchFriendCategories(String friendUid) {
    return _db
        .collection('users')
        .doc(friendUid)
        .collection('categories')
        .where('isPrivate', isEqualTo: false)
        .orderBy('order')
        .snapshots()
        .map((snap) => snap.docs.map(TodoCategory.fromFirestore).toList());
  }
}

/// Uids from [FirestoreService.watchFriendLists].
typedef FriendLists = ({
  List<String> friends,
  List<String> incoming,
  List<String> outgoing,
});

/// Sorts who I added ([following]) and who added me ([followers]): both is
/// a friend, only theirs a request to me, only mine a request of mine.
/// Emits once both have arrived, then on every change to either.
Stream<FriendLists> friendListsFrom(
  Stream<List<String>> following,
  Stream<List<String>> followers,
) {
  List<String>? mine, theirs;
  final out = StreamController<FriendLists>();
  void emit() {
    final (m, t) = (mine, theirs);
    if (m == null || t == null) return;
    out.add((
      friends: [
        for (final id in m)
          if (t.contains(id)) id,
      ],
      incoming: [
        for (final id in t)
          if (!m.contains(id)) id,
      ],
      outgoing: [
        for (final id in m)
          if (!t.contains(id)) id,
      ],
    ));
  }

  final subs = <StreamSubscription<Object?>>[];
  out.onListen = () => subs.addAll([
    following.listen((ids) {
      mine = ids;
      emit();
    }, onError: out.addError),
    followers.listen((ids) {
      theirs = ids;
      emit();
    }, onError: out.addError),
  ]);
  out.onCancel = () => Future.wait([for (final sub in subs) sub.cancel()]);
  return out.stream;
}

/// Someone found by [FirestoreService.searchPeople].
class FoundPerson {
  final String uid;
  final String handle;
  final String nickname;

  const FoundPerson({
    required this.uid,
    required this.handle,
    required this.nickname,
  });
}

/// An ID as stored: lower case, no '@'. Null if it isn't 3-20 of a-z, 0-9,
/// '.' or '_' (the same check the Firestore rules make).
String? normalizeHandle(String typed) {
  final handle = typed.trim().toLowerCase().replaceFirst(RegExp('^@'), '');
  return RegExp(r'^[a-z0-9._]{3,20}$').hasMatch(handle) ? handle : null;
}
