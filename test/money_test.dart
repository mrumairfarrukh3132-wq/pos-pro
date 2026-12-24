import 'package:flutter_test/flutter_test.dart';
import 'package:pos_pro/core/domain/money.dart';
import 'package:pos_pro/features/shifts/domain/shift_cash_calculator.dart';

void main() {
  group('Money', () {
    test('adds integer paisa without floating point rounding', () {
      const a = Money.fromMinor(1099);
      const b = Money.fromMinor(201);
      expect((a + b).minorUnits, 1300);
      expect((a + b).formatPkr(), 'Rs 13.00');
    });

    test('formats paisa', () {
      expect(const Money.fromMinor(105).formatPkr(), 'Rs 1.05');
    });
  });

  group('ShiftCashCalculator', () {
    test('calculates expected cash and over short', () {
      const calculator = ShiftCashCalculator(
        openingCash: 10000,
        cashSales: 25000,
        cashReceived: 500,
        cashRefunds: 1000,
        cashExpenses: 2000,
        cashPaidOut: 500,
        cashDeposits: 3000,
      );
      expect(calculator.expectedClosing, 29000);
      expect(calculator.difference(28500), -500);
    });
  });
}
