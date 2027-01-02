import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../core/session.dart';
import '../core/theme.dart';
import '../widgets/ui.dart';
import 'content_pages.dart';
import 'dashboard_page.dart';
import 'data_page.dart';
import 'matches_page.dart';
import 'notifications_page.dart';
import 'offers_page.dart';
import 'payments_page.dart';
import 'remote_settings_pages.dart';
import 'settings_page.dart';
import 'users_page.dart';

class _NavItem {
  const _NavItem(this.id, this.label, this.icon, this.page);
  final String id;
  final String label;
  final IconData icon;
  final Widget Function(void Function(String) go) page;
}

/// Primary destinations shown in the bottom bar / rail.
final _primary = <_NavItem>[
  _NavItem('dashboard', 'Home', Icons.dashboard_rounded, (go) => DashboardPage(go: go)),
  _NavItem('users', 'Users', Icons.people_alt_rounded, (_) => const UsersPage()),
  _NavItem('matches', 'Matches', Icons.sports_soccer_rounded, (_) => const MatchesPage()),
  _NavItem('channels', 'Channels', Icons.live_tv_rounded, (_) => const ChannelsPage()),
];

/// Secondary destinations, opened from "More" on phones or listed below on wide screens.
final _more = <_NavItem>[
  _NavItem('offers', 'Offers (Ofa)', Icons.local_offer_rounded, (_) => const OffersPage()),
  _NavItem('notifications', 'Notifications', Icons.campaign_rounded, (_) => const NotificationsPage()),
  _NavItem('payments', 'Payments', Icons.payments_rounded, (_) => const PaymentsPage()),
  _NavItem('banners', 'Banners', Icons.view_carousel_rounded, (_) => const BannersPage()),
  _NavItem('plans', 'Plans', Icons.workspace_premium_rounded, (_) => const PlansPage()),
  _NavItem('player', 'Player settings', Icons.smart_display_rounded, (_) => const PlayerSettingsPage()),
  _NavItem('paysettings', 'Payment settings', Icons.account_balance_wallet_rounded, (_) => const PaymentSettingsPage()),
  _NavItem('about', 'About page', Icons.info_rounded, (_) => const AboutSettingsPage()),
  _NavItem('settings', 'App settings', Icons.tune_rounded, (_) => const SettingsPage()),
  _NavItem('data', 'Data & account', Icons.storage_rounded, (_) => const DataPage()),
];

List<_NavItem> get _all => [..._primary, ..._more];

class Shell extends StatefulWidget {
  const Shell({super.key});
  @override
  State<Shell> createState() => _ShellState();
}

class _ShellState extends State<Shell> {
  String _id = 'dashboard';

  void _go(String id) {
    if (_all.any((i) => i.id == id)) setState(() => _id = id);
  }

  _NavItem get _current => _all.firstWhere((i) => i.id == _id, orElse: () => _primary.first);

