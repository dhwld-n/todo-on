import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:todo_on/models/ledger_entry.dart';
import 'package:todo_on/services/firestore_service.dart';
import 'package:todo_on/services/payment_texts.dart';

final _received = DateTime(2026, 12, 27, 14, 33);

/// A ledger kept in memory, that can be cut off from the network.
class _Ledger extends Fake implements FirestoreService {
  final lines = <String, LedgerEntry>{};
  var offline = false;

  @override
  Future<List<LedgerEntry>> ledgerSince(String dateKey) async => [
    for (final line in lines.values)
      if (line.dateKey.compareTo(dateKey) >= 0) line,
  ];

  @override
  Future<void> changeLedger(List<LedgerEntry> add, List<String> remove) async {
    if (offline) throw StateError('offline');
    for (final line in add) {
      lines[line.id] = line;
    }
    remove.forEach(lines.remove);
  }
}

LedgerEntry _by(String id, {String? shop, String category = '선물'}) =>
    LedgerEntry(
      id: id,
      dateKey: _key(DateTime.now()),
      amount: 1000,
      isIncome: false,
      category: category,
      memo: shop,
      createdAt: DateTime.now(),
    );

String _key(DateTime day) =>
    '${day.year}-${'${day.month}'.padLeft(2, '0')}-${'${day.day}'.padLeft(2, '0')}';

