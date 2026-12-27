import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/database/database_provider.dart';
import '../settings/restaurant_profile_provider.dart';
import 'shift_repository.dart';
import '../../core/widgets/pos_navigation.dart';
import '../security/session_store.dart';

class ShiftsScreen extends ConsumerStatefulWidget {
  const ShiftsScreen({super.key});
  @override
  ConsumerState<ShiftsScreen> createState() => _ShiftsScreenState();
}

class _ShiftsScreenState extends ConsumerState<ShiftsScreen> {
  final _cashier = TextEditingController(text: 'Owner');
  final _opening = TextEditingController(text: '0');
  final _password = TextEditingController();
  final _confirmPassword = TextEditingController();
  bool _busy = false;
  Map<String, Object?>? _drawer;
  Map<String, Object?>? _shift;
  Map<String, int>? _summary;
  List<Map<String, Object?>> _history = [];
  List<Map<String, Object?>> _movements = [];
  String? _error;

  int _minor(String value) {
    final amount = double.tryParse(value.trim());
    if (amount == null || !amount.isFinite || amount < 0) {
      throw const FormatException('Valid amount enter karein.');
    }
    final minor = (amount * 100).round();
    if (minor > 9000000000000000) {
      throw const FormatException('Amount bohat zyada hai.');
    }
    return minor;
  }
  String _money(int minor) => 'Rs ${(minor / 100).toStringAsFixed(2)}';

  @override
  void dispose() { _cashier.dispose(); _opening.dispose(); _password.dispose(); _confirmPassword.dispose(); super.dispose(); }

  Future<void> _load() async {
    final profile = await ref.read(restaurantProfileProvider.future);
    final db = await ref.read(posDatabaseProvider.future);
    final repo = ShiftRepository(db);
    final currentUserId = await PosSessionStore.userId();
    if (currentUserId != null) {
      final currentUsers = await db.raw.query('users', columns: ['display_name'], where: 'id = ? AND branch_id = ? AND is_active = 1', whereArgs: [currentUserId, profile.branchId], limit: 1);
      if (currentUsers.isNotEmpty) _cashier.text = currentUsers.first['display_name'] as String? ?? _cashier.text;
    }
    final drawer = await repo.loadDrawer(profile.branchId);
    final shift = await repo.loadOpenShift(drawer['id']! as String);
    final summary = shift == null ? null : await repo.cashSummary(shift['id']! as String);
    final history = await repo.loadShiftHistory(drawer['id']! as String);
    final movements = shift == null ? <Map<String, Object?>>[] : await repo.loadCashMovements(shift['id']! as String);
    if (!mounted) return;
    setState(() { _drawer = drawer; _shift = shift; _summary = summary; _history = history; _movements = movements; _error = null; });
  }

