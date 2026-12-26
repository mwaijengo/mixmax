import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../core/api.dart';
import '../core/format.dart';
import '../core/session.dart';
import '../core/theme.dart';
import '../widgets/app_mode_switch.dart';
import '../widgets/ui.dart';

class DashboardPage extends StatefulWidget {
  const DashboardPage({super.key, required this.go});

  /// Jumps to another section by its id (see shell.dart).
  final void Function(String id) go;

  @override
  State<DashboardPage> createState() => _DashboardPageState();
}

class _DashboardPageState extends State<DashboardPage> {
  Map<String, dynamic>? _s;
  String? _error;

  AdminApi get _api => context.read<Session>().api;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final r = await _api.get('/stats');
      if (mounted) {
        setState(() {
          _s = Map<String, dynamic>.from(r as Map);
          _error = null;
        });
      }
    } on ApiError catch (e) {
      if (mounted) setState(() => _error = e.message);
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = _s;
    return PageFrame(
      title: 'Dashboard',
      actions: [IconButton(onPressed: _load, tooltip: 'Refresh', icon: const Icon(Icons.refresh_rounded))],
      body: _error != null && s == null
          ? ErrorState(message: _error!, onRetry: _load)
          : s == null
              ? const Center(child: CircularProgressIndicator())
              : RefreshIndicator(
                  color: C.accent,
                  onRefresh: _load,
                  child: Constrained(
                    child: ListView(padding: const EdgeInsets.fromLTRB(16, 4, 16, 40), children: [
                      AppModeSwitchCard(
                        initialValue: s['magazineMode'] == true,
                        onChanged: (v) => setState(() => s['magazineMode'] = v),
                      ),
                      LayoutBuilder(builder: (ctx, c) {
                        final cols = c.maxWidth >= 720 ? 4 : 2;
                        const gap = 12.0;
                        final w = (c.maxWidth - gap * (cols - 1)) / cols;
                        final tiles = <Widget>[
                          StatTile(icon: Icons.people_alt_rounded, label: 'Users', value: Fmt.money(s['users']), hint: '+${s['newUsersToday']} today', onTap: () => widget.go('users')),
                          StatTile(icon: Icons.verified_rounded, label: 'Subscribers', value: Fmt.money(s['activeSubscribers']), color: C.ok, hint: '${s['expiredUsers']} expired', onTap: () => widget.go('users')),
                          StatTile(icon: Icons.payments_rounded, label: 'Revenue (30 days)', value: Fmt.compact(s['revenue30dTzs']), hint: 'TSh', color: C.accent, onTap: () => widget.go('payments')),
                          StatTile(icon: Icons.hourglass_bottom_rounded, label: 'Pending payments', value: '${s['pendingPayments']}', color: C.warn, hint: '${s['failedPayments']} failed', onTap: () => widget.go('payments')),
                          StatTile(icon: Icons.sensors_rounded, label: 'Live matches', value: '${s['liveMatches']}', color: C.bad, hint: '${s['upcomingMatches']} upcoming', onTap: () => widget.go('matches')),
                          StatTile(icon: Icons.live_tv_rounded, label: 'Channels', value: '${s['channels']}', hint: '${s['activeChannels']} active', onTap: () => widget.go('channels')),
                          StatTile(icon: Icons.account_balance_wallet_rounded, label: 'Total revenue', value: Fmt.compact(s['revenueTzs']), hint: 'TSh', color: C.ok, onTap: () => widget.go('payments')),
                          StatTile(icon: Icons.notifications_rounded, label: 'Notifications sent', value: '${s['notificationsSent']}', onTap: () => widget.go('notifications')),
                        ];
                        return Wrap(spacing: gap, runSpacing: gap, children: [for (final t in tiles) SizedBox(width: w, child: t)]);
                      }),
                      const SectionLabel('Quick actions'),
                      Wrap(spacing: 10, runSpacing: 10, children: [
                        FilledButton.icon(onPressed: () => widget.go('matches'), icon: const Icon(Icons.add_rounded), label: const Text('Add match')),
                        OutlinedButton.icon(onPressed: () => widget.go('notifications'), icon: const Icon(Icons.campaign_rounded, size: 20), label: const Text('Send notification')),
                        OutlinedButton.icon(onPressed: () => widget.go('channels'), icon: const Icon(Icons.live_tv_rounded, size: 20), label: const Text('Channels')),
                        OutlinedButton.icon(onPressed: () => widget.go('banners'), icon: const Icon(Icons.view_carousel_rounded, size: 20), label: const Text('Banners')),
                      ]),
                      const SizedBox(height: 4),
                      LayoutBuilder(builder: (ctx, c) {
                        final series = (s['series'] as List).cast<Map>();
                        final signups = _Chart(title: 'New users · 7 days', color: C.accent, days: [for (final d in series) d['date'].toString()], values: [for (final d in series) (d['signups'] as num).toDouble()]);
                        final revenue = _Chart(title: 'Revenue · 7 days (TSh)', color: C.ok, days: [for (final d in series) d['date'].toString()], values: [for (final d in series) (d['revenue'] as num).toDouble()], money: true);
                        if (c.maxWidth >= 720) {
                          return Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                            Expanded(child: signups),
                            const SizedBox(width: 12),
                            Expanded(child: revenue),
                          ]);
                        }
                        return Column(children: [signups, const SizedBox(height: 12), revenue]);
                      }),
                    ]),
                  ),
                ),
    );
  }
}

class _Chart extends StatelessWidget {
  const _Chart({required this.title, required this.color, required this.days, required this.values, this.money = false});
  final String title;
  final Color color;
  final List<String> days;
  final List<double> values;
  final bool money;

  @override
  Widget build(BuildContext context) {
    final maxV = values.fold<double>(0, (a, b) => b > a ? b : a);
    final total = values.fold<double>(0, (a, b) => a + b);
    return Panel(
      padding: const EdgeInsets.all(16),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Expanded(child: Text(title, style: const TextStyle(color: C.dim, fontSize: 13))),
          Text(money ? Fmt.compact(total) : total.round().toString(), style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
        ]),
        const SizedBox(height: 16),
        SizedBox(
          height: 130,
          child: Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
            for (var i = 0; i < values.length; i++)
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 4),
                  child: Column(mainAxisAlignment: MainAxisAlignment.end, children: [
                    Text(values[i] == 0 ? '' : (money ? Fmt.compact(values[i]) : values[i].round().toString()), style: const TextStyle(color: C.dim, fontSize: 10.5)),
                    const SizedBox(height: 4),
                    Container(
                      height: maxV == 0 ? 4 : (4 + 82 * values[i] / maxV),
                      decoration: BoxDecoration(color: values[i] == 0 ? C.surface2 : color, borderRadius: BorderRadius.circular(6)),
                    ),
                    const SizedBox(height: 6),
                    Text(Fmt.shortDay(days[i]).split(' ').first, style: const TextStyle(color: C.dim, fontSize: 11)),
                  ]),
                ),
              ),
          ]),
        ),
      ]),
    );
  }
}
