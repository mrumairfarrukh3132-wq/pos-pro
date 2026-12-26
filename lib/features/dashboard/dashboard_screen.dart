import 'dart:io';

import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/database/database_provider.dart';
import '../../core/branding/restaurant_logo.dart';
import '../../core/widgets/pos_navigation.dart';
import '../settings/restaurant_profile_provider.dart';
import 'dashboard_repository.dart';

final dashboardMetricsProvider = FutureProvider<DashboardMetrics>((ref) async {
  final database = await ref.watch(posDatabaseProvider.future);
  final profile = await ref.watch(restaurantProfileProvider.future);
  return DashboardRepository(database).load(profile.branchId, profile.currencyCode);
});

class DashboardScreen extends ConsumerStatefulWidget {
  const DashboardScreen({super.key});

  @override
  ConsumerState<DashboardScreen> createState() => _DashboardScreenState();
}

class _DashboardScreenState extends ConsumerState<DashboardScreen> {
  @override
  Widget build(BuildContext context) {
    final metrics = ref.watch(dashboardMetricsProvider);
    final data = metrics.asData?.value;
    final logoPath = ref.watch(restaurantLogoPathProvider).asData?.value;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final muted = Theme.of(context).colorScheme.onSurface.withValues(alpha: .62);
    return Scaffold(
      drawer: const PosNavigationDrawer(),
      bottomNavigationBar: const PosBottomNavigationBar(),
      appBar: AppBar(leading: const PosMenuButton(),
        title: const Row(children: [
          _BrandMark(size: 34, logoPath: logoPath),
          SizedBox(width: 10),
          Text('POS PRO'),
        ]),
        actions: [
          IconButton(
            tooltip: 'Search POS PRO',
            onPressed: () => PosQuickSearch.show(context),
            icon: const Icon(Icons.search_rounded),
          ),
          IconButton(
            tooltip: 'Refresh dashboard',
            onPressed: () => ref.invalidate(dashboardMetricsProvider),
            icon: const Icon(Icons.refresh_rounded),
          ),
          IconButton(
            tooltip: 'Settings',
            onPressed: () => context.push('/settings'),
            icon: const Icon(Icons.settings_outlined),
          ),
          const SizedBox(width: 6),
        ],
      ),
      body: SafeArea(
        child: LayoutBuilder(builder: (context, constraints) {
          final wide = constraints.maxWidth >= 700;
          final columns = wide ? 3 : 2;
          return ListView(
            padding: EdgeInsets.fromLTRB(wide ? 28 : 18, 12, wide ? 28 : 18, 28),
            children: [
              Container(
                padding: const EdgeInsets.all(22),
                decoration: BoxDecoration(
                  gradient: const LinearGradient(
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                    colors: [Color(0xFF7168F7), Color(0xFF4941B9), Color(0xFF29245F)],
                  ),
                  borderRadius: BorderRadius.circular(26),
                  boxShadow: [BoxShadow(color: const Color(0xFF6258E8).withValues(alpha: .22), blurRadius: 24, offset: const Offset(0, 12))],
                ),
                child: Stack(children: [
                  Positioned(right: -12, top: -16, child: Icon(Icons.point_of_sale_rounded, size: 118, color: Colors.white.withValues(alpha: .09))),
                  Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                      decoration: BoxDecoration(color: Colors.white.withValues(alpha: .16), borderRadius: BorderRadius.circular(30)),
                      child: const Text('RESTAURANT MANAGEMENT', style: TextStyle(color: Colors.white, fontSize: 10, fontWeight: FontWeight.w800, letterSpacing: 1.1)),
                    ),
                    const SizedBox(height: 17),
                    const Text('Your business,\none smart dashboard.', style: TextStyle(color: Colors.white, fontSize: 25, height: 1.13, fontWeight: FontWeight.w800, letterSpacing: -.6)),
                    const SizedBox(height: 9),
                    Text('Manage sales, kitchen, inventory and your team.', style: TextStyle(color: Colors.white.withValues(alpha: .78), fontSize: 12)),
                    const SizedBox(height: 18),
                    FilledButton.icon(
                      style: FilledButton.styleFrom(backgroundColor: Colors.white, foregroundColor: const Color(0xFF5147D9), padding: const EdgeInsets.symmetric(horizontal: 16)),
                      onPressed: () => context.go('/billing'),
                      icon: const Icon(Icons.add_rounded, size: 19),
                      label: const Text('New sale'),
                    ),
                  ]),
                ]),
              ),
              const SizedBox(height: 25),
              Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
                Text('Restaurant overview', style: Theme.of(context).textTheme.titleLarge),
                Text('LIVE OVERVIEW', style: TextStyle(color: muted, fontSize: 9, fontWeight: FontWeight.w800, letterSpacing: 1)),
              ]),
              const SizedBox(height: 12),
              GridView.count(
                crossAxisCount: columns,
                shrinkWrap: true,
                physics: const NeverScrollableScrollPhysics(),
                crossAxisSpacing: 11,
                mainAxisSpacing: 11,
                childAspectRatio: wide ? 2.05 : 1.62,
                children: [
                  _MetricCard(title: 'Today sales', value: data?.formattedSales ?? (metrics.isLoading ? '...' : '—'), icon: Icons.payments_outlined, tint: Color(0xFF35C9A5)),
                  _MetricCard(title: 'Orders today', value: data?.ordersToday.toString() ?? (metrics.isLoading ? '...' : '—'), icon: Icons.receipt_long_outlined, tint: Color(0xFF7C72FF)),
                  _MetricCard(title: 'Running orders', value: data?.runningOrders.toString() ?? (metrics.isLoading ? '...' : '—'), icon: Icons.hourglass_top_rounded, tint: Color(0xFFFFB454)),
                  _MetricCard(title: 'Free tables', value: data?.freeTables.toString() ?? (metrics.isLoading ? '...' : '—'), icon: Icons.table_restaurant_outlined, tint: Color(0xFF55A8F5)),
                ],
              ),
              const SizedBox(height: 26),
              Text('Operations', style: Theme.of(context).textTheme.titleLarge),
              const SizedBox(height: 4),
              Text('Everything you need to run the restaurant.', style: TextStyle(color: muted, fontSize: 12)),
              const SizedBox(height: 13),
              GridView.count(
                crossAxisCount: wide ? 3 : 2,
                shrinkWrap: true,
                physics: const NeverScrollableScrollPhysics(),
                crossAxisSpacing: 11,
                mainAxisSpacing: 11,
                childAspectRatio: wide ? 1.8 : 1.35,
                children: [
                  _ActionCard(icon: Icons.restaurant_menu_rounded, title: 'Menu', subtitle: 'Items & prices', onTap: () => context.go('/menu')),
                  _ActionCard(icon: Icons.add_shopping_cart_rounded, title: 'New sale', subtitle: 'Create a bill', onTap: () => context.go('/billing')),
                  _ActionCard(icon: Icons.soup_kitchen_rounded, title: 'Kitchen orders', subtitle: 'KOT & preparation', onTap: () => context.go('/kot')),
                  _ActionCard(icon: Icons.table_bar_rounded, title: 'Tables & halls', subtitle: 'Seating & status', onTap: () => context.go('/tables')),
                  _ActionCard(icon: Icons.print_rounded, title: 'Printers', subtitle: 'Receipts & devices', onTap: () => context.go('/printers')),
                  _ActionCard(icon: Icons.point_of_sale_rounded, title: 'Cash & shifts', subtitle: 'Cashier operations', onTap: () => context.go('/shifts')),
                  _ActionCard(icon: Icons.bar_chart_rounded, title: 'Reports', subtitle: 'Sales performance', onTap: () => context.go('/reports')),
                  _ActionCard(icon: Icons.inventory_2_rounded, title: 'Inventory', subtitle: 'Stock & expenses', onTap: () => context.go('/inventory')),
                  _ActionCard(icon: Icons.people_alt_rounded, title: 'Customers', subtitle: 'History & loyalty', onTap: () => context.go('/customers')),
                  _ActionCard(icon: Icons.admin_panel_settings_rounded, title: 'Team & security', subtitle: 'Roles & permissions', onTap: () => context.go('/security')),
                  _ActionCard(icon: Icons.account_tree_rounded, title: 'Branches & sync', subtitle: 'Devices & branches', onTap: () => context.go('/sync')),
                  _ActionCard(icon: Icons.tune_rounded, title: 'Settings', subtitle: 'Restaurant profile', onTap: () => context.go('/settings')),
                  _ActionCard(icon: Icons.backup_outlined, title: 'Backup & restore', subtitle: 'Protect local data', onTap: () => context.go('/backup')),
                  _ActionCard(icon: Icons.soup_kitchen_outlined, title: 'Kitchen stations', subtitle: 'Departments', onTap: () => context.go('/kitchen-departments')),
                ],
              ),
              const SizedBox(height: 22),
              Center(child: Text('POS PRO  •  Offline-first restaurant management', style: TextStyle(color: muted, fontSize: 10))),
              if (!isDark) const SizedBox(height: 4),
            ],
          );
        }),
      ),
    );
  }
}

