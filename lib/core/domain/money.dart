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
    final rupees = minorUnits ~/ 100;
    final paisa = (minorUnits.abs() % 100).toString().padLeft(2, '0');
    return 'Rs $rupees.$paisa';
  }
}
