import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:uuid/uuid.dart';

import '../models/category.dart';
import '../models/todo_item.dart';

const _channel = MethodChannel('todo_on/calendar');

/// Asks for the calendar permission if it isn't there yet.
Future<bool> askCalendarPermission() async =>
    await _channel.invokeMethod<bool>('askPermission') ?? false;

/// The app's page in the phone's settings, for a permission turned down.
Future<void> openCalendarPermissionSettings() =>
    _channel.invokeMethod<void>('openSettings');

class PhoneCalendar {
  final int id;
  final String name;

  /// False for holidays, birthdays and others nobody writes in by hand.
  final bool writable;

  const PhoneCalendar({
    required this.id,
    required this.name,
    required this.writable,
  });
}

/// One occurrence of an event on the phone, on the days it takes up.
class PhoneEvent {
  final int calendarId;
  final String title;
  final String? note;

  /// When it starts; midnight for an all-day one.
  final DateTime begin;
  final DateTime end;
  final DateTime lastDay;
  final bool allDay;

  const PhoneEvent({
    required this.calendarId,
    required this.title,
    required this.begin,
    required this.end,
    required this.lastDay,
    required this.allDay,
    this.note,
  });

  factory PhoneEvent.fromMap(Map<Object?, Object?> map) {
    final allDay = map['allDay'] as bool;
    // All-day times are midnights in UTC, whatever the phone's time zone:
    // only their date counts.
    DateTime at(String key) {
      final t = DateTime.fromMillisecondsSinceEpoch(
        map[key] as int,
        isUtc: allDay,
      );
      return allDay ? DateTime(t.year, t.month, t.day) : t;
    }

    final begin = at('begin');
    final end = at('end');
    // An evening that runs past midnight is still that evening's.
    final long = allDay || end.difference(begin) >= const Duration(days: 1);
    // The end is the first moment after it, so a day's event ends the next.
    final last = allDay
        ? DateTime(end.year, end.month, end.day - 1)
        : end.subtract(const Duration(milliseconds: 1));
    final first = DateTime(begin.year, begin.month, begin.day);
    final lastDay = DateTime(last.year, last.month, last.day);
    final title = (map['title'] as String?)?.trim() ?? '';
    final note = (map['note'] as String?)?.trim() ?? '';
    return PhoneEvent(
      calendarId: map['calendarId'] as int,
      title: title.isEmpty ? '제목 없음' : title,
      note: note.isEmpty ? null : note,
      begin: begin,
      end: end,
      lastDay: long && lastDay.isAfter(first) ? lastDay : first,
      allDay: allDay,
    );
  }

  DateTime get firstDay => DateTime(begin.year, begin.month, begin.day);

  /// The same event gives the same id every time, on any phone, so bringing
  /// it in again can't make a second todo.
  String get todoId => const Uuid().v5(
    Namespace.url.value,
    'todo_on/calendar/$title/${DateFormat('yyyy-MM-dd HH:mm').format(begin)}'
    '/$allDay',
  );

  /// Its time, then what was written with it: '13:00 ~ 14:00\n안건 정리'.
  String? get todoNote {
    if (allDay) return note;
    String at(DateTime t) => DateFormat(
      lastDay.isAfter(firstDay) ? 'M월 d일 HH:mm' : 'HH:mm',
    ).format(t);
    final time = end.isAfter(begin) ? '${at(begin)} ~ ${at(end)}' : at(begin);
    return note == null ? time : '$time\n$note';
  }

  /// Whether [todo] is this event as 1.7.23 brought it in, the time in front
  /// of the title, and hasn't been rewritten since.
  bool hasTimeInTitle(TodoItem todo) =>
      !allDay &&
      todo.id == todoId &&
      todo.title == '${DateFormat('HH:mm').format(begin)} $title' &&
      todo.note == note;

  /// Its todo: the time goes in the memo, and one of several days is a
  /// period. With [checkPast] the days before [today] come in checked off.
  TodoItem toTodo({
    required TodoCategory? category,
    required bool isPrivate,
    required bool checkPast,
    required DateTime today,
    required int order,
  }) {
    final several = lastDay.isAfter(firstDay);
    final past = [
      if (checkPast)
        for (
          var d = firstDay;
          !d.isAfter(lastDay) && d.isBefore(today);
          d = DateTime(d.year, d.month, d.day + 1)
        )
          DateFormat('yyyy-MM-dd').format(d),
    ];
    return TodoItem(
      id: todoId,
      title: title,
      categoryId: category?.id,
      isDone: !several && past.isNotEmpty,
      doneAt: !several && past.isNotEmpty ? begin : null,
      dueDate: firstDay,
      createdAt: DateTime.now(),
      order: order,
      note: todoNote,
      categoryIsPrivate: category?.isPrivate ?? false,
      isPrivate: isPrivate,
      repeatWeekdays: several ? const [1, 2, 3, 4, 5, 6, 7] : const [],
      repeatEnd: several ? lastDay : null,
      doneDates: several ? past : const [],
    );
  }
}