class _BrandMark extends StatelessWidget {
  const _BrandMark({required this.size, this.logoPath});
  final double size;
  final String? logoPath;

  @override
  Widget build(BuildContext context) => ClipRRect(
        borderRadius: BorderRadius.circular(12),
        child: SizedBox(
          width: size,
          height: size,
          child: logoPath != null && File(logoPath!).existsSync()
              ? Image.file(File(logoPath!), fit: BoxFit.cover)
              : Image.asset('assets/branding/pos_pro_icon.png', fit: BoxFit.cover),
        ),
      );
}

class _MetricCard extends StatefulWidget {
  const _MetricCard({required this.title, required this.value, required this.icon, required this.tint});
  final String title, value;
  final IconData icon;
  final Color tint;
  @override
  State<_MetricCard> createState() => _MetricCardState();
}

class _MetricCardState extends State<_MetricCard> {
  bool _visible = false;
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) { if (mounted) setState(() => _visible = true); });
  }
  @override
  Widget build(BuildContext context) => AnimatedOpacity(
    opacity: _visible ? 1 : 0,
    duration: const Duration(milliseconds: 420),
    curve: Curves.easeOut,
    child: AnimatedSlide(
      offset: _visible ? Offset.zero : const Offset(0, .08),
      duration: const Duration(milliseconds: 420),
      curve: Curves.easeOutCubic,
      child: Card(child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
          Container(width: 34, height: 34, decoration: BoxDecoration(color: widget.tint.withValues(alpha: .13), borderRadius: BorderRadius.circular(11)), child: Icon(widget.icon, color: widget.tint, size: 19)),
          Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(widget.value, maxLines: 1, style: Theme.of(context).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w800)),
            const SizedBox(height: 2),
            Text(widget.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: Theme.of(context).textTheme.bodySmall?.copyWith(fontSize: 10)),
          ]),
        ]),
      )),
    ),
  );
}

class _ActionCard extends StatefulWidget {
  const _ActionCard({required this.icon, required this.title, required this.subtitle, required this.onTap});
  final IconData icon;
  final String title, subtitle;
  final VoidCallback onTap;
  @override
  State<_ActionCard> createState() => _ActionCardState();
}

class _ActionCardState extends State<_ActionCard> {
  bool _pressed = false;
  @override
  Widget build(BuildContext context) => AnimatedScale(
    scale: _pressed ? .97 : 1,
    duration: const Duration(milliseconds: 120),
    child: Card(child: InkWell(
      borderRadius: BorderRadius.circular(22),
      onTap: widget.onTap,
      onHighlightChanged: (value) => setState(() => _pressed = value),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
          Container(width: 37, height: 37, decoration: BoxDecoration(color: const Color(0xFF756BFF).withValues(alpha: .13), borderRadius: BorderRadius.circular(12)), child: Icon(widget.icon, color: const Color(0xFF887FFF), size: 20)),
          Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(widget.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 12)),
            const SizedBox(height: 3),
            Text(widget.subtitle, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: Theme.of(context).colorScheme.onSurface.withValues(alpha: .58), fontSize: 10)),
          ]),
        ]),
      ),
    )),
  );
}