  Future<void> _run(Future<void> Function(ShiftRepository repo) action) async {
    setState(() { _busy = true; _error = null; });
    try {
      final db = await ref.read(posDatabaseProvider.future);
      await action(ShiftRepository(db));
      await _load();
    } catch (e) {
      if (mounted) setState(() => _error = e.toString());
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _openShift(ShiftRepository repo) async {
    final profile = await ref.read(restaurantProfileProvider.future);
    await repo.openShift(drawerId: _drawer!['id']! as String,
      branchId: profile.branchId, cashierName: _cashier.text,
      cashierPassword: _password.text, confirmPassword: _confirmPassword.text,
      openingCashMinor: _minor(_opening.text));
    final db = await ref.read(posDatabaseProvider.future);
    final users = await db.raw.rawQuery("""
      SELECT u.id, GROUP_CONCAT(r.name, ', ') AS roles
      FROM users u LEFT JOIN user_roles ur ON ur.user_id=u.id
      LEFT JOIN roles r ON r.id=ur.role_id
      WHERE u.branch_id=? AND u.display_name=? AND u.is_active=1
      GROUP BY u.id LIMIT 1
    """, [profile.branchId, _cashier.text.trim()]);
    if (users.isNotEmpty) {
      final user = users.first;
      final roles = user['roles'] as String? ?? '';
      await PosSessionStore.signIn(user['id'] as String, roles: roles);
      if (mounted) {
        final role = roles.toLowerCase();
        context.go(role.contains('kitchen') ? '/kot'
          : role.contains('order taker') || role.contains('waiter') ? '/order-entry'
          : role.contains('cashier') ? '/open-orders'
          : '/dashboard');
      }
    }
  }

  Future<void> _movement(String type, String title) async {
    final amount = TextEditingController();
    final reason = TextEditingController();
    final accepted = await showDialog<bool>(context: context, builder: (ctx) => AlertDialog(
      title: Text(title),
      content: Column(mainAxisSize: MainAxisSize.min, children: [
        TextField(controller: amount, keyboardType: const TextInputType.numberWithOptions(decimal: true), decoration: const InputDecoration(labelText: 'Amount (Rs)')),
        TextField(controller: reason, decoration: const InputDecoration(labelText: 'Reason')),
      ]),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
        FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Save')),
      ],
    ));
    if (accepted == true && _shift != null) {
      await _run((repo) async => repo.addCashMovement(
        shiftId: _shift!['id']! as String, drawerId: _drawer!['id']! as String,
        type: type, amountMinor: _minor(amount.text), reason: reason.text));
    }
    amount.dispose(); reason.dispose();
  }

  Future<void> _showShiftReport(Map<String, Object?> item) async {
    final db = await ref.read(posDatabaseProvider.future);
    final summary = await ShiftRepository(db).cashSummary(item['id']! as String);
    if (!mounted) return;
    final expected = item['expected_cash_minor'] as int? ?? 0;
    final counted = item['counted_cash_minor'] as int? ?? 0;
    final difference = item['difference_minor'] as int? ?? 0;
    final closedAt = DateTime.tryParse(item['closed_at'] as String? ?? '');
    final dateLabel = closedAt == null
        ? 'Date unavailable'
        : closedAt.toLocal().toString().substring(0, 16);
    final reportText = [
      'POS PRO - CLOSED SHIFT REPORT',
      'Cashier: ${item['cashier_name'] ?? 'Cashier'}',
      'Closed: $dateLabel',
      'Opening cash: ${_money(item['opening_cash_minor'] as int? ?? 0)}',
      'Cash sales: ${_money(summary['cash_sales'] ?? 0)}',
      'Cash received: ${_money(summary['cash_received'] ?? 0)}',
      'Cash refunds: ${_money(-(summary['cash_refunds'] ?? 0))}',
      'Cash expenses: ${_money(-(summary['cash_expenses'] ?? 0))}',
      'Cash paid out: ${_money(-(summary['cash_paid_out'] ?? 0))}',
      'Cash deposits: ${_money(-(summary['cash_deposits'] ?? 0))}',
      'Expected cash: ${_money(expected)}',
      'Counted cash: ${_money(counted)}',
      'Difference: ${_money(difference)}',
      if ((item['close_reason'] as String? ?? '').isNotEmpty) 'Closing note: ${item['close_reason']}',
    ].join('\n');
    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Closed shift report'),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text('Cashier: ${item['cashier_name'] ?? 'Cashier'}'),
              Text('Closed: $dateLabel'),
              const Divider(),
              _reportRow('Opening cash', item['opening_cash_minor'] as int? ?? 0),
              _reportRow('Cash sales', summary['cash_sales'] ?? 0),
              _reportRow('Cash received', summary['cash_received'] ?? 0),
              _reportRow('Cash refunds', -(summary['cash_refunds'] ?? 0)),
              _reportRow('Cash expenses', -(summary['cash_expenses'] ?? 0)),
              _reportRow('Cash paid out', -(summary['cash_paid_out'] ?? 0)),
              _reportRow('Cash deposits', -(summary['cash_deposits'] ?? 0)),
              const Divider(),
              _reportRow('Expected cash', expected),
              _reportRow('Counted cash', counted),
              _reportRow('Difference', difference),
              if ((item['close_reason'] as String? ?? '').isNotEmpty) ...[
                const SizedBox(height: 8),
                Text('Closing note: ${item['close_reason']}'),
              ],
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () async {
              await Clipboard.setData(ClipboardData(text: reportText));
              if (!ctx.mounted) return;
              Navigator.pop(ctx);
              ScaffoldMessenger.of(context).showSnackBar(
                const SnackBar(content: Text('Shift report copied. Ab WhatsApp ya notes mein paste kar sakte hain.')),
              );
            },
            child: const Text('Copy report'),
          ),
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Close')),
        ],
      ),
    );
  }

  Widget _reportRow(String label, int amount) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 3),
    child: Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        Expanded(child: Text(label)),
        const SizedBox(width: 12),
        Text(_money(amount)),
      ],
    ),
  );

  Future<int> _expected() async {
    final db = await ref.read(posDatabaseProvider.future);
    return ShiftRepository(db).expectedCash(_shift!);
  }

  Future<void> _closeShift() async {
    final expected = await _expected();
    if (!mounted) return;
    final counted = TextEditingController();
    final reason = TextEditingController();
    final accepted = await showDialog<bool>(context: context, builder: (ctx) => AlertDialog(
      title: const Text('Close shift'),
      content: Column(mainAxisSize: MainAxisSize.min, children: [
        Text('Expected cash: ${_money(expected)}'),
        TextField(controller: counted, keyboardType: const TextInputType.numberWithOptions(decimal: true), decoration: const InputDecoration(labelText: 'Physical cash counted (Rs)')),
        TextField(controller: reason, decoration: const InputDecoration(labelText: 'Difference reason (if any)')),
      ]),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
        FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Confirm close')),
      ],
    ));
    if (accepted == true && _shift != null) {
      await _run((repo) async => repo.closeShift(
        shiftId: _shift!['id']! as String,
        countedCashMinor: _minor(counted.text), reason: reason.text));
    }
    counted.dispose(); reason.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final profile = ref.watch(restaurantProfileProvider);
    final db = ref.watch(posDatabaseProvider);
    return Scaffold(
      drawer: const PosNavigationDrawer(),
      bottomNavigationBar: const PosBottomNavigationBar(),
      appBar: AppBar(leading: const PosMenuButton(),
        title: const Text('Cash drawer & shifts'),
        actions: [
          IconButton(
            tooltip: 'Refresh shift data',
            onPressed: _busy ? null : () => _run((_) async {}),
            icon: const Icon(Icons.refresh),
          ),
        ],
      ),
      body: profile.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (e, _) => Center(child: Text('Profile error: $e')),
        data: (restaurant) => db.when(
          loading: () => const Center(child: CircularProgressIndicator()),
          error: (e, _) => Center(child: Text('Database error: $e')),
          data: (_) => FutureBuilder<void>(
            future: _drawer == null ? _load() : null,
            builder: (context, snapshot) {
              if (_drawer == null) return const Center(child: CircularProgressIndicator());
              final shift = _shift;
              return ListView(padding: const EdgeInsets.all(16), children: [
                Card(child: ListTile(
                  leading: const Icon(Icons.account_balance_wallet_outlined),
                  title: Text(_drawer!['name']! as String),
                  subtitle: Text(restaurant.name),
                  trailing: Chip(label: Text(shift == null ? 'CLOSED' : 'OPEN')),
                )),
                if (_error != null) Card(color: Theme.of(context).colorScheme.errorContainer,
                  child: Padding(padding: const EdgeInsets.all(12), child: Text(_error!))),
                if (shift == null) ...[
                  const SizedBox(height: 12),
                  Text('Open a cashier shift', style: Theme.of(context).textTheme.titleLarge),
                  TextField(controller: _cashier, decoration: const InputDecoration(labelText: 'Cashier name')),
                  TextField(controller: _opening, keyboardType: const TextInputType.numberWithOptions(decimal: true),
                    decoration: const InputDecoration(labelText: 'Opening float (Rs)')),
                  TextField(controller: _password, obscureText: true, keyboardType: TextInputType.visiblePassword,
                    decoration: const InputDecoration(labelText: 'Owner password (8–64 characters)')),
                  TextField(controller: _confirmPassword, obscureText: true, keyboardType: TextInputType.visiblePassword,
                    decoration: const InputDecoration(labelText: 'Confirm password')),
                  const SizedBox(height: 12),
                  FilledButton.icon(onPressed: _busy ? null : () => _run(_openShift),
                    icon: const Icon(Icons.lock_open), label: Text(_busy ? 'Please wait...' : 'Open shift')),
                ] else ...[
                  const SizedBox(height: 8),
                  Text('Active shift', style: Theme.of(context).textTheme.titleLarge),
                  ListTile(title: const Text('Cashier'), subtitle: Text(shift['cashier_name']! as String)),
                  ListTile(title: const Text('Opened at'), subtitle: Text(shift['opened_at']! as String)),
                  ListTile(title: const Text('Opening float'), trailing: Text(_money(shift['opening_cash_minor']! as int))),
                  const Divider(),
                  Text('Cash movement summary', style: Theme.of(context).textTheme.titleMedium),
                  if (_summary != null) ...[
                    _row('Cash sales', _summary!['cash_sales']!),
                    _row('Cash received', _summary!['cash_received']!),
                    _row('Cash refunds', -_summary!['cash_refunds']!),
                    _row('Cash expenses', -_summary!['cash_expenses']!),
                    _row('Cash paid out', -_summary!['cash_paid_out']!),
                    _row('Cash deposits', -_summary!['cash_deposits']!),
                  ],
                  const SizedBox(height: 8),
                  Wrap(spacing: 8, runSpacing: 8, children: [
                    OutlinedButton(onPressed: _busy ? null : () => _movement('cash_received', 'Cash received'), child: const Text('Cash received')),
                    OutlinedButton(onPressed: _busy ? null : () => _movement('cash_paid_out', 'Cash paid out'), child: const Text('Cash paid out')),
                    OutlinedButton(onPressed: _busy ? null : () => _movement('cash_deposit', 'Cash deposit'), child: const Text('Cash deposit')),
                  ]),
                  const SizedBox(height: 16),
                  Text('Cash movement ledger', style: Theme.of(context).textTheme.titleMedium),
                  if (_movements.isEmpty)
                    const Padding(
                      padding: EdgeInsets.symmetric(vertical: 8),
                      child: Text('Is shift mein abhi koi manual cash movement nahi.'),
                    )
                  else
                    ..._movements.map((movement) {
                      final type = movement['type'] as String? ?? 'cash movement';
                      final amount = movement['amount_minor'] as int? ?? 0;
                      final reason = movement['reason'] as String? ?? '';
                      final created = DateTime.tryParse(movement['created_at'] as String? ?? '');
                      final time = created == null ? '' : created.toLocal().toString().substring(0, 16);
                      final incoming = type == 'cash_received';
                      final label = type == 'cash_received'
                          ? 'Cash received'
                          : type == 'cash_paid_out' ? 'Cash paid out' : 'Cash deposit';
                      return ListTile(
                        dense: true,
                        contentPadding: EdgeInsets.zero,
                        leading: Icon(incoming ? Icons.south_west : Icons.north_east),
                        title: Text(label),
                        subtitle: Text([reason, time].where((v) => v.isNotEmpty).join(' • ')),
                        trailing: Text(
                          '${incoming ? '+' : '-'}${_money(amount)}',
                          style: const TextStyle(fontWeight: FontWeight.w600),
                        ),
                      );
                    }),
                  const SizedBox(height: 12),
                  FilledButton.icon(onPressed: _busy ? null : _closeShift,
                    icon: const Icon(Icons.lock), label: const Text('Count cash & close shift')),
                ],
                const SizedBox(height: 20),
                Text('Recent closed shifts', style: Theme.of(context).textTheme.titleLarge),
                if (_history.isEmpty)
                  const Padding(
                    padding: EdgeInsets.symmetric(vertical: 12),
                    child: Text('Abhi tak koi closed shift record nahi hai.'),
                  )
                else
                  ..._history.map((item) {
                    final expected = item['expected_cash_minor'] as int? ?? 0;
                    final counted = item['counted_cash_minor'] as int? ?? 0;
                    final difference = item['difference_minor'] as int? ?? 0;
                    final closedAt = DateTime.tryParse(item['closed_at'] as String? ?? '');
                    final dateLabel = closedAt == null
                        ? 'Date unavailable'
                        : closedAt.toLocal().toString().substring(0, 16);
                    return Card(
                      child: ListTile(
                        onTap: () => _showShiftReport(item),
                        leading: Icon(
                          difference == 0 ? Icons.check_circle_outline : Icons.warning_amber_outlined,
                          color: difference == 0 ? Colors.green : Theme.of(context).colorScheme.error,
                        ),
                        title: Text(item['cashier_name'] as String? ?? 'Cashier'),
                        subtitle: Text('$dateLabel\nExpected: ${_money(expected)} • Counted: ${_money(counted)}'),
                        isThreeLine: true,
                        trailing: Text(
                          '${difference >= 0 ? '+' : ''}${_money(difference)}',
                          style: TextStyle(
                            fontWeight: FontWeight.bold,
                            color: difference == 0 ? Colors.green : Theme.of(context).colorScheme.error,
                          ),
                        ),
                      ),
                    );
                  }),
              ]);
            },
          ),
        ),
      ),
    );
  }

  Widget _row(String label, int amount) => ListTile(
    dense: true, title: Text(label), trailing: Text(_money(amount)));
}
