/// Monetary values are stored as integer minor units (paisa).
/// This avoids binary floating-point rounding errors in financial records.
class Money {
  /// Parses decimal input to an integer scale without using floating point.
  /// Extra fractional digits are rejected rather than silently rounded.
  static int parseScaled(
    String input, {
    int decimalPlaces = 2,
    bool allowNegative = false,
  }) {
    if (decimalPlaces < 0 || decimalPlaces > 6) {
      throw ArgumentError('decimalPlaces must be between 0 and 6.');
    }
    final value = input.trim().replaceAll(',', '');
    if (value.isEmpty) throw const FormatException('Amount is required.');
    final negative = value.startsWith('-');
    if (negative && !allowNegative) {
      throw const FormatException('Negative values are not allowed.');
    }
    final unsigned = (value.startsWith('-') || value.startsWith('+'))
        ? value.substring(1)
        : value;
    final parts = unsigned.split('.');
    bool digits(String text) =>
        text.isNotEmpty && text.codeUnits.every((unit) => unit >= 48 && unit <= 57);
    if (parts.length > 2 ||
        !digits(parts.first) ||
        (parts.length == 2 &&
            (decimalPlaces == 0 ||
                parts[1].length > decimalPlaces ||
                (parts[1].isNotEmpty && !digits(parts[1]))))) {
      throw FormatException(
        'Use a valid amount with up to $decimalPlaces decimal places.',
      );
    }
    final scale = BigInt.from(10).pow(decimalPlaces);
    final fractionText = parts.length == 1 ? '' : parts[1];
    final fraction = fractionText.isEmpty
        ? BigInt.zero
        : BigInt.parse(fractionText.padRight(decimalPlaces, '0'));
    final result = (BigInt.parse(parts.first) * scale + fraction) *
        BigInt.from(negative ? -1 : 1);
    if (result.abs() > BigInt.from(9000000000000000)) {
      throw const FormatException('Amount exceeds the supported range.');
    }
    return result.toInt();
  }

  static int parseMinorUnits(String input) =>
      parseScaled(input, decimalPlaces: 2);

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
