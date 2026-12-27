import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import 'core/theme/app_theme.dart';
import 'core/widgets/pos_motion.dart';
import 'features/dashboard/dashboard_screen.dart';
import 'features/menu/menu_screen.dart';
import 'features/settings/restaurant_settings_screen.dart';
import 'features/tables/tables_screen.dart';
import 'features/billing/billing_screen.dart';
import 'features/billing/open_orders_screen.dart';
import 'features/kot/kot_screen.dart';
import 'features/kot/kitchen_departments_screen.dart';
import 'features/printers/printer_settings_screen.dart';
import 'features/shifts/shifts_screen.dart';
import 'features/reports/reports_screen.dart';
import 'features/inventory/inventory_screen.dart';
import 'features/customers/customer_screen.dart';
import 'features/security/security_screen.dart';
import 'features/security/activity_audit_tracker.dart';
import 'features/security/activity_history_screen.dart';
import 'features/security/my_account_screen.dart';
import 'features/security/order_takers_screen.dart';
import 'features/security/permission_gate.dart';
import 'features/security/staff_login_screen.dart';
import 'features/security/app_entry_screen.dart';
import 'features/orders/order_taker_screen.dart';
import 'features/qr/qr_menu_screen.dart';
import 'features/sync/sync_screen.dart';
import 'features/backup/backup_screen.dart';

CustomTransitionPage<void> _page(GoRouterState state, Widget child) {
  return CustomTransitionPage<void>(
    key: state.pageKey,
    child: ActivityAuditTracker(route: state.uri.path, child: child),
    transitionDuration: const Duration(milliseconds: 280),
    reverseTransitionDuration: const Duration(milliseconds: 220),
    transitionsBuilder: (context, animation, secondaryAnimation, child) {
      final curved = CurvedAnimation(parent: animation, curve: Curves.easeOutCubic);
      return DarkModeWipe(
        animation: curved,
        child: FadeTransition(
          opacity: curved,
          child: SlideTransition(
            position: Tween<Offset>(begin: const Offset(0, .025), end: Offset.zero).animate(curved),
            child: ScaleTransition(
              scale: Tween<double>(begin: .985, end: 1).animate(curved),
              child: child,
            ),
          ),
        ),
      );
    },
  );
}

class PosProApp extends StatelessWidget {
  const PosProApp({super.key});

  @override
  Widget build(BuildContext context) {
    final router = GoRouter(
      routes: [
        GoRoute(path: '/', pageBuilder: (context, state) => _page(state, const AppEntryScreen())),
        GoRoute(path: '/login', pageBuilder: (context, state) => _page(state, const StaffLoginScreen())),
        GoRoute(path: '/dashboard', pageBuilder: (context, state) => _page(state, const PermissionGate(permission: 'dashboard.view', child: DashboardScreen()))),
        GoRoute(path: '/qr-menu', pageBuilder: (context, state) => _page(state, const PermissionGate(permission: 'settings.manage', child: QrMenuScreen()))),
        GoRoute(path: '/order-entry', pageBuilder: (context, state) => _page(state, const PermissionGate(permission: 'orders.create', child: OrderTakerScreen()))),
        GoRoute(path: '/sync', pageBuilder: (context, state) => _page(state, const PermissionGate(permission: 'settings.manage', child: SyncScreen()))),
        GoRoute(path: '/backup', pageBuilder: (context, state) => _page(state, const PermissionGate(permission: 'settings.manage', child: BackupScreen()))),
        GoRoute(path: '/settings', pageBuilder: (context, state) => _page(state, const PermissionGate(permission: 'settings.manage', child: RestaurantSettingsScreen()))),
        GoRoute(path: '/menu', pageBuilder: (context, state) => _page(state, const PermissionGate(permission: 'menu.manage', child: MenuScreen()))),
        GoRoute(path: '/tables', pageBuilder: (context, state) => _page(state, const PermissionGate(permission: 'tables.manage', child: TablesScreen()))),
        GoRoute(path: '/open-orders', pageBuilder: (context, state) => _page(state, const PermissionGate(permission: 'sales.create', child: OpenOrdersScreen()))),
        GoRoute(path: '/billing', pageBuilder: (context, state) => _page(state, const PermissionGate(permission: 'sales.create', child: BillingScreen()))),
        GoRoute(path: '/kot', pageBuilder: (context, state) => _page(state, const PermissionGate(permission: 'kot.manage', child: KotScreen()))),
        GoRoute(path: '/kitchen-departments', pageBuilder: (context, state) => _page(state, const PermissionGate(permission: 'kitchen.setup', child: KitchenDepartmentsScreen()))),
        GoRoute(path: '/printers', pageBuilder: (context, state) => _page(state, const PermissionGate(permission: 'settings.manage', child: PrinterSettingsScreen()))),
        GoRoute(path: '/shifts', pageBuilder: (context, state) => _page(state, const PermissionGate(permission: 'shifts.manage', allowWhenNoUsers: true, child: ShiftsScreen()))),
        GoRoute(path: '/reports', pageBuilder: (context, state) => _page(state, const PermissionGate(permission: 'reports.view', child: ReportsScreen()))),
        GoRoute(path: '/inventory', pageBuilder: (context, state) => _page(state, const PermissionGate(permission: 'inventory.manage', child: InventoryScreen()))),
        GoRoute(path: '/customers', pageBuilder: (context, state) => _page(state, const PermissionGate(permission: 'customers.manage', child: CustomerScreen()))),
        GoRoute(path: '/account', pageBuilder: (context, state) => _page(state, const MyAccountScreen())),
        GoRoute(path: '/order-takers', pageBuilder: (context, state) => _page(state, const PermissionGate(permission: 'users.manage', child: OrderTakersScreen()))),
        GoRoute(path: '/security', pageBuilder: (context, state) => _page(state, const PermissionGate(permission: 'users.manage', child: SecurityScreen()))),
        GoRoute(path: '/activity-history', pageBuilder: (context, state) => _page(state, const PermissionGate(permission: 'audit.view', child: ActivityHistoryScreen()))),
      ],
    );
    return MaterialApp.router(
      title: 'POS PRO',
      debugShowCheckedModeBanner: false,
      theme: AppTheme.light,
      darkTheme: AppTheme.dark,
      themeMode: ThemeMode.system,
      routerConfig: router,
    );
  }
}
