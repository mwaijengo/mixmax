import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../core/api.dart';
import '../core/format.dart';
import '../core/session.dart';
import '../core/theme.dart';
import '../widgets/ui.dart';
import 'users_page.dart' show statusColor;

class PaymentsPage extends StatefulWidget {
  const PaymentsPage({super.key});
  @override
  State<PaymentsPage> createState() => _PaymentsPageState();
}

class _PaymentsPageState extends State<PaymentsPage> {
  static const _filters = ['', 'success', 'pending', 'failed'];
  static const _labels = ['All', 'Paid', 'Pending', 'Failed'];

  List<Map<String, dynamic>>? _items;
  String? _error;
  int _filter = 0;

  AdminApi get _api => context.read<Session>().api;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final r = await _api.list('/payments-view${_filters[_filter].isEmpty ? '' : '?status=${_filters[_filter]}'}');
      if (mounted) {
        setState(() {
          _items = r;
          _error = null;
        });
      }
    } on ApiError catch (e) {
      if (mounted) setState(() => _error = e.message);
    }
  }

  Future<void> _settle(Map<String, dynamic> p) async {
    final choice = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: C.surface,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        title: const Text('Settle payment', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w600)),
        content: Text('${Fmt.tzs(p['amount'] as num)} from ${p['phone']}\nReference ${p['reference']}\n\nOnly confirm after checking the payment provider.', style: const TextStyle(color: C.dim)),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Close', style: TextStyle(color: C.dim))),
          OutlinedButton(onPressed: () => Navigator.pop(ctx, false), style: OutlinedButton.styleFrom(foregroundColor: C.bad), child: const Text('Mark failed')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Mark paid')),
        ],
      ),
    );
    if (choice == null) return;
    try {
      await _api.post('/payments/${p['reference']}/settle', {'success': choice, 'note': 'settled in admin app'});
      if (mounted) toast(context, choice ? 'Payment confirmed and plan granted' : 'Payment marked as failed');
      await _load();
    } on ApiError catch (e) {
      if (mounted) toast(context, e.message, error: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final items = _items;
    return PageFrame(
      title: 'Payments',
      body: Constrained(
        child: Column(children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 10),
            child: FilterChips(
              labels: _labels,
              selected: _filter,
              onSelected: (i) {
                setState(() {
                  _filter = i;
                  _items = null;
                });
                _load();
              },
            ),
          ),
          Expanded(
            child: _error != null && items == null
                ? ErrorState(message: _error!, onRetry: _load)
                : items == null
                    ? const Center(child: CircularProgressIndicator())
                    : RefreshIndicator(
                        color: C.accent,
                        onRefresh: _load,
                        child: items.isEmpty
                            ? ListView(children: const [SizedBox(height: 60), EmptyState(icon: Icons.payments_rounded, title: 'No payments')])
                            : ListView.builder(
                                padding: const EdgeInsets.fromLTRB(16, 0, 16, 32),
                                itemCount: items.length,
                                itemBuilder: (ctx, i) {
                                  final p = items[i];
                                  final pending = p['status'] == 'pending';
                                  return Panel(
                                    margin: const EdgeInsets.only(bottom: 10),
                                    onTap: pending ? () => _settle(p) : null,
                                    child: Row(children: [
                                      const Avatar('', icon: Icons.payments_rounded),
                                      const SizedBox(width: 12),
                                      Expanded(
                                        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                                          Text(Fmt.tzs(p['amount'] as num), style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
                                          Text('${(p['user_name'] ?? p['phone'])} · ${p['plan_name'] ?? p['plan_id']}', maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(color: C.dim, fontSize: 13)),
                                          Text('${p['network']} · ${Fmt.dateTime(p['created_at'])}', style: const TextStyle(color: C.dim, fontSize: 12.5)),
                                        ]),
                                      ),
                                      Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
                                        Pill(p['status'].toString().toUpperCase(), color: statusColor(p['status'].toString())),
                                        if (pending) const Padding(padding: EdgeInsets.only(top: 4), child: Text('Tap to settle', style: TextStyle(color: C.warn, fontSize: 11.5))),
                                      ]),
                                    ]),
                                  );
                                },
                              ),
                      ),
          ),
        ]),
      ),
    );
  }
}
