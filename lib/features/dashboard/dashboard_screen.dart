import 'dart:io';

import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/database/database_provider.dart';
import '../../core/branding/restaurant_logo.dart';
import '../../core/widgets/pos_navigation.dart';
import '../../core/widgets/pos_motion.dart';
import '../settings/restaurant_profile_provider.dart';
import 'dashboard_repository.dart';

final dashboardMetricsProvider = FutureProvider<DashboardMetrics>((ref) async {
  final database = await ref.watch(posDatabaseProvider.future);
  final profile = await ref.watch(restaurantProfileProvider.future);
  return DashboardRepository(database).load(profile.branchId, profile.currencyCode);
});

class DashboardScreen extends ConsumerWidget {
  const DashboardScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final metrics = ref.watch(dashboardMetricsProvider);
    final data = metrics.asData?.value;
    final logoPath = ref.watch(restaurantLogoPathProvider).asData?.value;
    final theme = Theme.of(context);
    final muted = theme.colorScheme.onSurface.withValues(alpha: .62);

    return Scaffold(
      drawer: const PosNavigationDrawer(),
      bottomNavigationBar: const PosBottomNavigationBar(),
      appBar: AppBar(
        leading: const PosMenuButton(),
        title: Row(children: [
          _BrandMark(size: 34, logoPath: logoPath),
          const SizedBox(width: 10),
          const Text('POS PRO'),
        ]),
        actions: [
          Tooltip(message: 'Search POS PRO', child: MagneticButton(
            onPressed: () => PosQuickSearch.show(context),
            child: const Padding(padding: EdgeInsets.all(12), child: Icon(Icons.search_rounded)),
          )),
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
          final value = (String? text) =>
              text ?? (metrics.isLoading ? '...' : '—');
          return RefreshIndicator(
            onRefresh: () async => ref.invalidate(dashboardMetricsProvider),
            child: ListView(
              padding: EdgeInsets.fromLTRB(wide ? 28 : 18, 18, wide ? 28 : 18, 28),
              children: [
                Row(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          TextDecodeReveal(text: 'Restaurant overview', style: theme.textTheme.titleLarge),
                          const SizedBox(height: 3),
                          Text('Your business at a glance',
                              style: theme.textTheme.bodySmall?.copyWith(color: muted)),
                        ],
                      ),
                    ),
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                      decoration: BoxDecoration(
                        color: theme.colorScheme.primary.withValues(alpha: .10),
                        borderRadius: BorderRadius.circular(20),
                      ),
                      child: Row(mainAxisSize: MainAxisSize.min, children: [
                        Icon(Icons.circle, size: 7, color: theme.colorScheme.primary),
                        const SizedBox(width: 6),
                        Text('TODAY', style: TextStyle(
                          color: theme.colorScheme.primary,
                          fontSize: 10, fontWeight: FontWeight.w800, letterSpacing: .8,
                        )),
                      ]),
                    ),
                  ],
                ),
                const SizedBox(height: 16),
                if (metrics.hasError)
                  _ErrorPanel(message: 'Dashboard data could not be loaded.',
                    onRetry: () => ref.invalidate(dashboardMetricsProvider)),
                GridView.count(
                  crossAxisCount: columns,
                  shrinkWrap: true,
                  physics: const NeverScrollableScrollPhysics(),
                  crossAxisSpacing: 11,
                  mainAxisSpacing: 11,
                  childAspectRatio: wide ? 2.15 : 1.58,
                  children: [
                    _MetricCard(title: 'Today sales', value: value(data?.formattedSales),
                      icon: Icons.payments_outlined, tint: const Color(0xFF20B99A)),
                    _MetricCard(title: 'Orders today', value: value(data?.ordersToday.toString()),
                      icon: Icons.receipt_long_outlined, tint: const Color(0xFF8175F5)),
                    _MetricCard(title: 'Running orders', value: value(data?.runningOrders.toString()),
                      icon: Icons.hourglass_top_rounded, tint: const Color(0xFFE6A23C)),
                    _MetricCard(title: 'Pending bills', value: value(data?.pendingBills.toString()),
                      icon: Icons.pending_actions_rounded, tint: const Color(0xFFE27669)),
                    _MetricCard(title: 'Free tables', value: value(data?.freeTables.toString()),
                      icon: Icons.table_restaurant_outlined, tint: const Color(0xFF559CEB)),
                    _MetricCard(title: 'Today expenses',
                      value: value(data?.formatMoney(data.expensesTodayMinor)),
                      icon: Icons.account_balance_wallet_outlined, tint: const Color(0xFF42A5A5)),
                  ],
                ),
                if (data != null) ...[
                  ToastStack(children: [
                    if (data.pendingBills > 0) Card(color: theme.colorScheme.errorContainer, child: ListTile(dense: true, leading: const Icon(Icons.pending_actions_rounded), title: Text(data.pendingBills.toString() + ' bills waiting for settlement'))),
                    if (data.runningOrders > 0) Card(color: theme.colorScheme.tertiaryContainer, child: ListTile(dense: true, leading: const Icon(Icons.soup_kitchen_rounded), title: Text(data.runningOrders.toString() + ' orders currently in progress'))),
                  ]),
                  const SizedBox(height: 10),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                    decoration: BoxDecoration(
                      color: theme.colorScheme.surfaceContainerHighest.withValues(alpha: .45),
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Icon(Icons.info_outline_rounded, size: 16, color: muted),
                      const SizedBox(width: 8),
                      Expanded(child: Text(
                        'Profit is not estimated here because ingredient cost is not yet captured reliably at each sale.',
                        style: theme.textTheme.bodySmall?.copyWith(color: muted),
                      )),
                    ]),
                  ),
                  const SizedBox(height: 8),
                  _DashboardInsightCarousel(data: data),
                ],
                const SizedBox(height: 22),
                Row(children: [
                  Expanded(child: Text('Operations', style: theme.textTheme.titleLarge)),
                  Text('QUICK ACCESS', style: TextStyle(
                    color: muted, fontSize: 9, fontWeight: FontWeight.w800, letterSpacing: .8)),
                ]),
                const SizedBox(height: 4),
                Text('Frequently used restaurant tools.',
                    style: theme.textTheme.bodySmall?.copyWith(color: muted)),
                const SizedBox(height: 13),
                GridView.count(
                  crossAxisCount: columns,
                  shrinkWrap: true,
                  physics: const NeverScrollableScrollPhysics(),
                  crossAxisSpacing: 11,
                  mainAxisSpacing: 11,
                  childAspectRatio: wide ? 1.9 : 1.36,
                  children: [
                    _ActionCard(icon: Icons.restaurant_menu_rounded, title: 'Menu',
                      subtitle: 'Items & prices', onTap: () => context.go('/menu')),
                    _ActionCard(icon: Icons.add_shopping_cart_rounded, title: 'New sale',
                      subtitle: 'Create a bill', onTap: () => context.go('/billing')),
                    _ActionCard(icon: Icons.soup_kitchen_rounded, title: 'Kitchen orders',
                      subtitle: 'KOT & preparation', onTap: () => context.go('/kot')),
                    _ActionCard(icon: Icons.table_bar_rounded, title: 'Tables & halls',
                      subtitle: 'Seating & status', onTap: () => context.go('/tables')),
                    _ActionCard(icon: Icons.print_rounded, title: 'Printers',
                      subtitle: 'Receipts & devices', onTap: () => context.go('/printers')),
                    _ActionCard(icon: Icons.point_of_sale_rounded, title: 'Cash & shifts',
                      subtitle: 'Cashier operations', onTap: () => context.go('/shifts')),
                    _ActionCard(icon: Icons.bar_chart_rounded, title: 'Reports',
                      subtitle: 'Sales performance', onTap: () => context.go('/reports')),
                    _ActionCard(icon: Icons.inventory_2_rounded, title: 'Inventory',
                      subtitle: 'Stock & expenses', onTap: () => context.go('/inventory')),
                    _ActionCard(icon: Icons.people_alt_rounded, title: 'Customers',
                      subtitle: 'History & loyalty', onTap: () => context.go('/customers')),
                    _ActionCard(icon: Icons.admin_panel_settings_rounded, title: 'Team & security',
                      subtitle: 'Roles & permissions', onTap: () => context.go('/security')),
                    _ActionCard(icon: Icons.account_tree_rounded, title: 'Branches & sync',
                      subtitle: 'Devices & branches', onTap: () => context.go('/sync')),
                    _ActionCard(icon: Icons.tune_rounded, title: 'Settings',
                      subtitle: 'Restaurant profile', onTap: () => context.go('/settings')),
                    _ActionCard(icon: Icons.backup_outlined, title: 'Backup & restore',
                      subtitle: 'Protect local data', onTap: () => context.go('/backup')),
                    _ActionCard(icon: Icons.soup_kitchen_outlined, title: 'Kitchen stations',
                      subtitle: 'Departments', onTap: () => context.go('/kitchen-departments')),
                  ],
                ),
                const SizedBox(height: 18),
                Center(child: Text('POS PRO  •  Offline-first restaurant management',
                    style: TextStyle(color: muted, fontSize: 10))),
              ],
            ),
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
    borderRadius: BorderRadius.circular(11),
    child: SizedBox(
      width: size, height: size,
      child: logoPath != null && File(logoPath!).existsSync()
          ? Image.file(File(logoPath!), fit: BoxFit.cover)
          : Image.asset('assets/branding/pos_pro_icon.png', fit: BoxFit.cover),
    ),
  );
}

