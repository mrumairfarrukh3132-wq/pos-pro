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

  test('uses exact half-up rounding in paisa', () {
    final totals = BillingTotals.calculate(
      subtotalMinor: 1,
      discountType: 'fixed',
      discountValue: 0,
      taxBasisPoints: 5000,
      serviceBasisPoints: 0,
    );
    expect(totals.taxMinor, 1);
  });

  test('supports zero and full percentage boundaries', () {
    final zero = BillingTotals.calculate(
      subtotalMinor: 999,
      discountType: 'percent',
      discountValue: 0,
      taxBasisPoints: 0,
      serviceBasisPoints: 0,
    );
    expect(zero.totalMinor, 999);

    final full = BillingTotals.calculate(
      subtotalMinor: 999,
      discountType: 'percent',
      discountValue: 10000,
      taxBasisPoints: 10000,
      serviceBasisPoints: 10000,
    );
    expect(full.discountMinor, 999);
    expect(full.totalMinor, 0);
  });

  test('rejects unsupported discount types and rates above 100 percent', () {
    expect(() => BillingTotals.calculate(
      subtotalMinor: 1000,
      discountType: 'unexpected',
      discountValue: 0,
      taxBasisPoints: 0,
      serviceBasisPoints: 0,
    ), throwsArgumentError);

    expect(() => BillingTotals.calculate(
      subtotalMinor: 1000,
      discountType: 'percent',
      discountValue: 0,
      taxBasisPoints: 10001,
      serviceBasisPoints: 0,
    ), throwsArgumentError);

    expect(() => BillingTotals.calculate(
      subtotalMinor: 1000,
      discountType: 'percent',
      discountValue: 10001,
      taxBasisPoints: 0,
      serviceBasisPoints: 0,
    ), throwsArgumentError);
  });

  test('rejects amounts outside supported safe range', () {
    expect(() => BillingTotals.calculate(
      subtotalMinor: 9000000000000001,
      discountType: 'fixed',
      discountValue: 0,
      taxBasisPoints: 0,
      serviceBasisPoints: 0,
    ), throwsArgumentError);
  });

  test('rejects a final total above the supported safe range', () {
    expect(() => BillingTotals.calculate(
      subtotalMinor: 9000000000000000,
      discountType: 'fixed',
      discountValue: 0,
      taxBasisPoints: 10000,
      serviceBasisPoints: 10000,
    ), throwsArgumentError);
  });

  test('calculates large valid amounts without floating-point precision loss', () {
    final totals = BillingTotals.calculate(
      subtotalMinor: 9000000000000000,
      discountType: 'percent',
      discountValue: 1250,
      taxBasisPoints: 875,
      serviceBasisPoints: 250,
    );
    expect(totals.discountMinor, 1125000000000000);
    expect(totals.taxMinor, 689062500000000);
    expect(totals.serviceChargeMinor, 196875000000000);
    expect(totals.totalMinor, 8760937500000000);
  });
}
