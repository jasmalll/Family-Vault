import 'dart:math';

import 'package:intl/intl.dart';

/// Pure bill rules (no Flutter, no I/O) so they are easy to unit-test.

enum Recurrence {
  none('none', 'Does not repeat', 0),
  monthly('monthly', 'Monthly', 1),
  quarterly('quarterly', 'Quarterly', 3),
  yearly('yearly', 'Yearly', 12);

  const Recurrence(this.key, this.label, this.months);
  final String key;
  final String label;
  final int months;

  static Recurrence fromKey(String key) => Recurrence.values
      .firstWhere((r) => r.key == key, orElse: () => Recurrence.none);
}

enum BillStatus { paid, overdue, dueSoon, upcoming }

/// Unpaid bills due within this many days (including today) are "due soon".
const billDueSoonDays = 7;

DateTime dateOnly(DateTime d) => DateTime(d.year, d.month, d.day);

int daysInMonth(int year, int month) => DateTime(year, month + 1, 0).day;

/// Adds calendar months, clamping the day (31 Jan + 1 month = 28/29 Feb).
/// Each cycle is computed from the previous due date, so a bill that fell back
/// from the 31st stays on the clamped day afterwards.
DateTime addMonths(DateTime d, int months) {
  final total = d.year * 12 + (d.month - 1) + months;
  final year = total ~/ 12;
  final month = total % 12 + 1;
  return DateTime(year, month, min(d.day, daysInMonth(year, month)));
}

DateTime nextDueDate(DateTime due, Recurrence r) =>
    r == Recurrence.none ? dateOnly(due) : addMonths(dateOnly(due), r.months);

BillStatus billStatus({
  required DateTime dueDate,
  required bool isPaid,
  required DateTime now,
}) {
  if (isPaid) return BillStatus.paid;
  final days = dateOnly(dueDate).difference(dateOnly(now)).inDays;
  if (days < 0) return BillStatus.overdue;
  if (days <= billDueSoonDays) return BillStatus.dueSoon;
  return BillStatus.upcoming;
}

int daysUntilDue(DateTime dueDate, DateTime now) =>
    dateOnly(dueDate).difference(dateOnly(now)).inDays;

typedef BillLite = ({int amountPaise, DateTime dueDate, bool isPaid});

class BillSummary {
  const BillSummary({
    this.unpaidCount = 0,
    this.unpaidPaise = 0,
    this.dueSoonCount = 0,
    this.dueSoonPaise = 0,
    this.overdueCount = 0,
    this.overduePaise = 0,
  });

  final int unpaidCount;
  final int unpaidPaise;
  final int dueSoonCount;
  final int dueSoonPaise;
  final int overdueCount;
  final int overduePaise;
}

/// "Unpaid" covers every unpaid bill (overdue and due soon included).
BillSummary summarizeBills(Iterable<BillLite> bills, DateTime now) {
  var unpaidCount = 0, unpaid = 0, soonCount = 0, soon = 0, lateCount = 0, late = 0;
  for (final b in bills) {
    final s = billStatus(dueDate: b.dueDate, isPaid: b.isPaid, now: now);
    if (s == BillStatus.paid) continue;
    unpaidCount++;
    unpaid += b.amountPaise;
    if (s == BillStatus.overdue) {
      lateCount++;
      late += b.amountPaise;
    } else if (s == BillStatus.dueSoon) {
      soonCount++;
      soon += b.amountPaise;
    }
  }
  return BillSummary(
    unpaidCount: unpaidCount,
    unpaidPaise: unpaid,
    dueSoonCount: soonCount,
    dueSoonPaise: soon,
    overdueCount: lateCount,
    overduePaise: late,
  );
}

/// Unpaid first (soonest due first), then paid (most recent first).
int compareBills(BillLite a, BillLite b) {
  if (a.isPaid != b.isPaid) return a.isPaid ? 1 : -1;
  return a.isPaid
      ? b.dueDate.compareTo(a.dueDate)
      : a.dueDate.compareTo(b.dueDate);
}

// ------------------------------------------------------------------ money

/// "1,234.5" / "₹ 99" / "12.30" -> paise. Null if invalid.
int? parseRupeesToPaise(String input) {
  final s = input.replaceAll(RegExp(r'[₹,\s]'), '');
  final m = RegExp(r'^(\d{1,9})(?:\.(\d{1,2}))?$').firstMatch(s);
  if (m == null) return null;
  final whole = int.parse(m.group(1)!);
  final frac = (m.group(2) ?? '').padRight(2, '0');
  return whole * 100 + int.parse(frac);
}

String formatRupees(int paise) {
  final whole = paise % 100 == 0;
  return NumberFormat.currency(
    locale: 'en_IN',
    symbol: '₹',
    decimalDigits: whole ? 0 : 2,
  ).format(paise / 100);
}

/// Value for an editable text field.
String paiseToInput(int paise) =>
    paise % 100 == 0 ? '${paise ~/ 100}' : (paise / 100).toStringAsFixed(2);
