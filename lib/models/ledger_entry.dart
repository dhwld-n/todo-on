import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart' show IconData, Icons;
import 'package:intl/intl.dart';

/// What money goes on, and where it comes from. Saved on each line by name.
// ponytail: fixed lists; a per-user collection like categories if people ask
// for their own.
const kExpenseCategories = <String, IconData>{
  '식비': Icons.restaurant,
  '카페': Icons.local_cafe_outlined,
  '교통': Icons.directions_bus_outlined,
  '쇼핑': Icons.shopping_bag_outlined,
  '생활': Icons.cleaning_services_outlined,
  '주거': Icons.home_outlined,
  '통신': Icons.smartphone,
  '의료': Icons.medical_services_outlined,
  '교육': Icons.school_outlined,
  '여가': Icons.sports_esports_outlined,
  '선물': Icons.card_giftcard,
  kOtherCategory: Icons.more_horiz,
};
const kIncomeCategories = <String, IconData>{
  '월급': Icons.payments_outlined,
  '알바': Icons.work_outline,
  '용돈': Icons.savings_outlined,
  kOtherCategory: Icons.more_horiz,
};
const kOtherCategory = '기타';

/// One line of 가계부: whole won spent or earned on a day.
class LedgerEntry {
  final String id;

  /// yyyy-MM-dd.
  final String dateKey;

  /// Always above zero; [isIncome] says which way it went.
  final int amount;
  final bool isIncome;
  final String category;
  final String? memo;
  final DateTime createdAt;

  const LedgerEntry({
    required this.id,
    required this.dateKey,
    required this.amount,
    required this.isIncome,
    required this.category,
    this.memo,
    required this.createdAt,
  });

  factory LedgerEntry.fromFirestore(
    DocumentSnapshot<Map<String, dynamic>> doc,
  ) {
    final data = doc.data()!;
    final createdTimestamp = data['createdAt'] as Timestamp?;
    return LedgerEntry(
      id: doc.id,
      dateKey: data['dateKey'] as String,
      amount: data['amount'] as int,
      isIncome: data['isIncome'] as bool? ?? false,
      category: data['category'] as String? ?? kOtherCategory,
      memo: data['memo'] as String?,
      createdAt: createdTimestamp?.toDate() ?? DateTime.now(),
    );
  }

  Map<String, dynamic> toFirestore() {
    return {
      'dateKey': dateKey,
      'amount': amount,
      'isIncome': isIncome,
      'category': category,
      'memo': memo,
      'createdAt': Timestamp.fromDate(createdAt),
    };
  }

  IconData get icon =>
      (isIncome ? kIncomeCategories : kExpenseCategories)[category] ??
      Icons.more_horiz;
}

/// The won in what was typed ("12000", "12,000원"), or null when it isn't a
/// whole amount above zero. Anything else in there is refused rather than
/// dropped: a stray letter or a dot must not turn into another amount.
int? parseWon(String typed) {
  final digits = typed.replaceAll(RegExp(r'[,\s원]'), '');
  if (!RegExp(r'^\d{1,12}$').hasMatch(digits)) return null;
  final won = int.parse(digits);
  return won > 0 ? won : null;
}

/// 12000 -> "12,000".
String formatWon(int won) => NumberFormat('#,###').format(won);

/// What [entries] add up to, spending also by category, biggest first.
({int income, int expense, List<(String, int)> byCategory}) sumLedger(
  Iterable<LedgerEntry> entries,
) {
  var income = 0;
  var expense = 0;
  final byCategory = <String, int>{};
  for (final e in entries) {
    if (e.isIncome) {
      income += e.amount;
    } else {
      expense += e.amount;
      byCategory[e.category] = (byCategory[e.category] ?? 0) + e.amount;
    }
  }
  return (
    income: income,
    expense: expense,
    byCategory: [for (final e in byCategory.entries) (e.key, e.value)]
      ..sort((a, b) => b.$2.compareTo(a.$2)),
  );
}

/// [entries] by day (yyyy-MM-dd), latest day first and the last one written
/// on top within a day.
Map<String, List<LedgerEntry>> ledgerByDay(Iterable<LedgerEntry> entries) {
  final sorted = [...entries]
    ..sort((a, b) {
      final byDay = b.dateKey.compareTo(a.dateKey);
      return byDay != 0 ? byDay : b.createdAt.compareTo(a.createdAt);
    });
  final byDay = <String, List<LedgerEntry>>{};
  for (final e in sorted) {
    (byDay[e.dateKey] ??= []).add(e);
  }
  return byDay;
}
