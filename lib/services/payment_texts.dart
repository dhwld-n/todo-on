import 'dart:io';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart' show debugPrint, kIsWeb;
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:intl/intl.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:uuid/uuid.dart';

import '../models/ledger_entry.dart';
import 'firestore_service.dart';

/// What a card company or bank texted: money paid, or a payment taken back.
class PaymentText {
  final int amount;
  final DateTime day;
  final String? shop;
  final bool cancelled;

  const PaymentText({
    required this.amount,
    required this.day,
    this.shop,
    this.cancelled = false,
  });

  String get dateKey => DateFormat('yyyy-MM-dd').format(day);
}

// "카드 … 누적" is for cards that never say 승인, and 체크 has to be a card's,
// not a hotel's 체크인 or "체크해 주세요".
final _payment = RegExp(r'승인|일시불|할부|체크(?:카드|[(\d\n])|취소|카드[\s\S]*누적');
// 불가마 is a sauna, not a refusal.
final _notPayment = RegExp(
  r'인증|\(광고\)|거절|불가(?!마)|실패|초과|부족|예정|청구|명세|결제일|대금|연체|미납'
  r'|대출|현금서비스|카드론|입금|송금|이체\s*승인',
);
// Every card message has a name or number with stars in it, or a date.
final _personal = RegExp(r'\*|\d\d/\d\d');
final _totals = RegExp(r'총?\s*(?:누적|잔액|잔여|한도)[^\d]{0,10}[\d,]+\s*원?');
final _won = RegExp(r'(\d[\d,]*)\s*원');
final _withdrawn = RegExp(r'체크카드\s*출금\s*(\d[\d,]*)');
final _date = RegExp(r'(\d\d)/(\d\d)(?:\s*\d\d:\d\d)?');

const _banks =
    '신한|국민|삼성|현대|롯데|우리|하나|농협|씨티|비씨|BC|기업|카카오뱅크|토스뱅크'
    '|케이뱅크|우체국|신협|새마을금고|수협|광주|전북|제주|부산|대구|경남';
// "현대카드 M 승인", but not the shop in "하나로마트 승인".
final _cardName = RegExp(
  '^[^\\n]*(?:카드|체크|(?:$_banks)(?=[\\s(\\d]))[^\\n]*?승인\\d*',
  multiLine: true,
);
final _notShop = RegExp(
  // Stars next to Korean or digits hide a name or a number; "UBER*TRIP" is a
  // shop.
  r'[가-힣\d]\*|\*[가-힣\d]|^\*+$'
  r'|승인|취소|카드$|^[가-힣]{2,4}님$|^\(?(?:일시불|할부|\d{1,2}개월)\)?$'
  r'|^(?:사용|이용|결제|출금|완료)$'
  '|^(?:KEB|KB|NH|IBK|SC|MG)?(?:$_banks)?(?:은행)?'
  r'(?:BC|체크|법인|가족)?\(?\d{0,4}\)?$',
);

/// Reads a payment out of [text], which came at [receivedAt]. Null for
/// anything else: codes, ads, bills, transfers, refusals, foreign money.
// ponytail: one set of rules for every card. When a card's messages come out
// wrong, add one to test/payment_texts_test.dart and adjust.
PaymentText? readPaymentText(String text, DateTime receivedAt) {
  if (!_payment.hasMatch(text) ||
      !_personal.hasMatch(text) ||
      _notPayment.hasMatch(text)) {
    return null;
  }
  // The month's total and the balance are amounts too: out first.
  final rest = text.replaceAll(_totals, ' ');
  final found = _won.firstMatch(rest) ?? _withdrawn.firstMatch(rest);
  final amount = found == null ? null : parseWon(found.group(1)!);
  if (amount == null) return null;

  final lines = rest
      .replaceAll(RegExp(r'\[[^\]\n]*\]'), ' ')
      .replaceAll(_won, ' ')
      .replaceAll(_withdrawn, ' ')
      .replaceAll(_date, ' ')
      .replaceAll(_cardName, ' ')
      .split('\n')
      .map(
        (line) => line
            .split(RegExp(r'\s+'))
            .map((w) => w.replaceAll(RegExp(r'^[/.,:\-]+|[/.,:\-(]+$'), ''))
            .where((w) => w.isNotEmpty && !_notShop.hasMatch(w))
            .join(' '),
      )
      .where((line) => line.isNotEmpty);

  return PaymentText(
    amount: amount,
    day: _dayIn(rest, receivedAt),
    shop: lines.firstOrNull,
    cancelled: text.contains('취소'),
  );
}