class _MetricCard extends StatelessWidget {
  const _MetricCard({required this.title, required this.value,
    required this.icon, required this.tint});
  final String title, value;
  final IconData icon;
  final Color tint;

  @override
  Widget build(BuildContext context) => VelocityTiltCard(child: Card(
    child: Padding(
      padding: const EdgeInsets.all(13),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
        Container(width: 34, height: 34,
          decoration: BoxDecoration(color: tint.withValues(alpha: .13),
            borderRadius: BorderRadius.circular(11)),
          child: Icon(icon, color: tint, size: 19)),
        Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          NumberOdometer(value: value, style: Theme.of(context).textTheme.titleLarge?.copyWith(
            fontWeight: FontWeight.w800, fontSize: 18)),
          const SizedBox(height: 2),
          Text(title, maxLines: 1, overflow: TextOverflow.ellipsis,
            style: Theme.of(context).textTheme.bodySmall?.copyWith(fontSize: 10)),
        ]),
      ]),
    ),
  ));
}

class _DashboardInsightCarousel extends StatefulWidget {
  const _DashboardInsightCarousel({required this.data});
  final DashboardMetrics data;
  @override
  State<_DashboardInsightCarousel> createState() => _DashboardInsightCarouselState();
}

class _DashboardInsightCarouselState extends State<_DashboardInsightCarousel> {
  late final PageController _controller = PageController(viewportFraction: 1);
  @override
  void dispose() { _controller.dispose(); super.dispose(); }
  @override
  Widget build(BuildContext context) => SizedBox(height: 190, child: CarouselDepth(
    controller: _controller,
    children: [
      _HourlySalesCard(data: widget.data),
      Card(child: Padding(padding: const EdgeInsets.all(18), child: Column(
        crossAxisAlignment: CrossAxisAlignment.start, mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Text('Business snapshot', style: Theme.of(context).textTheme.titleMedium),
          const SizedBox(height: 14),
          Row(children: [
            Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(widget.data.formattedSales, style: Theme.of(context).textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w900)),
              const Text('Today sales'),
            ])),
            Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(widget.data.ordersToday.toString(), style: Theme.of(context).textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w900)),
              const Text('Orders today'),
            ])),
          ]),
          const SizedBox(height: 12),
          const Text('Swipe to view hourly sales and business snapshot.'),
        ],
      ))),
    ],
  ));
}

