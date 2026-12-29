import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/database/active_branch.dart';
import '../../core/database/database_provider.dart';
import '../../core/database/pos_database.dart';
import '../../core/domain/money.dart';
import '../../core/widgets/pos_navigation.dart';
import '../security/session_store.dart';
import 'refund_repository.dart';

class RefundScreen extends ConsumerStatefulWidget {
  const RefundScreen({super.key});
  @override
  ConsumerState<RefundScreen> createState() => _RefundScreenState();
}

class _RefundScreenState extends ConsumerState<RefundScreen> {
  String? _branchId;
  String? _actorId;
  List<Map<String, Object?>> _bills = [];
  bool _loading = true;
  bool _saving = false;
  String _query = '';

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    try {
      final db = await ref.read(posDatabaseProvider.future);
      final branch = await ActiveBranch.resolve(db);
      final actor = await PosSessionStore.userId();
      if (actor == null) throw StateError('Pehle authorized staff login karein.');
      final bills = await RefundRepository(db).bills(branch);
      if (!mounted) return;
      setState(() {
        _branchId = branch;
        _actorId = actor;
        _bills = bills;
        _loading = false;
      });
    } catch (error) {
      if (mounted) setState(() => _loading = false);
      if (mounted) _message('Refund records load nahi hue: $error');
    }
  }

  String _money(Object? value) =>
      Money.fromMinor((value as num?)?.toInt() ?? 0).formatPkr();

  void _message(String value) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(value)));
  }

  Future<void> _openRefund(Map<String, Object?> bill) async {
    if (_branchId == null || _actorId == null || _saving) return;
    final db = await ref.read(posDatabaseProvider.future);
    final repository = RefundRepository(db);
    final payments = await repository.payments(bill['id']! as String, _branchId!);
    final available = payments.where((p) =>
      (p['amount_minor']! as int) - (p['refunded_minor']! as int) > 0).toList();
    if (available.isEmpty) {
      _message('Is bill ki tamam captured payments refund ho chuki hain.');
      return;
    }
    String selectedId = available.first['id']! as String;
    final amount = TextEditingController(
      text: (((available.first['amount_minor']! as int) -
        (available.first['refunded_minor']! as int)) / 100).toStringAsFixed(2));
    final reason = TextEditingController();
    String? errorText;
    final result = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, setDialog) {
          final selected = available.firstWhere((p) => p['id'] == selectedId);
          final remaining = (selected['amount_minor']! as int) -
              (selected['refunded_minor']! as int);
          return AlertDialog(
            title: Text('Refund bill #${bill['bill_no']}'),
            content: SizedBox(width: 420, child: SingleChildScrollView(
              child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text('Bill total: ${_money(bill['total_minor'])}'),
                Text('Already refunded: ${_money(bill['refunded_minor'])}'),
                const SizedBox(height: 12),
                DropdownButtonFormField<String>(
                  value: selectedId,
                  decoration: const InputDecoration(labelText: 'Original payment'),
                  items: available.map((p) {
                    final left = (p['amount_minor']! as int) - (p['refunded_minor']! as int);
                    return DropdownMenuItem(value: p['id']! as String,
                      child: Text('${p['method']} • refundable ${_money(left)}'));
                  }).toList(),
                  onChanged: (value) {
                    if (value == null) return;
                    final p = available.firstWhere((item) => item['id'] == value);
                    final left = (p['amount_minor']! as int) - (p['refunded_minor']! as int);
                    setDialog(() { selectedId = value; amount.text = (left / 100).toStringAsFixed(2); errorText = null; });
                  },
                ),
                const SizedBox(height: 10),
                TextField(controller: amount, keyboardType: const TextInputType.numberWithOptions(decimal: true),
                  decoration: InputDecoration(labelText: 'Refund amount (PKR)', helperText: 'Maximum: ${_money(remaining)}')),
                const SizedBox(height: 10),
                TextField(controller: reason, minLines: 2, maxLines: 4,
                  decoration: const InputDecoration(labelText: 'Refund reason (required)', hintText: 'e.g. Item unavailable / customer return')),
                if (errorText != null) Padding(padding: const EdgeInsets.only(top: 8),
                  child: Text(errorText!, style: TextStyle(color: Theme.of(context).colorScheme.error))),
              ]),
            )),
            actions: [
              TextButton(onPressed: () => Navigator.pop(dialogContext, false), child: const Text('Cancel')),
              FilledButton.icon(
                onPressed: () {
                  try {
                    final minor = Money.parseMinorUnits(amount.text);
                    if (minor <= 0 || minor > remaining) throw ArgumentError('Amount refundable limit se zyada hai.');
                    if (reason.text.trim().length < 3) throw ArgumentError('Refund reason zaroor likhein.');
                    Navigator.pop(dialogContext, true);
                  } catch (e) { setDialog(() => errorText = e.toString().replaceFirst('Invalid argument(s): ', '')); }
                },
                icon: const Icon(Icons.currency_exchange), label: const Text('Confirm refund')),
            ],
          );
        },
      ),
    );
    if (result != true) {
      amount.dispose();
      reason.dispose();
      return;
    }
    setState(() => _saving = true);
    try {
      await repository.refund(
        branchId: _branchId!, billId: bill['id']! as String,
        paymentId: selectedId, actorId: _actorId!,
        amountMinor: Money.parseMinorUnits(amount.text),
        reason: reason.text,
      );
      _message('Refund successfully record ho gaya.');
      await _load();
    } catch (error) {
      _message('Refund process nahi hua: $error');
    } finally {
      amount.dispose();
      reason.dispose();
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final filtered = _bills.where((bill) {
      final text = 'bill ${bill['bill_no']} ${bill['status']}'.toLowerCase();
      return text.contains(_query.toLowerCase());
    }).toList();
    return Scaffold(
      drawer: const PosNavigationDrawer(),
      appBar: AppBar(leading: const PosMenuButton(), title: const Text('Bill refunds'),
        actions: [IconButton(onPressed: _load, icon: const Icon(Icons.refresh_rounded))]),
      body: _loading ? const Center(child: CircularProgressIndicator())
        : Column(children: [
          Padding(padding: const EdgeInsets.all(12), child: TextField(
            onChanged: (value) => setState(() => _query = value),
            decoration: const InputDecoration(prefixIcon: Icon(Icons.search), hintText: 'Search bill number or status'),
          )),
          Expanded(child: filtered.isEmpty
            ? const Center(child: Text('Refund ke liye koi captured bill nahi mila.'))
            : ListView.builder(
              padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
              itemCount: filtered.length,
              itemBuilder: (context, index) {
                final bill = filtered[index];
                final captured = (bill['captured_minor']! as num).toInt();
                final refunded = (bill['refunded_minor']! as num).toInt();
                final remaining = captured - refunded;
                return Card(child: ListTile(
                  leading: const CircleAvatar(child: Icon(Icons.receipt_long_outlined)),
                  title: Text('Bill #${bill['bill_no']} • ${_money(bill['total_minor'])}'),
                  subtitle: Text('${bill['status']} • Captured ${_money(captured)} • Refunded ${_money(refunded)}'),
                  isThreeLine: true,
                  trailing: remaining > 0 ? FilledButton(
                    onPressed: _saving ? null : () => _openRefund(bill),
                    child: const Text('Refund'),
                  ) : const Icon(Icons.check_circle_outline, color: Colors.green),
                ));
              },
            )),
        ]),
    );
  }
}
