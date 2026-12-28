class BillingTotals {
  const BillingTotals({
    required this.subtotalMinor,
    required this.discountMinor,
    required this.taxMinor,
    required this.serviceChargeMinor,
  });

  static const int _maxMinorUnits = 9000000000000000;
  static const int _basisPointDenominator = 10000;

  final int subtotalMinor;
  final int discountMinor;
  final int taxMinor;
  final int serviceChargeMinor;

  int get taxableMinor => subtotalMinor - discountMinor;
  int get totalMinor => taxableMinor + taxMinor + serviceChargeMinor;

  /// Calculates a percentage of an integer paisa amount without floating point.
  /// Half values are rounded away from zero (all inputs are non-negative).
  static int _percentageOf(int amountMinor, int basisPoints) {
    if (basisPoints < 0 || basisPoints > _basisPointDenominator) {
      throw ArgumentError('Percentage rate must be between 0% and 100%.');
    }
    final numerator = BigInt.from(amountMinor) * BigInt.from(basisPoints);
    final rounded = (numerator + BigInt.from(_basisPointDenominator ~/ 2)) ~/
        BigInt.from(_basisPointDenominator);
    return rounded.toInt();
  }

  static BillingTotals calculate({
    required int subtotalMinor,
    required String discountType,
    required int discountValue,
    required int taxBasisPoints,
    required int serviceBasisPoints,
  }) {
    if (subtotalMinor < 0 || subtotalMinor > _maxMinorUnits ||
        discountValue < 0 || taxBasisPoints < 0 || serviceBasisPoints < 0) {
      throw ArgumentError('Amounts and rates are outside the supported range.');
    }
    if (discountType != 'percent' && discountType != 'fixed') {
      throw ArgumentError('Discount type must be percent or fixed.');
    }
    if (taxBasisPoints > _basisPointDenominator ||
        serviceBasisPoints > _basisPointDenominator) {
      throw ArgumentError('Tax and service rates cannot exceed 100%.');
    }

    final discount = discountType == 'percent'
        ? _percentageOf(subtotalMinor, discountValue)
        : discountValue;
    if (discount > subtotalMinor) {
      throw ArgumentError('Discount cannot exceed subtotal.');
    }
    final taxable = subtotalMinor - discount;
    final tax = _percentageOf(taxable, taxBasisPoints);
    final service = _percentageOf(taxable, serviceBasisPoints);
    if (BigInt.from(taxable) + BigInt.from(tax) + BigInt.from(service) >
        BigInt.from(_maxMinorUnits)) {
      throw ArgumentError('Bill total exceeds the supported amount range.');
    }
    return BillingTotals(
      subtotalMinor: subtotalMinor,
      discountMinor: discount,
      taxMinor: tax,
      serviceChargeMinor: service,
    );
  }
}