class _HourlySalesCard extends StatelessWidget {
  const _HourlySalesCard({required this.data});
  final DashboardMetrics data;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final muted = theme.colorScheme.onSurface.withValues(alpha: .58);
    final maxValue = data.hourlySalesMinor.values.fold<int>(0,
      (current, value) => value > current ? value : current);
    return Card(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 13),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text("Today's sales by hour", style: theme.textTheme.titleMedium),
          const SizedBox(height: 3),
          Text('Hourly bill totals', style: theme.textTheme.bodySmall?.copyWith(color: muted)),
          const SizedBox(height: 18),
          SizedBox(height: 112, child: Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: List.generate(24, (hour) {
              final amount = data.hourlySalesMinor[hour] ?? 0;
              final fraction = maxValue == 0 ? 0.0 : amount / maxValue;
              final active = amount > 0;
              return Expanded(child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 1.2),
                child: Column(mainAxisAlignment: MainAxisAlignment.end, children: [
                  Expanded(child: Align(alignment: Alignment.bottomCenter,
                    child: AnimatedContainer(
                      duration: const Duration(milliseconds: 350),
                      curve: Curves.easeOutCubic,
                      height: active ? 8 + (fraction * 72) : 3,
                      decoration: BoxDecoration(
                        color: active ? theme.colorScheme.primary :
                          theme.colorScheme.onSurface.withValues(alpha: .09),
                        borderRadius: const BorderRadius.vertical(top: Radius.circular(4)),
                      ),
                    ),
                  )),
                  const SizedBox(height: 6),
                  if (hour % 6 == 0)
                    Text(hour.toString().padLeft(2, '0'),
                      style: TextStyle(fontSize: 9, color: muted))
                  else
                    const SizedBox(height: 11),
                ]),
              ));
            }),
          )),
        ]),
      ),
    );
  }
}