/// The day a message names, which has no year, or else the day it came.
DateTime _dayIn(String text, DateTime receivedAt) {
  final received = DateTime(receivedAt.year, receivedAt.month, receivedAt.day);
  final m = _date.firstMatch(text);
  if (m == null) return received;
  final month = int.parse(m.group(1)!);
  final day = int.parse(m.group(2)!);
  // One texted on New Year's Day may be last year's.
  for (final year in [received.year, received.year - 1]) {
    final date = DateTime(year, month, day);
    final age = received.difference(date).inDays;
    if (date.month == month && date.day == day && age >= -1 && age < 60) {
      return date;
    }
  }
  return received;
}

// First match wins, so 쿠팡이츠 is food before 쿠팡 is shopping.
// ponytail: well-known names only; a shop filed by hand once keeps that.
final _shops = [
  for (final (category, names) in const [
    (
      '카페',
      '커피|카페|coffee|cafe|스타벅스|이디야|투썸|메가엠지씨|컴포즈|빽다방|할리스|폴바셋'
          '|파스쿠찌|엔제리너스|공차|설빙|배스킨|던킨',
    ),
    (
      '식비',
      '식당|김밥|치킨|피자|버거|맥도날드|롯데리아|맘스터치|분식|국밥|국수|반점|갈비|고기|횟집'
          '|초밥|스시|우동|돈까스|돈가스|족발|떡볶이|베이커리|파리바게|뚜레쥬르|도시락|본죽|푸드'
          '|배달의민족|배민|우아한형제|요기요|쿠팡이츠|편의점|씨유|(?<![a-z])cu(?![a-z])|gs25'
          '|세븐일레븐|미니스톱|(?<!스)마트|홈플러스|코스트코|슈퍼|정육|반찬',
    ),
    (
      '교통',
      '택시|버스|지하철|교통|티머니|캐시비|코레일|철도|ktx|srt|주유|충전소|오일뱅크|칼텍스'
          '|에너지|s-?oil|하이패스|도로공사|주차|쏘카|모빌리티|항공|고속',
    ),
    ('통신', 'sk텔레콤|skt|(?<![a-z])kt(?![a-z&])|lgu|유플러스|통신|알뜰폰'),
    ('의료', '병원|의원|약국|치과|내과|외과|안과|피부과|이비인후과|소아과|메디컬'),
    ('교육', '학원|서점|문고|예스24|알라딘|독서실|스터디'),
    ('주거', '관리비|월세|한국전력|도시가스|수도사업'),
    (
      '여가',
      'cgv|메가박스|시네마|노래|pc방|피씨방|넷플릭스|netflix|유튜브|google|구글|멜론'
          '|게임|볼링|헬스|피트니스|골프|컨트리클럽|호텔|야놀자|여기어때',
    ),
    ('생활', '다이소|세탁|미용|헤어|이발|네일|사우나|목욕'),
    ('선물', '플라워|꽃집|화원|선물'),
    (
      '쇼핑',
      '쿠팡|11번가|지마켓|g마켓|옥션|무신사|올리브영|네이버페이|에이블리|지그재그|백화점'
          '|아울렛|ssg|유니클로|스토어|쇼핑',
    ),
  ])
    (category, RegExp(names, caseSensitive: false)),
];

/// The category a shop's name suggests.
String categoryForShop(String? shop) {
  if (shop != null) {
    for (final (category, names) in _shops) {
      if (names.hasMatch(shop)) return category;
    }
  }
  return kOtherCategory;
}

/// Marks a line that a text wrote. A cancellation only ever takes back one of
/// these, never a line written by hand.
const _byText = 'text-';

