import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import '../../features/security/session_store.dart';

class PosMenuButton extends StatelessWidget {
  const PosMenuButton({super.key});

  @override
  Widget build(BuildContext context) => Builder(builder: (scaffoldContext) {
        final canPop = GoRouter.of(context).canPop();
        return IconButton(
          tooltip: canPop ? 'Back' : 'Open navigation menu',
          icon: Icon(canPop ? Icons.arrow_back_rounded : Icons.menu_rounded),
          onPressed: () {
            if (canPop) {
              context.pop();
            } else {
              Scaffold.of(scaffoldContext).openDrawer();
            }
          },
        );
      });
}

class PosNavigationDrawer extends StatelessWidget {
  const PosNavigationDrawer({super.key});

  static const _groups = <_PosNavGroup>[
    _PosNavGroup('OVERVIEW', [
      _PosNavItem('Home', Icons.space_dashboard_rounded, '/dashboard'),
      _PosNavItem('My account & PIN', Icons.person_outline_rounded, '/account'),
    ]),
    _PosNavGroup('SALES & SERVICE', [
      _PosNavItem('New order', Icons.add_shopping_cart_rounded, '/billing'),
      _PosNavItem('Pending orders & billing', Icons.receipt_long_rounded, '/open-orders'),
      _PosNavItem('Kitchen orders (KOT)', Icons.soup_kitchen_rounded, '/kot'),
      _PosNavItem('Tables & halls', Icons.table_restaurant_rounded, '/tables'),
      _PosNavItem('Kitchen stations', Icons.kitchen_rounded, '/kitchen-departments'),
    ]),
    _PosNavGroup('CATALOG & CUSTOMERS', [
      _PosNavItem('Menu & prices', Icons.restaurant_menu_rounded, '/menu'),
      _PosNavItem('Inventory & expenses', Icons.inventory_2_rounded, '/inventory'),
      _PosNavItem('Customers & loyalty', Icons.people_alt_rounded, '/customers'),
    ]),
    _PosNavGroup('FINANCE & REPORTS', [
      _PosNavItem('Cash drawer & shifts', Icons.point_of_sale_rounded, '/shifts'),
      _PosNavItem('Bill refunds', Icons.currency_exchange_rounded, '/refunds'),
      _PosNavItem('Bill refunds', Icons.currency_exchange_rounded, '/refunds'),
    _PosNavItem('Sales reports', Icons.query_stats_rounded, '/reports'),
    ]),
    _PosNavGroup('MANAGEMENT & SETTINGS', [
      _PosNavItem('Staff & permissions', Icons.admin_panel_settings_rounded, '/security'),
      _PosNavItem('Order takers', Icons.badge_outlined, '/order-takers'),
      _PosNavItem('QR self-ordering', Icons.qr_code_2_rounded, '/qr-menu'),
      _PosNavItem('Branches & device sync', Icons.sync_alt_rounded, '/sync'),
      _PosNavItem('Printers', Icons.print_rounded, '/printers'),
      _PosNavItem('Backup & restore', Icons.backup_rounded, '/backup'),
      _PosNavItem('Restaurant settings & logo', Icons.storefront_rounded, '/settings'),
    ]),
  ];