  Future<void> _openMore() async {
    final picked = await showModalBottomSheet<String>(
      context: context,
      backgroundColor: C.surface,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(24))),
      isScrollControlled: true,
      constraints: BoxConstraints(maxHeight: MediaQuery.of(context).size.height * 0.85),
      builder: (ctx) => SafeArea(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          const Padding(
            padding: EdgeInsets.fromLTRB(20, 8, 20, 8),
            child: Align(
              alignment: Alignment.centerLeft,
              child: Text('More', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
            ),
          ),
          // The list scrolls when there are more pages than fit on the screen.
          Flexible(
            child: ListView(shrinkWrap: true, children: [
              for (final i in _more)
                ListTile(
                  leading: Icon(i.icon, color: i.id == _id ? C.accent : C.dim),
                  title: Text(i.label, style: TextStyle(fontWeight: FontWeight.w600, color: i.id == _id ? C.accent : C.text)),
                  trailing: i.id == _id ? const Icon(Icons.check_rounded, color: C.accent, size: 20) : null,
                  onTap: () => Navigator.pop(ctx, i.id),
                ),
            ]),
          ),
          const Divider(height: 1, color: C.line),
          ListTile(
            leading: const Icon(Icons.logout_rounded, color: C.accent),
            title: const Text('Sign out', style: TextStyle(fontWeight: FontWeight.w600)),
            onTap: () {
              Navigator.pop(ctx);
              context.read<Session>().logout();
            },
          ),
          const SizedBox(height: 4),
        ]),
      ),
    );
    if (picked != null) _go(picked);
  }

  @override
  Widget build(BuildContext context) {
    final wide = isWide(context);
    final page = KeyedSubtree(key: ValueKey(_id), child: _current.page(_go));

    if (wide) {
      return PopScope(
        canPop: _id == 'dashboard',
        onPopInvokedWithResult: (didPop, _) {
          if (!didPop && _id != 'dashboard') _go('dashboard');
        },
        child: Scaffold(
          backgroundColor: C.bg,
          body: Row(children: [
            _Rail(selectedId: _id, onSelect: _go),
            const VerticalDivider(width: 1, color: C.line),
            Expanded(child: page),
          ]),
        ),
      );
    }

    final inMore = _more.any((i) => i.id == _id);
    final bottomIndex = inMore ? 4 : _primary.indexWhere((i) => i.id == _id).clamp(0, 3);

    return PopScope(
      canPop: _id == 'dashboard',
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && _id != 'dashboard') _go('dashboard');
      },
      child: Scaffold(
        backgroundColor: C.bg,
        body: page,
        bottomNavigationBar: NavigationBar(
          selectedIndex: bottomIndex,
          onDestinationSelected: (i) {
            if (i == 4) {
              _openMore();
            } else {
              _go(_primary[i].id);
            }
          },
          destinations: [
            for (final i in _primary) NavigationDestination(icon: Icon(i.icon), label: i.label),
            NavigationDestination(
              icon: Badge(
                isLabelVisible: inMore,
                backgroundColor: C.accent,
                smallSize: 8,
                child: const Icon(Icons.more_horiz_rounded),
              ),
              label: 'More',
            ),
          ],
        ),
      ),
    );
  }
}

class _Rail extends StatelessWidget {
  const _Rail({required this.selectedId, required this.onSelect});
  final String selectedId;
  final void Function(String) onSelect;

  @override
  Widget build(BuildContext context) {
    final session = context.read<Session>();
    return ColoredBox(
      color: C.surface,
      child: SafeArea(
        child: SizedBox(
          width: 232,
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            const Padding(
              padding: EdgeInsets.fromLTRB(20, 20, 20, 8),
              child: Row(children: [
                Icon(Icons.play_arrow_rounded, color: C.accent, size: 32),
                SizedBox(width: 4),
                Text('MixMax', style: TextStyle(fontSize: 20, fontWeight: FontWeight.w800, letterSpacing: -0.4)),
                Text(' Admin', style: TextStyle(fontSize: 20, fontWeight: FontWeight.w500, color: C.dim)),
              ]),
            ),
            const Padding(
              padding: EdgeInsets.fromLTRB(20, 0, 20, 16),
              child: Text('Control centre', style: TextStyle(color: C.dim, fontSize: 12.5)),
            ),
            Expanded(
              child: ListView(
                padding: const EdgeInsets.symmetric(horizontal: 10),
                children: [
                  for (final i in _primary) _RailTile(item: i, selected: selectedId == i.id, onTap: () => onSelect(i.id)),
                  const Padding(
                    padding: EdgeInsets.fromLTRB(12, 16, 12, 8),
                    child: Text('MANAGE', style: TextStyle(color: C.dim, fontSize: 11, fontWeight: FontWeight.w700, letterSpacing: 0.8)),
                  ),
                  for (final i in _more) _RailTile(item: i, selected: selectedId == i.id, onTap: () => onSelect(i.id)),
                ],
              ),
            ),
            const Divider(height: 1, color: C.line),
            ListTile(
              leading: const Icon(Icons.logout_rounded, color: C.accent),
              title: const Text('Sign out', style: TextStyle(fontWeight: FontWeight.w600, fontSize: 14)),
              onTap: session.logout,
            ),
          ]),
        ),
      ),
    );
  }
}

class _RailTile extends StatelessWidget {
  const _RailTile({required this.item, required this.selected, required this.onTap});
  final _NavItem item;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 4),
      child: Material(
        color: selected ? C.accent.withAlpha(36) : Colors.transparent,
        borderRadius: BorderRadius.circular(12),
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(12),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
            child: Row(children: [
              Icon(item.icon, size: 22, color: selected ? C.accent : C.dim),
              const SizedBox(width: 12),
              Expanded(
                child: Text(item.label, style: TextStyle(fontWeight: FontWeight.w600, fontSize: 14.5, color: selected ? C.accent : C.text)),
              ),
            ]),
          ),
        ),
      ),
    );
  }
}
