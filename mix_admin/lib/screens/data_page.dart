import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../core/api.dart';
import '../core/session.dart';
import '../core/theme.dart';
import '../widgets/ui.dart';

class _Target {
  const _Target(this.id, this.icon, this.title, this.subtitle, {this.severe = false});
  final String id;
  final IconData icon;
  final String title;
  final String subtitle;
  final bool severe;
}

const _targets = [
  _Target('finished_matches', Icons.sports_score_rounded, 'Finished matches', 'Removes every match that has ended.'),
  _Target('all_matches', Icons.sports_soccer_rounded, 'All matches', 'Removes live, upcoming and finished matches.', severe: true),
  _Target('notifications', Icons.notifications_off_outlined, 'All notifications', 'Empties every user\'s inbox.'),
  _Target('banners', Icons.view_carousel_outlined, 'All banners', 'Clears the home carousel.'),
  _Target('payments_failed', Icons.money_off_rounded, 'Failed payments', 'Removes failed payment records.'),
  _Target('users_without_plan', Icons.person_off_outlined, 'Users without a plan', 'Deletes everyone who is not subscribed right now.', severe: true),
  _Target('channels', Icons.live_tv_rounded, 'All channels', 'Deletes every channel and its streams.', severe: true),
];

class DataPage extends StatelessWidget {
  const DataPage({super.key});

  Future<void> _clear(BuildContext context, _Target t) async {
    final api = context.read<Session>().api;
    final ok = await confirmTyped(context, title: 'Delete: ${t.title}', message: '${t.subtitle}\nThis cannot be undone.');
    if (!ok || !context.mounted) return;
    try {
      final r = await api.post('/danger/clear', {'target': t.id, 'confirm': 'DELETE'}) as Map;
      if (context.mounted) toast(context, '${r['deleted']} item${r['deleted'] == 1 ? '' : 's'} deleted');
    } on ApiError catch (e) {
      if (context.mounted) toast(context, e.message, error: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final session = context.read<Session>();
    return PageFrame(
      title: 'Data & account',
      body: Constrained(
        maxWidth: 720,
        child: ListView(padding: const EdgeInsets.fromLTRB(16, 4, 16, 40), children: [
          const SectionLabel('Delete data'),
          Panel(
            padding: EdgeInsets.zero,
            child: Column(children: [
              for (var i = 0; i < _targets.length; i++) ...[
                if (i > 0) const Divider(height: 1, color: C.line),
                ListTile(
                  leading: Icon(_targets[i].icon, color: _targets[i].severe ? C.bad : C.dim),
                  title: Text(_targets[i].title, style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 15)),
                  subtitle: Text(_targets[i].subtitle, style: const TextStyle(color: C.dim, fontSize: 12.5)),
                  trailing: const Icon(Icons.chevron_right_rounded, color: C.dim),
                  onTap: () => _clear(context, _targets[i]),
                ),
              ],
            ]),
          ),
          const SectionLabel('Account'),
          Panel(
            padding: EdgeInsets.zero,
            child: Column(children: [
              ListTile(
                leading: const Icon(Icons.dns_rounded, color: C.dim),
                title: const Text('Server', style: TextStyle(fontWeight: FontWeight.w600, fontSize: 15)),
                subtitle: Text(session.baseUrl, style: const TextStyle(color: C.dim, fontSize: 12.5)),
              ),
              const Divider(height: 1, color: C.line),
              ListTile(
                leading: const Icon(Icons.logout_rounded, color: C.accent),
                title: const Text('Sign out', style: TextStyle(fontWeight: FontWeight.w600, fontSize: 15)),
                onTap: session.logout,
              ),
            ]),
          ),
        ]),
      ),
    );
  }
}
