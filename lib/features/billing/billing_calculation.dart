class BillingTotals {
  const BillingTotals({
    required this.subtotalMinor,
    required this.discountMinor,
    required this.taxMinor,
    required this.serviceChargeMinor,
  });

  final int subtotalMinor;
  final int discountMinor;
  final int taxMinor;
  final int serviceChargeMinor;

  int get taxableMinor => subtotalMinor - discountMinor;
  int get totalMinor => taxableMinor + taxMinor + serviceChargeMinor;

  static BillingTotals calculate({
    required int subtotalMinor,
    required String discountType,
    required int discountValue,
    required int taxBasisPoints,
    required int serviceBasisPoints,
  }) {
    if (subtotalMinor < 0 || discountValue < 0 ||
        taxBasisPoints < 0 || serviceBasisPoints < 0) {
      throw ArgumentError('Amounts and rates cannot be negative.');
    }
    final discount = discountType == 'percent'
        ? (subtotalMinor * discountValue / 10000).round()
        : discountValue;
    if (discount > subtotalMinor) {
      throw ArgumentError('Discount cannot exceed subtotal.');
    }
    final taxable = subtotalMinor - discount;
    return BillingTotals(
      subtotalMinor: subtotalMinor,
      discountMinor: discount,
      taxMinor: (taxable * taxBasisPoints / 10000).round(),
      serviceChargeMinor: (taxable * serviceBasisPoints / 10000).round(),
    );
  }
}
