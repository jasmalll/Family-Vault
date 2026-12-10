import 'package:family_vault/features/bills/domain/bill_logic.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final now = DateTime(2026, 12, 10, 14, 0);

  BillLite bill(int paise, DateTime due, {bool paid = false}) =>
      (amountPaise: paise, dueDate: due, isPaid: paid);

  group('status', () {
    test('paid, overdue, due soon, upcoming', () {
      BillStatus s(DateTime d, {bool paid = false}) =>
          billStatus(dueDate: d, isPaid: paid, now: now);
      expect(s(DateTime(2026, 12, 1), paid: true), BillStatus.paid);
      expect(s(DateTime(2026, 12, 9)), BillStatus.overdue); // yesterday
      expect(s(DateTime(2026, 12, 10)), BillStatus.dueSoon); // today is not overdue
      expect(s(DateTime(2026, 12, 17)), BillStatus.dueSoon); // +7
      expect(s(DateTime(2026, 12, 18)), BillStatus.upcoming); // +8
    });

    test('time of day does not matter', () {
      expect(
        billStatus(
            dueDate: DateTime(2026, 12, 10, 0, 1),
            isPaid: false,
            now: DateTime(2026, 12, 10, 23, 59)),
        BillStatus.dueSoon,
      );
    });
  });

  test('summary counts and sums by status', () {
    final summary = summarizeBills([
      bill(100000, DateTime(2026, 12, 1)), // overdue
      bill(50000, DateTime(2026, 12, 5)), // overdue
      bill(25000, DateTime(2026, 12, 12)), // due soon
      bill(70000, DateTime(2027, 1, 20)), // upcoming
      bill(999999, DateTime(2026, 11, 1), paid: true), // ignored
    ], now);
    expect(summary.unpaidCount, 4);
    expect(summary.unpaidPaise, 245000);
    expect(summary.overdueCount, 2);
    expect(summary.overduePaise, 150000);
    expect(summary.dueSoonCount, 1);
    expect(summary.dueSoonPaise, 25000);
  });

  group('recurrence', () {
    test('monthly, quarterly, yearly', () {
      expect(nextDueDate(DateTime(2026, 12, 15), Recurrence.monthly), DateTime(2027, 1, 15));
      expect(nextDueDate(DateTime(2026, 11, 20), Recurrence.quarterly), DateTime(2027, 2, 20));
      expect(nextDueDate(DateTime(2026, 6, 1), Recurrence.yearly), DateTime(2027, 6, 1));
      expect(nextDueDate(DateTime(2026, 6, 1), Recurrence.none), DateTime(2026, 6, 1));
    });

    test('end-of-month and leap-day clamping', () {
      expect(nextDueDate(DateTime(2027, 1, 31), Recurrence.monthly), DateTime(2027, 2, 28));
      expect(nextDueDate(DateTime(2028, 1, 31), Recurrence.monthly), DateTime(2028, 2, 29));
      expect(nextDueDate(DateTime(2028, 2, 29), Recurrence.yearly), DateTime(2029, 2, 28));
      expect(nextDueDate(DateTime(2026, 11, 30), Recurrence.quarterly), DateTime(2027, 2, 28));
    });

    test('keys round trip and unknown keys fall back to none', () {
      for (final r in Recurrence.values) {
        expect(Recurrence.fromKey(r.key), r);
      }
      expect(Recurrence.fromKey('weekly'), Recurrence.none);
    });
  });

  test('unpaid bills sort by due date, paid ones last', () {
    final list = [
      bill(1, DateTime(2026, 12, 20)),
      bill(2, DateTime(2026, 12, 1), paid: true),
      bill(3, DateTime(2026, 12, 5)),
      bill(4, DateTime(2026, 11, 1), paid: true),
    ]..sort(compareBills);
    expect(list.map((b) => b.amountPaise), [3, 1, 2, 4]);
  });

  group('money', () {
    test('parse rupees to paise', () {
      expect(parseRupeesToPaise('1250'), 125000);
      expect(parseRupeesToPaise('1,250.5'), 125050);
      expect(parseRupeesToPaise('₹ 99.99'), 9999);
      expect(parseRupeesToPaise('0.05'), 5);
      expect(parseRupeesToPaise(''), isNull);
      expect(parseRupeesToPaise('12.345'), isNull);
      expect(parseRupeesToPaise('-5'), isNull);
      expect(parseRupeesToPaise('abc'), isNull);
    });

    test('format rupees', () {
      expect(formatRupees(50000), startsWith('₹'));
      expect(formatRupees(50000), contains('500'));
      expect(formatRupees(50000), isNot(contains('.')));
      expect(formatRupees(12345678), contains('1,23,456')); // Indian grouping
      expect(formatRupees(12345678), contains('.78'));
    });

    test('paiseToInput', () {
      expect(paiseToInput(125000), '1250');
      expect(paiseToInput(125050), '1250.50');
    });
  });
}
