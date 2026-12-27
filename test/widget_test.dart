import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:pos_pro/features/dashboard/dashboard_repository.dart';
import 'package:pos_pro/features/dashboard/dashboard_screen.dart';

void main() {
  testWidgets('shows POS PRO dashboard', (tester) async {
    final router = GoRouter(
      initialLocation: '/dashboard',
      routes: [
        GoRoute(
          path: '/dashboard',
          builder: (context, state) => const DashboardScreen(),
        ),
      ],
    );
    addTearDown(router.dispose);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          dashboardMetricsProvider.overrideWith((ref) async => const DashboardMetrics(
            salesMinor: 0,
            ordersToday: 0,
            runningOrders: 0,
            freeTables: 0,
            pendingBills: 0,
            expensesTodayMinor: 0,
            hourlySalesMinor: {},
            currencyCode: 'PKR',
          )),
        ],
        child: MaterialApp.router(routerConfig: router),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('POS PRO'), findsOneWidget);
    expect(find.text('Restaurant overview'), findsOneWidget);
    expect(find.text('Pending bills'), findsOneWidget);
    expect(find.text('Today expenses'), findsOneWidget);
    expect(find.text(\"Today's sales by hour\"), findsOneWidget);
  });
}
