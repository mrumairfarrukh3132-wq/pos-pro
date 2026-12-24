import 'package:flutter_test/flutter_test.dart';
import 'package:pos_pro/features/billing/billing_calculation.dart';

void main() {
  test('calculates percentage discount, tax and service charge in minor units', () {
    final totals = BillingTotals.calculate(
      subtotalMinor: 10000,
      discountType: 'percent',
      discountValue: 1000,
      taxBasisPoints: 500,
      serviceBasisPoints: 1000,
    );
    expect(totals.discountMinor, 1000);
    expect(totals.taxMinor, 450);
    expect(totals.serviceChargeMinor, 900);
    expect(totals.totalMinor, 10350);
  });

  test('supports fixed discount', () {
    final totals = BillingTotals.calculate(
      subtotalMinor: 5000,
      discountType: 'fixed',
      discountValue: 500,
      taxBasisPoints: 0,
      serviceBasisPoints: 0,
    );
    expect(totals.totalMinor, 4500);
  });

  test('rejects discount greater than subtotal', () {
    expect(() => BillingTotals.calculate(
      subtotalMinor: 1000,
      discountType: 'fixed',
      discountValue: 1001,
      taxBasisPoints: 0,
      serviceBasisPoints: 0,
    ), throwsArgumentError);
  });
}
