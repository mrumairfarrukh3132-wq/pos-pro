/// Monetary values are stored as integer minor units (paisa).
/// This avoids binary floating-point rounding errors in financial records.
class Money {
  const Money.fromMinor(this.minorUnits);

  final int minorUnits;

  static Money zero() => const Money.fromMinor(0);

  Money operator +(Money other) =>
      Money.fromMinor(minorUnits + other.minorUnits);

  Money operator -(Money other) =>
      Money.fromMinor(minorUnits - other.minorUnits);

  bool get isNegative => minorUnits < 0;

  String formatPkr() {
    final absolute = minorUnits.abs();
    final rupees = absolute ~/ 100;
    final paisa = (absolute % 100).toString().padLeft(2, '0');
    final sign = isNegative ? '-' : '';
    return 'Rs $sign$rupees.$paisa';
  }
}
