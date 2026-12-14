import 'package:flutter/material.dart';

import '../core/api.dart';
import '../core/format.dart';
import '../core/theme.dart';
import '../widgets/form.dart';
import '../widgets/resource_page.dart';
import '../widgets/ui.dart';
import 'content_pages.dart';

class MatchesPage extends StatelessWidget {
  const MatchesPage({super.key});

  @override
  Widget build(BuildContext context) {
    return DefaultTabController(
      length: 4,
      child: PageFrame(
        title: 'Matches',
        actions: [
          IconButton(
            tooltip: 'Leagues',
            icon: const Icon(Icons.emoji_events_rounded),
            onPressed: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const LeaguesPage())),
          ),
        ],
        bottom: const TabBar(
          indicatorColor: C.accent,
          labelColor: C.accent,
          unselectedLabelColor: C.dim,
          dividerColor: C.line,
          tabs: [Tab(text: 'Live'), Tab(text: 'Upcoming'), Tab(text: 'Finished'), Tab(text: 'All')],
        ),
        body: const TabBarView(children: [
          _MatchList(scope: 'live'),
          _MatchList(scope: 'upcoming'),
          _MatchList(scope: 'finished'),
          _MatchList(scope: 'all'),
        ]),
      ),
    );
  }
}

const _statusOpts = [Opt('scheduled', 'Upcoming'), Opt('live', 'Live now'), Opt('finished', 'Finished')];

class _MatchList extends StatelessWidget {
  const _MatchList({required this.scope});
  final String scope;

  @override
  Widget build(BuildContext context) {
    return ResourcePage(
      key: ValueKey(scope),
      itemName: 'match',
      listPath: '/matches?scope=$scope',
      crudPath: '/fixtures',
      emptyIcon: Icons.sports_soccer_rounded,
      emptyTitle: scope == 'live' ? 'No live matches right now' : 'No matches',
      deleteMessage: 'The match is removed from Ratiba. Matches from the live data feed will not come back.',
      search: (r) => '${r['home_team']} ${r['away_team']} ${r['league_name']}',
      createDefaults: {'status': scope == 'live' ? 'live' : 'scheduled', 'kickoff_at': DateTime.now().toUtc().toIso8601String()},
      fields: (api) async {
        final leagues = await loadOptions(api, '/leagues');
        final channels = await loadOptions(api, '/channels', none: 'No channel');
        return [
          F('league_id', 'League', FT.select, required: true, options: leagues, help: leagues.isEmpty ? 'Add a league first (trophy icon, top right).' : null),
          const F('home_team', 'Home team', FT.text, required: true, hint: 'e.g. Simba SC'),
          const F('away_team', 'Away team', FT.text, required: true, hint: 'e.g. Yanga SC'),
          const F('kickoff_at', 'Kickoff', FT.datetime, required: true),
          const F('status', 'Status', FT.select, required: true, options: _statusOpts),
          const F('home_score', 'Home score', FT.number, hint: '0'),
          const F('away_score', 'Away score', FT.number, hint: '0'),
          const F('minute', 'Match minute', FT.text, hint: "e.g. 34'", help: 'Shown while the match is live. HT for half time.'),
          F('channel_id', 'Watch on channel', FT.select, options: channels, help: 'Tapping the match opens this channel.'),
          const F('home_logo', 'Home club badge URL', FT.text, hint: 'https://…/badge.png'),
          const F('away_logo', 'Away club badge URL', FT.text, hint: 'https://…/badge.png'),
          const F('home_short', 'Home short code', FT.text, hint: 'SIM', help: 'Shown when there is no badge.'),
          const F('away_short', 'Away short code', FT.text, hint: 'YAN'),
        ];
      },
      beforeSave: (d, create) {
        final status = d['status'];
        if (status == 'scheduled') {
          d['home_score'] = null;
          d['away_score'] = null;
          d['minute'] = null;
        } else {
          d['home_score'] ??= 0;
          d['away_score'] ??= 0;
          if (status == 'finished') d['minute'] = null;
        }
        return d;
      },
      rowBuilder: (ctx, r, rc) => _MatchRow(row: r, rc: rc),
    );
  }
}

class _MatchRow extends StatelessWidget {
  const _MatchRow({required this.row, required this.rc});
  final Row_ row;
  final RowCtx rc;

  int get _id => row['id'] as int;
  String get _status => (row['status'] ?? 'scheduled').toString();
  int get _home => (row['home_score'] as num?)?.toInt() ?? 0;
  int get _away => (row['away_score'] as num?)?.toInt() ?? 0;