void main() {
  // The layouts card companies and banks use, with made-up people and sums.
  // A card that comes out wrong gets a line here.
  for (final (text, amount, day, shop) in [
    (
      '[Web발신]\n신한카드(1234)승인 홍*동 12,000원(일시불)12/27 14:32 스타벅스 누적1,234,567원',
      12000,
      '2026-12-27',
      '스타벅스',
    ),
    (
      '[Web발신]\n신한카드승인 홍*동(1*3*) 12/26 21:31 (일시불)39,500원 (주)한빛 누적688,800원',
      39500,
      '2026-12-26',
      '(주)한빛',
    ),
    (
      '[Web발신]\nKB국민카드 1*3*\n홍*동님\n12/27 09:30\n2,200원\n미니스톱역삼점\n누적 97,440원',
      2200,
      '2026-12-27',
      '미니스톱역삼점',
    ),
    (
      '[Web발신]\nKB국민체크(1*3*)\n홍*동님\n12/27 12:13\n20,000원\n이꾸　역삼점 사용',
      20000,
      '2026-12-27',
      '이꾸 역삼점',
    ),
    (
      '[Web발신]\nKB국민카드1234승인\n홍*동님\n10,000원 일시불\n12/27 13:33\n스타벅스 승인\n누적1,000원',
      10000,
      '2026-12-27',
      '스타벅스',
    ),
    // The bank's own text about a check card: no 원, and a balance.
    (
      '[Web발신]\n[KB]12/27 12:33\n123456**789\n365PLUS역삼\n체크카드출금\n4,350\n잔액3,172,018',
      4350,
      '2026-12-27',
      '365PLUS역삼',
    ),
    (
      '[Web발신]\n삼성1234승인 홍*동\n33,900원 일시불\n12/27 12:00 편의점\n누적1,000,000원',
      33900,
      '2026-12-27',
      '편의점',
    ),
    (
      '[Web발신]\n홍*동님\n삼성법인1234\n12/27 19:56\n찌개마을\n16,000원\n일시불\n잔액\n4,968,160원',
      16000,
      '2026-12-27',
      '찌개마을',
    ),
    // No date at all: the day it came.
    (
      '[Web발신]\n[현대카드]-승인\n홍길*님\n1,500원(일시불)\n마노핀역삼\n누적:354,220원',
      1500,
      '2026-12-27',
      '마노핀역삼',
    ),
    (
      '현대카드Z ontact 승인 홍*동 10,000원 일시불 12/27 17:10 모바일티머니선',
      10000,
      '2026-12-27',
      '모바일티머니선',
    ),
    (
      '[Web발신]\n현대 대한항공120 승인\n홍*동\n240,000원 6개월\n12/27 15:20\n하이마트',
      240000,
      '2026-12-27',
      '하이마트',
    ),
    // The shop first.
    (
      '[Web발신]\n하나로마트\n10,000원 승인\n홍*동 롯데카드1*3*\n일시불, 12/27 13:33\n누적123,456원',
      10000,
      '2026-12-27',
      '하나로마트',
    ),
    (
      '[Web발신]\n[우리카드 이용 안내]\n우리(1234)승인\n홍*동님\n16,000원 일시불\n12/27 21:18\n푸른들컨트리클럽\n누적1,234,567원',
      16000,
      '2026-12-27',
      '푸른들컨트리클럽',
    ),
    (
      '[Web발신]\n[일시불.승인(1234)]12/27 13:33\n10,000원/누적:1,000,000원\n황토불가마사우나',
      10000,
      '2026-12-27',
      '황토불가마사우나',
    ),
    (
      '[Web발신]\n하나(1*3*)홍*동님 12/27 15:26 씨유역삼 일시불/3,500원/누적-4,645원',
      3500,
      '2026-12-27',
      '씨유역삼',
    ),
    (
      '[Web발신]\nKEB하나 홍길*님 1*3*\n일시불 30,000원\n(주)이니 12/23 09:58\n누적 2,368,397원',
      30000,
      '2026-12-23',
      '(주)이니',
    ),
    (
      '[Web발신]\nKEB하나  홍길*님 1*3* 일시불     10,000원 롯데쇼핑( 12/18 18:49',
      10000,
      '2026-12-18',
      '롯데쇼핑',
    ),
    (
      '[Web발신]\n농협BC(1*3*)홍*동님.\n12/14 11:51.\n일시불81,400원.\n누적금액679,780원.\n버거킹 역삼',
      81400,
      '2026-12-14',
      '버거킹 역삼',
    ),
    (
      '[Web발신] NH농협카드 1234 승인 홍*동 9,800원 일시불 12/02 09:10 GS25 누적500,000원',
      9800,
      '2026-12-02',
      'GS25',
    ),
    (
      '[Web발신]\n[기업]BC(1234)홍*동님.12/22 13:33.일시불.10,000원.누적1,000,000원.이마트',
      10000,
      '2026-12-22',
      '이마트',
    ),
    (
      '[체크.승인]\n22,000원\n씨티BC(1*3*)홍*동님\n12/23 12:34\n매일식당',
      22000,
      '2026-12-23',
      '매일식당',
    ),
    (
      '[Web발신] 카카오뱅크 체크카드 승인 홍*동 3,200원 12/04 07:50 CU편의점',
      3200,
      '2026-12-04',
      'CU편의점',
    ),
    // Paid by phone bill: the shop's own words must not read as a bill.
    (
      '[Web발신]\n신한카드(1234)승인 홍*동 55,000원(일시불)12/27 10:00 SKT자동납부 누적55,000원',
      55000,
      '2026-12-27',
      'SKT자동납부',
    ),
    // Abroad, but in won.
    (
      '신한(1234)해외승인 홍*동 92,300원 일시불 11/30 14:20 LAWSON',
      92300,
      '2026-11-30',
      'LAWSON',
    ),
  ]) {
    test('$shop $amount', () {
      final payment = readPaymentText(text, _received)!;
      expect(payment.amount, amount);
      expect(payment.dateKey, day);
      expect(payment.shop, shop);
      expect(payment.cancelled, isFalse);
    });
  }

  test('a payment taken back', () {
    for (final (text, amount, shop) in [
      ('신한카드 (1234) 매출취소 홍*동 29,902원 12/12 네이버페이', 29902, '네이버페이'),
      (
        '[Web발신]\nKB*카드\n홍길동님\n12/19 20:52\n320,000원\n우리동물메디컬 취소\n누적 560,060원',
        320000,
        '우리동물메디컬',
      ),
      ('[현대카드] 홍*동님 12/22 KCP - 쿠팡 사용 4,930원 취소처리되었습니다', 4930, 'KCP 쿠팡'),
      ('[Web발신] 롯데카드(1234) 승인취소 홍*동 12,500원 12/01 12:30 스타벅스', 12500, '스타벅스'),
    ]) {
      final payment = readPaymentText(text, _received)!;
      expect((payment.amount, payment.shop), (amount, shop));
      expect(payment.cancelled, isTrue);
    }
  });

  test('anything that is not a payment is left alone', () {
    for (final text in [
      '[Web발신]\n[신한카드] 인증번호 [123456]를 입력해 주세요. 12/27 12,000원 결제 승인 요청',
      '[Web발신]\n(광고) 롯데카드 12/31까지 승인 시 최대 50,000원 캐시백',
      '[Web발신]\n신한카드(1234)승인거절 홍*동 12,000원 12/27 14:32 스타벅스 한도초과',
      '[Web발신]\n[KB]12/27 12:33\n123456**789\n홍길동\n입금\n50,000원\n잔액3,172,018원',
      '[Web발신]\n신한12/27 13:33\n123-***-123456\n출금 10,000원\n잔액 1,000,000원',
      '[Web발신] 카카오뱅크 이체 승인 홍*동 30,000원 12/04 07:50',
      '[Web발신]\n[현대카드] 홍*동님 12/25 결제예정금액 512,000원 일시불 412,000원',
      '[Web발신]\n[KB국민카드] 홍*동님 12/27 기준 누적 이용금액 500,000원',
      '[Web발신]\n[SSG.COM 주문완료]\n▶상품명:콜라 1.8L*12\n▶결제금액:28,680원',
      '[야놀자] 12/27 15:00 체크인, 결제금액 50,000원',
      '삼성1234 해외승인 홍*동 USD 0.10 12/08 15:57 AMAZON.COM 누적1,000원',
      '어제 밥값 12,000원 보내줘',
      '[Web발신]\n롯데카드(1234) 현금서비스 승인 홍*동 100,000원 12/27 14:32',
      '12/27 배송비 3,000원이에요. 문 앞에 뒀으니 체크 부탁드려요',
    ]) {
      expect(readPaymentText(text, _received), isNull, reason: text);
    }
  });

  test("a date without a year: last year's on New Year's Day, and never one "
      'that makes no sense', () {
    PaymentText read(String date, DateTime at) =>
        readPaymentText('신한카드(1234)승인 홍*동 1,000원 $date 08:00 빵집', at)!;
    final newYear = DateTime(2027, 1, 1, 0, 5);
    expect(read('12/31', newYear).dateKey, '2026-12-31');
    expect(read('01/01', newYear).dateKey, '2027-01-01');
    expect(read('02/30', newYear).dateKey, '2027-01-01');
    expect(read('07/01', newYear).dateKey, '2027-01-01');
  });

  test('a shop goes under what its name says', () {
    for (final (shop, category) in [
      ('스타벅스역삼점', '카페'),
      ('쿠팡이츠', '식비'),
      ('쿠팡', '쇼핑'),
      ('이마트24 역삼', '식비'),
      ('스마트스토어', '쇼핑'),
      ('CU편의점', '식비'),
      ('FOCUS', kOtherCategory),
      ('KTX', '교통'),
      ('KT', '통신'),
      ('KT&G', kOtherCategory),
      ('역삼온누리약국', '의료'),
      ('홍익돈가스', '식비'),
      ('이름모를가게', kOtherCategory),
      (null, kOtherCategory),
    ]) {
      expect(categoryForShop(shop), category, reason: shop);
      expect(kExpenseCategories, contains(category));
    }
  });

  group('into the ledger', () {
    // What the phone holds, and the times it was asked from. Null texts: no
    // helper app, or one that may not read yet.
    List<Map<String, Object>>? texts;
    final asked = <DateTime>[];
    late _Ledger ledger;

    setUp(() {
      TestWidgetsFlutterBinding.ensureInitialized();
      SharedPreferences.setMockInitialValues({});
      texts = [];
      asked.clear();
      ledger = _Ledger();
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(
            const MethodChannel('todo_on/payment_texts'),
            (call) async {
              asked.add(
                DateTime.fromMillisecondsSinceEpoch(call.arguments as int),
              );
              return texts;
            },
          );
    });

    /// A text that came [ago] and says no date of its own.
    void comes(String text, {Duration ago = Duration.zero}) => texts!.add({
      'at': DateTime.now().subtract(ago).millisecondsSinceEpoch,
      'text': text,
    });

    String paid(String shop, [int won = 1000]) =>
        '신한카드(1234)승인 홍*동 $won원(일시불) $shop';

    test('a payment is written once, and stays deleted', () async {
      comes('안녕, 이따 봐');
      comes(paid('스타벅스', 4500));
      await importPaymentTexts(ledger);
      final line = ledger.lines.values.single;
      expect((line.amount, line.memo, line.category), (4500, '스타벅스', '카페'));
      expect((line.isIncome, line.dateKey), (false, _key(DateTime.now())));

      ledger.lines.clear();
      await importPaymentTexts(ledger);
      expect(ledger.lines, isEmpty);

      comes(paid('역삼약국'));
      await importPaymentTexts(ledger);
      expect(ledger.lines.values.single.memo, '역삼약국');
    });

    test('this month so far the first time, then from the last time', () async {
      // Not ready yet: nothing is counted as read.
      final ready = texts;
      texts = null;
      await importPaymentTexts(ledger);
      texts = ready;
      await importPaymentTexts(ledger);
      final now = DateTime.now();
      expect(asked, hasLength(2));
      expect(asked, everyElement(DateTime(now.year, now.month)));
      await importPaymentTexts(ledger);
      expect(now.difference(asked.last).inHours, inInclusiveRange(23, 24));
    });

    test('a write that fails is made the next time', () async {
      comes(paid('스타벅스'));
      ledger.offline = true;
      await expectLater(importPaymentTexts(ledger), throwsStateError);
      ledger.offline = false;
      await importPaymentTexts(ledger);
      expect(ledger.lines, hasLength(1));
    });

    test('on a new phone, a line changed by hand is left as it is', () async {
      comes(paid('스타벅스'));
      await importPaymentTexts(ledger);
      final id = ledger.lines.keys.single;
      ledger.lines[id] = _by(id, shop: '스타벅스', category: '선물');
      SharedPreferences.setMockInitialValues({});
      await importPaymentTexts(ledger);
      expect(ledger.lines.values.single.category, '선물');

      // And the shop goes there from now on.
      comes(paid('스타벅스', 7000));
      await importPaymentTexts(ledger);
      expect(ledger.lines.values.map((l) => l.category), ['선물', '선물']);
    });

    test('a payment taken back takes its line along, not one written by '
        'hand', () async {
      ledger.lines['mine'] = _by('mine', shop: '스타벅스');
      comes(paid('스타벅스'), ago: const Duration(minutes: 5));
      comes(paid('이디야'), ago: const Duration(minutes: 4));
      await importPaymentTexts(ledger);
      expect(ledger.lines, hasLength(3));

      comes('신한카드(1234)승인취소 홍*동 1000원 스타벅스');
      await importPaymentTexts(ledger);
      expect(ledger.lines.values.map((l) => l.memo), ['스타벅스', '이디야']);
      expect(ledger.lines, contains('mine'));

      // Paid and taken back between two reads: nothing to show for it.
      comes(paid('투썸'), ago: const Duration(minutes: 2));
      comes('신한카드(1234)승인취소 홍*동 1000원 투썸');
      await importPaymentTexts(ledger);
      expect(ledger.lines, hasLength(2));
    });
  });
}