  @override
  Widget build(BuildContext context) => FutureBuilder<String>(
    future: PosSessionStore.roles(),
    builder: (context, roleSnapshot) {
    if (!roleSnapshot.hasData) return const Drawer(child: Center(child: CircularProgressIndicator()));
    final role = (roleSnapshot.data ?? '').toLowerCase();
    final kitchenOnly = role.contains('kitchen');
    final orderTakerOnly = role.contains('order taker') || role.contains('waiter') || role.contains('customer') || role.contains('customer');
    final groups = kitchenOnly
      ? const [_PosNavGroup('KITCHEN', [_PosNavItem('Kitchen orders (KOT)', Icons.soup_kitchen_rounded, '/kot')])]
      : orderTakerOnly
        ? const [_PosNavGroup('ORDER TAKING', [_PosNavItem('New order', Icons.add_shopping_cart_rounded, '/billing'), _PosNavItem('My account & PIN', Icons.person_outline_rounded, '/account')])]
        : _groups;
    final current = GoRouterState.of(context).uri.path;
    final colors = Theme.of(context).colorScheme;
    return Drawer(
      width: MediaQuery.sizeOf(context).width * .84 > 340
          ? 340
          : MediaQuery.sizeOf(context).width * .84,
      child: SafeArea(
        child: Column(
          children: [
            Container(
              width: double.infinity,
              padding: const EdgeInsets.fromLTRB(20, 22, 20, 18),
              decoration: BoxDecoration(
                gradient: const LinearGradient(
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                  colors: [Color(0xFF342B8F), Color(0xFF756BFF), Color(0xFF29245F)],
                ),
              ),
              child: Row(
                children: [
                  ClipRRect(
                    borderRadius: BorderRadius.circular(15),
                    child: Image.asset(
                      'assets/branding/pos_pro_icon.png',
                      width: 58,
                      height: 58,
                      fit: BoxFit.cover,
                    ),
                  ),
                  const SizedBox(width: 14),
                  const Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('POS PRO', style: TextStyle(color: Colors.white, fontSize: 21, fontWeight: FontWeight.w900, letterSpacing: .4)),
                        SizedBox(height: 4),
                        Text('RESTAURANT MANAGEMENT', style: TextStyle(color: Colors.white70, fontSize: 9, fontWeight: FontWeight.w800, letterSpacing: 1.15)),
                      ],
                    ),
                  ),
                  IconButton(
                    tooltip: 'Close menu',
                    onPressed: () => Navigator.pop(context),
                    icon: const Icon(Icons.close_rounded, color: Colors.white),
                  ),
                ],
              ),
            ),
            Expanded(
              child: ListView(
                padding: const EdgeInsets.fromLTRB(12, 12, 12, 18),
                children: [
                  for (final group in groups) ...[
                    Padding(
                      padding: const EdgeInsets.fromLTRB(12, 16, 12, 7),
                      child: Text(
                        group.title,
                        style: TextStyle(color: colors.onSurface.withValues(alpha: .48), fontSize: 10, fontWeight: FontWeight.w900, letterSpacing: 1.1),
                      ),
                    ),
                    for (final item in group.items)
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 2),
                        child: ListTile(
                          dense: true,
                          visualDensity: const VisualDensity(vertical: -1),
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(13)),
                          selected: current == item.route,
                          selectedTileColor: colors.primary.withValues(alpha: .12),
                          leading: Icon(item.icon, size: 21, color: current == item.route ? colors.primary : colors.onSurface.withValues(alpha: .72)),
                          title: Text(item.title, style: TextStyle(fontSize: 13, fontWeight: current == item.route ? FontWeight.w800 : FontWeight.w600)),
                          trailing: current == item.route ? Icon(Icons.circle, size: 7, color: colors.primary) : null,
                          onTap: () {
                            Navigator.pop(context);
                            if (current != item.route) {
                              WidgetsBinding.instance.addPostFrameCallback((_) {
                                if (context.mounted) context.push(item.route);
                              });
                            }
                          },
                        ),
                      ),
                  ],
                ],
              ),
            ),
            ListTile(
              leading: const Icon(Icons.logout_rounded),
              title: const Text('Logout'),
              onTap: () async {
                await PosSessionStore.signOut();
                if (context.mounted) context.go('/login');
              },
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 10, 20, 16),
              child: Row(
                children: [
                  Icon(Icons.offline_bolt_rounded, color: colors.primary, size: 17),
                  const SizedBox(width: 8),
                  Text('Offline-first • Secure local data', style: TextStyle(color: colors.onSurface.withValues(alpha: .55), fontSize: 10, fontWeight: FontWeight.w600)),
                ],
              ),
            ),
          ],
        ),
      ),
    );
    },
  );
}

class PosBottomNavigationBar extends StatelessWidget {
  const PosBottomNavigationBar({super.key});

  static const _routes = ['/dashboard', '/billing', '/kot', '/open-orders'];