  Future<void> _patch(BuildContext context, Map<String, dynamic> data) async {
    try {
      await rc.api.patch('/fixtures/$_id', data);
      await rc.reload();
    } on ApiError catch (e) {
      if (context.mounted) toast(context, e.message, error: true);
    }
  }

  Future<void> _setMinute(BuildContext context) async {
    final r = await showForm(
      context,
      title: 'Match minute',
      fields: const [F('minute', 'Minute', FT.text, hint: "e.g. 67'  or  HT")],
      values: {'minute': row['minute']},
    );
    if (r?.data != null && context.mounted) await _patch(context, {'minute': r!.data!['minute']});
  }

  @override
  Widget build(BuildContext context) {
    final live = _status == 'live';
    final finished = _status == 'finished';
    final kickoff = Fmt.parse(row['kickoff_at']);

    Widget centre;
    if (live || finished) {
      centre = Column(mainAxisSize: MainAxisSize.min, children: [
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
          decoration: BoxDecoration(color: live ? C.bad : C.surface2, borderRadius: BorderRadius.circular(10)),
          child: Text('$_home - $_away', style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700)),
        ),
        const SizedBox(height: 3),
        Text(live ? ((row['minute'] ?? 'LIVE').toString()) : 'FT', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: live ? C.bad : C.dim)),
      ]);
    } else {
      centre = Column(mainAxisSize: MainAxisSize.min, children: [
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
          decoration: BoxDecoration(color: C.accent, borderRadius: BorderRadius.circular(10)),
          child: Text(kickoff == null ? '--:--' : Fmt.time(kickoff), style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
        ),
        const SizedBox(height: 3),
        Text(kickoff == null ? '' : Fmt.date(row['kickoff_at']).replaceAll(RegExp(r' \d{4}$'), ''), style: const TextStyle(fontSize: 12, color: C.dim)),
      ]);
    }

    final auto = row['source'] == 'sportsdb';
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Row(children: [
        NetThumb(url: row['home_logo'] as String?, fallback: row['home_team'].toString(), size: 36),
        const SizedBox(width: 8),
        Expanded(child: Text(row['home_team'].toString(), maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600))),
        SizedBox(width: 78, child: Center(child: centre)),
        Expanded(child: Text(row['away_team'].toString(), maxLines: 2, overflow: TextOverflow.ellipsis, textAlign: TextAlign.end, style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600))),
        const SizedBox(width: 8),
        NetThumb(url: row['away_logo'] as String?, fallback: row['away_team'].toString(), size: 36),
      ]),
      const SizedBox(height: 10),
      Wrap(spacing: 6, runSpacing: 4, crossAxisAlignment: WrapCrossAlignment.center, children: [
        if (row['league_name'] != null) Text(row['league_name'].toString(), style: const TextStyle(color: C.dim, fontSize: 12.5)),
        if (live) const Pill('LIVE', color: C.bad),
        Pill(auto ? 'LIVE DATA' : 'MANUAL', color: auto ? C.dim : C.accent),
        if (row['channel_name'] != null) Pill(row['channel_name'].toString(), color: C.ok),
      ]),
      if (live) ...[
        const SizedBox(height: 10),
        Wrap(spacing: 8, runSpacing: 8, children: [
          _Mini('Home +1', Icons.add_rounded, () => _patch(context, {'home_score': _home + 1})),
          _Mini('Away +1', Icons.add_rounded, () => _patch(context, {'away_score': _away + 1})),
          _Mini('Minute', Icons.timer_outlined, () => _setMinute(context)),
          _Mini('End match', Icons.flag_rounded, () => _patch(context, {'status': 'finished', 'minute': null}), danger: true),
        ]),
      ],
      if (_status == 'scheduled') ...[
        const SizedBox(height: 10),
        _Mini('Go live now', Icons.play_arrow_rounded, () => _patch(context, {'status': 'live', 'home_score': 0, 'away_score': 0, 'minute': "1'"})),
      ],
    ]);
  }
}

class _Mini extends StatelessWidget {
  const _Mini(this.label, this.icon, this.onTap, {this.danger = false});
  final String label;
  final IconData icon;
  final VoidCallback onTap;
  final bool danger;
  @override
  Widget build(BuildContext context) {
    final c = danger ? C.bad : C.accent;
    return Material(
      color: c.withAlpha(28),
      borderRadius: BorderRadius.circular(10),
      child: InkWell(
        borderRadius: BorderRadius.circular(10),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            Icon(icon, size: 18, color: c),
            const SizedBox(width: 4),
            Text(label, style: TextStyle(color: c, fontWeight: FontWeight.w600, fontSize: 13)),
          ]),
        ),
      ),
    );
  }
}