class _ErrorPanel extends StatelessWidget {
  const _ErrorPanel({required this.message, required this.onRetry});
  final String message;
  final VoidCallback onRetry;
  @override
  Widget build(BuildContext context) => Card(child: Padding(
    padding: const EdgeInsets.all(14),
    child: Row(children: [
      const Icon(Icons.cloud_off_rounded),
      const SizedBox(width: 10),
      Expanded(child: Text(message)),
      TextButton(onPressed: onRetry, child: const Text('Retry')),
    ]),
  ));
}

class _ActionCard extends StatefulWidget {
  const _ActionCard({required this.icon, required this.title,
    required this.subtitle, required this.onTap});
  final IconData icon;
  final String title, subtitle;
  final VoidCallback onTap;
  @override
  State<_ActionCard> createState() => _ActionCardState();
}

class _ActionCardState extends State<_ActionCard> {
  bool _pressed = false;
  @override
  Widget build(BuildContext context) => DragLift(
    child: AnimatedScale(
    scale: _pressed ? .98 : 1,
    duration: const Duration(milliseconds: 120),
    child: Card(child: InkWell(
      borderRadius: BorderRadius.circular(22),
      onTap: widget.onTap,
      onHighlightChanged: (value) => setState(() => _pressed = value),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
          Container(width: 37, height: 37,
            decoration: BoxDecoration(
              color: Theme.of(context).colorScheme.primary.withValues(alpha: .12),
              borderRadius: BorderRadius.circular(12)),
            child: Icon(widget.icon, color: Theme.of(context).colorScheme.primary, size: 20)),
          Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(widget.title, maxLines: 1, overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 12)),
            const SizedBox(height: 3),
            Text(widget.subtitle, maxLines: 1, overflow: TextOverflow.ellipsis,
              style: TextStyle(color: Theme.of(context).colorScheme.onSurface.withValues(alpha: .58),
                fontSize: 10)),
          ]),
        ]),
      ),
    )),
    ),
  );
}