Future<List<PhoneCalendar>> readPhoneCalendars() async => [
  for (final m
      in await _channel.invokeListMethod<Map<Object?, Object?>>('calendars') ??
          const <Map<Object?, Object?>>[])
    PhoneCalendar(
      id: m['id'] as int,
      name: m['name'] as String? ?? '캘린더',
      writable: m['writable'] as bool,
    ),
];

/// What's on the phone from [from] through [to], repeats spelled out.
Future<List<PhoneEvent>> readPhoneEvents(DateTime from, DateTime to) async {
  final maps =
      await _channel.invokeListMethod<Map<Object?, Object?>>('events', {
        // A day wider on both sides: all-day events sit at UTC midnights.
        'begin': DateTime(
          from.year,
          from.month,
          from.day - 1,
        ).millisecondsSinceEpoch,
        'end': DateTime(to.year, to.month, to.day + 2).millisecondsSinceEpoch,
      }) ??
      const <Map<Object?, Object?>>[];
  return [
    for (final e in maps.map(PhoneEvent.fromMap))
      if (!e.lastDay.isBefore(from) && !e.firstDay.isAfter(to)) e,
  ];
}

final _leadingTime = RegExp(r'^\d{1,2}:\d{2}');

/// A title down to its words: no time in front, case or punctuation.
String _plain(String title) => title
    .toLowerCase()
    .replaceFirst(_leadingTime, '')
    .replaceAll(RegExp(r'[^\p{L}\p{N}]+', unicode: true), ' ')
    .trim();

/// The ones of [events] not among [todos] yet, neither brought in before
/// nor written by hand on the same day.
List<PhoneEvent> newEvents(List<PhoneEvent> events, List<TodoItem> todos) {
  String key(DateTime day, String title) =>
      '${DateFormat('yyyy-MM-dd').format(day)} ${_plain(title)}';
  final ids = {for (final t in todos) t.id};
  final written = {
    for (final t in todos)
      if (t.dueDate case final day?) key(day, t.title),
  };
  return [
    for (final e in events)
      // Two calendars can hold the same event; adding its id leaves one.
      if (!written.contains(key(e.firstDay, e.title)) && ids.add(e.todoId)) e,
  ];
}

/// What kinds of things go under categories named like these, for when the
/// todos so far don't tell.
const _topics = [
  (
    {'school', '학교', '대학', '수업', '학업', 'class'},
    [
      '수업',
      '강의',
      '과제',
      '시험',
      '중간고사',
      '기말',
      '개강',
      '종강',
      '수강',
      '학교',
      '교수',
      '발표',
      '조별',
      '레포트',
      '등록금',
      '휴강',
      '보강',
    ],
  ),
  (
    {'study', '공부', '스터디', '자격증'},
    ['공부', '스터디', '토익', '토플', '자격증', '인강', '단어', '문제', '독서', '필기', '복습', '예습'],
  ),
  (
    {'work', 'job', '일', '업무', '회사', '알바', '직장'},
    ['회의', '미팅', '출근', '퇴근', '알바', '근무', '면접', '월급', '출장', '회식', '대타', '업무'],
  ),
  ({'project', '프로젝트', '개발'}, ['프로젝트', '개발', '배포', '해커톤', '공모전', '기획', '코딩']),
  (
    {'health', '건강', '운동', 'exercise', 'workout', 'gym'},
    [
      '운동',
      '헬스',
      '필라테스',
      '요가',
      '러닝',
      '수영',
      '병원',
      '치과',
      '검진',
      '진료',
      '한의원',
      'pt',
      '등산',
    ],
  ),
  (
    {'friend', 'friends', '친구', '약속', '모임', 'social'},
    ['약속', '모임', '생일', '술', '점심', '저녁', '결혼식', '동창', '집들이', '파티', 'mt'],
  ),
  (
    {'family', '가족', '집'},
    ['가족', '엄마', '아빠', '부모님', '할머니', '할아버지', '제사', '명절', '본가'],
  ),
  (
    {'hobby', '취미', '여가', 'play', '놀기', 'travel', '여행'},
    ['영화', '공연', '콘서트', '전시', '게임', '여행', '캠핑', '뮤지컬', '야구', '축구'],
  ),
  (
    {'daily', 'life', '일상', '생활', 'home', 'personal', '개인'},
    ['장보기', '청소', '빨래', '미용실', '택배', '은행', '월세', '관리비', '이사', '머리'],
  ),
];