/// What [payments] do to the ledger, given the lines [known] so far.
({List<LedgerEntry> add, List<String> remove}) ledgerChanges(
  List<({String id, DateTime at, PaymentText payment})> payments,
  List<LedgerEntry> known,
) {
  final lines = [...known];
  final add = <LedgerEntry>[];
  final remove = <String>[];
  for (final (:id, :at, :payment) in payments) {
    // Written before, on this phone or the one it replaced, and maybe changed
    // by hand since.
    if (known.any((line) => line.id == id)) continue;
    final sameShop = [
      for (final line in lines)
        if (!line.isIncome && line.memo == payment.shop) line,
    ]..sort((a, b) => b.createdAt.compareTo(a.createdAt));
    if (payment.cancelled) {
      final paid = sameShop
          .where((l) => l.id.startsWith(_byText) && l.amount == payment.amount)
          .firstOrNull;
      lines.remove(paid);
      if (paid != null && !add.remove(paid)) remove.add(paid.id);
      continue;
    }
    final line = LedgerEntry(
      id: id,
      dateKey: payment.dateKey,
      amount: payment.amount,
      isIncome: false,
      // Where this shop went last time, which may be a correction by hand.
      category:
          (payment.shop == null ? null : sameShop.firstOrNull?.category) ??
          categoryForShop(payment.shop),
      memo: payment.shop,
      createdAt: at,
    );
    add.add(line);
    lines.add(line);
  }
  return (add: add, remove: remove);
}

const _channel = MethodChannel('todo_on/payment_texts');
const _readAtKey = 'payment_texts_read_at';
const _seenKey = 'payment_texts_seen';

/// Writes the payments texted to this phone since the last time into the
/// ledger, each one once. Does nothing without TODO on 문자, the small app that
/// reads the texts (android/sms_helper).
Future<void> importPaymentTexts(FirestoreService service) async {
  final prefs = await SharedPreferences.getInstance();
  // The run without a screen has a copy of its own, so this one may be old.
  await prefs.reload();
  final now = DateTime.now();
  final readAt = prefs.getInt(_readAtKey);
  final since = readAt == null
      // The first time: this month so far.
      ? DateTime(now.year, now.month)
      // A day over, for a long text that took its time to download.
      : DateTime.fromMillisecondsSinceEpoch(
          readAt,
        ).subtract(const Duration(days: 1));
  final texts = await _channel.invokeListMethod<Map<Object?, Object?>>(
    'read',
    since.millisecondsSinceEpoch,
  );
  if (texts == null) return;

  // By id, so a line deleted by hand doesn't come back with the day over.
  final seen = {...?prefs.getStringList(_seenKey)};
  final ids = <String>[];
  final payments = <({String id, DateTime at, PaymentText payment})>[];
  for (final row in texts) {
    final millis = row['at'] as int;
    final text = row['text'] as String;
    final id = _byText + const Uuid().v5(Namespace.url.value, '$millis $text');
    ids.add(id);
    if (seen.contains(id)) continue;
    final at = DateTime.fromMillisecondsSinceEpoch(millis);
    final payment = readPaymentText(text, at);
    if (payment != null) payments.add((id: id, at: at, payment: payment));
  }
  if (payments.isNotEmpty) {
    payments.sort((a, b) => a.at.compareTo(b.at));
    // Two months back finds what a cancellation takes back, and where the
    // same shops went.
    final from = payments.first.payment.day.subtract(const Duration(days: 60));
    final changes = ledgerChanges(
      payments,
      await service.ledgerSince(DateFormat('yyyy-MM-dd').format(from)),
    );
    if (changes.add.isNotEmpty || changes.remove.isNotEmpty) {
      await service.changeLedger(changes.add, changes.remove);
    }
  }
  await prefs.setStringList(_seenKey, ids);
  await prefs.setInt(_readAtKey, now.millisecondsSinceEpoch);
}

FirestoreService? _service;
AppLifecycleListener? _onResume;
var _importing = false;

/// Imports now, and again each time the app comes back to the front. Null
/// when signed out.
void followPaymentTexts(FirestoreService? service) {
  if (kIsWeb || !Platform.isAndroid) return;
  _service = service;
  _onResume ??= AppLifecycleListener(onResume: _importNow);
  _importNow();
}

Future<void> _importNow() async {
  final service = _service;
  if (service == null || _importing) return;
  _importing = true;
  try {
    await importPaymentTexts(service);
  } catch (e) {
    // Offline, say. The next time picks up from the same place.
    debugPrint('payment texts: $e');
  } finally {
    _importing = false;
  }
}

/// The import without a screen, for when a payment is texted (PaymentTexts.kt
/// waits for "done", and tries again later when it says false).
Future<void> runPaymentTextJob(Future<void> Function() startFirebase) async {
  var ok = false;
  try {
    await startFirebase();
    final user = await FirebaseAuth.instance.authStateChanges().first;
    if (user != null) await importPaymentTexts(FirestoreService(user.uid));
    ok = true;
  } catch (e) {
    debugPrint('payment texts: $e');
  }
  await _channel.invokeMethod<void>('done', ok);
}