  @override
  Widget build(BuildContext context) => FutureBuilder<String>(
    future: PosSessionStore.roles(),
    builder: (context, snapshot) {
      if (!snapshot.hasData) return const SizedBox.shrink();
      final role = (snapshot.data ?? '').toLowerCase();
      if (role.contains('kitchen')) {
        return NavigationBar(
          height: 64,
          destinations: const [NavigationDestination(icon: Icon(Icons.soup_kitchen_rounded), label: 'Kitchen KOT')],
          selectedIndex: 0,
          onDestinationSelected: (_) => context.go('/kot'),
        );
      }
      if (role.contains('order taker') || role.contains('waiter')) {
        return NavigationBar(
          height: 64,
          destinations: const [NavigationDestination(icon: Icon(Icons.add_shopping_cart_rounded), label: 'Take order')],
          selectedIndex: 0,
          onDestinationSelected: (_) => context.go('/billing'),
        );
      }
      final current = GoRouterState.of(context).uri.path;
      final selected = _routes.indexOf(current);
      return NavigationBar(
        height: 68,
        selectedIndex: selected < 0 ? 0 : selected,
        labelBehavior: NavigationDestinationLabelBehavior.alwaysShow,
        onDestinationSelected: (index) {
          if (index == 4) {
            Scaffold.of(context).openDrawer();
          } else {
            final route = _routes[index];
            if (current != route) context.go(route);
          }
        },
        destinations: const [
          NavigationDestination(icon: Icon(Icons.home_outlined), selectedIcon: Icon(Icons.home_rounded), label: 'Home'),
          NavigationDestination(icon: Icon(Icons.add_shopping_cart_outlined), selectedIcon: Icon(Icons.add_shopping_cart_rounded), label: 'New order'),
          NavigationDestination(icon: Icon(Icons.soup_kitchen_outlined), selectedIcon: Icon(Icons.soup_kitchen_rounded), label: 'KOT'),
          NavigationDestination(icon: Icon(Icons.receipt_long_outlined), selectedIcon: Icon(Icons.receipt_long_rounded), label: 'Pending orders'),
          NavigationDestination(icon: Icon(Icons.menu_rounded), selectedIcon: Icon(Icons.menu_open_rounded), label: 'Menu'),
        ],
      );
    },
  );
}

class PosQuickSearch {
  static const _items = <_PosNavItem>[
    _PosNavItem('Home dashboard', Icons.home_rounded, '/dashboard'),
    _PosNavItem('New order / billing', Icons.add_shopping_cart_rounded, '/billing'),
    _PosNavItem('Kitchen orders / KOT', Icons.soup_kitchen_rounded, '/kot'),
    _PosNavItem('Tables and halls', Icons.table_restaurant_rounded, '/tables'),
    _PosNavItem('Menu and prices', Icons.restaurant_menu_rounded, '/menu'),
    _PosNavItem('Inventory and expenses', Icons.inventory_2_rounded, '/inventory'),
    _PosNavItem('Customers and loyalty', Icons.people_alt_rounded, '/customers'),
    _PosNavItem('Cash drawer and shifts', Icons.point_of_sale_rounded, '/shifts'),
    _PosNavItem('Sales reports', Icons.query_stats_rounded, '/reports'),
    _PosNavItem('Staff and permissions', Icons.admin_panel_settings_rounded, '/security'),
    _PosNavItem('Printers and receipts', Icons.print_rounded, '/printers'),
    _PosNavItem('Branches and sync', Icons.sync_rounded, '/sync'),
    _PosNavItem('Backup and restore', Icons.backup_rounded, '/backup'),
    _PosNavItem('Restaurant settings and logo', Icons.settings_rounded, '/settings'),
  ];

  static Future<void> show(BuildContext context) async {
    final controller = TextEditingController();
    final route = await showDialog<String>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, setState) {
          final query = controller.text.trim().toLowerCase();
          final results = _items.where((item) => item.title.toLowerCase().contains(query)).toList();
          return AlertDialog(
            title: const Text('Search POS PRO'),
            content: SizedBox(
              width: 420,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  TextField(
                    controller: controller,
                    autofocus: true,
                    onChanged: (_) => setState(() {}),
                    decoration: const InputDecoration(prefixIcon: Icon(Icons.search_rounded), hintText: 'Search orders, KOT, inventory...'),
                  ),
                  const SizedBox(height: 10),
                  Flexible(
                    child: results.isEmpty
                        ? const Padding(padding: EdgeInsets.all(18), child: Text('No matching section found.'))
                        : ListView.builder(
                            shrinkWrap: true,
                            itemCount: results.length,
                            itemBuilder: (context, index) {
                              final item = results[index];
                              return ListTile(
                                leading: Icon(item.icon),
                                title: Text(item.title),
                                onTap: () => Navigator.pop(dialogContext, item.route),
                              );
                            },
                          ),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
    controller.dispose();
    if (route != null && context.mounted) context.push(route);
  }
}

class _PosNavGroup {
  const _PosNavGroup(this.title, this.items);
  final String title;
  final List<_PosNavItem> items;
}

class _PosNavItem {
  const _PosNavItem(this.title, this.icon, this.route);
  final String title;
  final IconData icon;
  final String route;
}