/// Too common to say what a todo is about.
const _commonWords = {
  '하기', '가기', '보기', '만들기', '오전', '오후', '오늘', '내일', '준비', '정리',
  '시작', '마감', '완료', '확인', '예약', '등록', '신청', '제출', '그리고', //
};

/// Picks the category an event belongs in by what has been put where so
/// far: words (and pairs of letters, as '헬스장' is to '헬스') that todos of
/// one category share, the categories' own names, then [_topics].
///
/// It all happens on the phone; no event is sent anywhere to be sorted.
// ponytail: counts shared words, so it can't tell meaning. Its guesses are
// shown to be corrected; a language model would do better if that's not
// enough, at the price of sending the events out.
class CategoryGuesser {
  final List<TodoCategory> _categories;
  // For each word or pair, in how many different titles of each category.
  final _seen = <String, Map<String, int>>{};
  // For each whole title, how many todos of each category.
  final _titles = <String, Map<String, int>>{};

  CategoryGuesser(this._categories, List<TodoItem> todos) {
    final known = {for (final c in _categories) c.id};
    final counted = <String>{};
    for (final t in todos) {
      final category = t.categoryId;
      if (!known.contains(category) || !counted.add(t.id)) continue;
      final title = _plain(t.title);
      final titles = _titles[title] ??= {};
      final isNew = !titles.containsKey(category);
      titles[category!] = (titles[category] ?? 0) + 1;
      if (!isNew) continue;
      for (final f in _features(title).keys) {
        final seen = _seen[f] ??= {};
        seen[category] = (seen[category] ?? 0) + 1;
      }
    }
  }

  /// Words (worth 2) and, inside them, pairs of letters (worth 1).
  static Map<String, double> _features(String plain) => {
    for (final word in plain.split(' '))
      if (word.length > 1 &&
          !_commonWords.contains(word) &&
          int.tryParse(word) == null) ...{
        for (var i = 0; i + 2 <= word.length; i++)
          // '#' keeps a pair apart from a two-letter word.
          '#${word.substring(i, i + 2)}': 1,
        word: 2,
      },
  };

  /// The category for an event called [title] in the calendar named
  /// [calendar], or null when nothing points clearly to one.
  TodoCategory? guess(String title, {String calendar = ''}) {
    final plain = _plain(title);
    final scores = <String, double>{};
    void add(String id, double score) => scores[id] = (scores[id] ?? 0) + score;

    // The very same title before settles it, unless it went to several.
    _titles[plain]?.forEach((id, n) => add(id, 10.0 * n));
    _features(plain).forEach((f, weight) {
      final seen = _seen[f];
      if (seen == null) return;
      final total = seen.values.reduce((a, b) => a + b);
      seen.forEach((id, n) => add(id, weight * n / total));
    });
    final words = plain.split(' ');
    for (final c in _categories) {
      final name = _plain(c.name);
      if (name.isEmpty) continue;
      if (name.length > 1 ? plain.contains(name) : words.contains(name)) {
        add(c.id, 3);
      }
      if (_plain(calendar) == name) add(c.id, 2);
      for (final (names, signs) in _topics) {
        if (name.split(' ').any(names.contains) &&
            signs.any(
              // Short ones only as a word: '술' isn't in '미술'.
              (s) => s.length > 1 && !RegExp(r'^[a-z]+$').hasMatch(s)
                  ? plain.contains(s)
                  : words.contains(s),
            )) {
          add(c.id, 1.5);
        }
      }
    }
    if (scores.isEmpty) return null;
    final ranked = scores.entries.toList()
      ..sort((a, b) => b.value.compareTo(a.value));
    final best = ranked.first;
    final all = scores.values.reduce((a, b) => a + b);
    if (best.value < 1 || best.value / all < 0.6) return null;
    return _categories.firstWhere((c) => c.id == best.key);
  }
}
