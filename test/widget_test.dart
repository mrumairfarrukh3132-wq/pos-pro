import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pos_pro/features/dashboard/dashboard_repository.dart';
import 'package:pos_pro/features/dashboard/dashboard_screen.dart';

void main() {
  testWidgets('shows POS PRO dashboard', (tester) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          dashboardMetricsProvider.overrideWith((ref) async => const DashboardMetrics(
            salesMinor: 0,
            ordersToday: 0,
            runningOrders: 0,
            freeTables: 0,
            currencyCode: 'PKR',
          )),
        ],
        child: const MaterialApp(home: DashboardScreen()),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('POS PRO'), findsOneWidget);
    expect(find.text('Restaurant overview'), findsOneWidget);
  });
}
