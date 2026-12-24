/// All inputs and outputs are integer paisa.
class ShiftCashCalculator {
  const ShiftCashCalculator({
    required this.openingCash,
    required this.cashSales,
    required this.cashReceived,
    required this.cashRefunds,
    required this.cashExpenses,
    required this.cashPaidOut,
    required this.cashDeposits,
  });

  final int openingCash;
  final int cashSales;
  final int cashReceived;
  final int cashRefunds;
  final int cashExpenses;
  final int cashPaidOut;
  final int cashDeposits;

  int get expectedClosing =>
      openingCash +
      cashSales +
      cashReceived -
      cashRefunds -
      cashExpenses -
      cashPaidOut -
      cashDeposits;

  int difference(int actualCountedCash) =>
      actualCountedCash - expectedClosing;
}
