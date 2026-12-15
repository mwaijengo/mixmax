import 'dart:async';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../core/api.dart';
import '../core/format.dart';
import '../core/theme.dart';
import '../models/models.dart';
import '../state/app_state.dart';
import '../widgets/common.dart';
import 'player_launcher.dart';

class RatibaScreen extends StatefulWidget {
  const RatibaScreen({super.key});
  @override
  State<RatibaScreen> createState() => _RatibaScreenState();
}

class _RatibaScreenState extends State<RatibaScreen> {
  List<FixtureDay> _days = [];
  String? _selected;
  List<FixtureGroup>? _groups;
  String? _error;
  bool _loading = true;
  Timer? _refresh;

  @override
  void initState() {
    super.initState();
    _loadDays();
    // Keep live scores fresh while the tab is alive.
    _refresh = Timer.periodic(const Duration(seconds: 60), (_) {
      if (_selected != null) _loadFixtures(_selected!, silent: true);
    });
  }

  @override
  void dispose() {
    _refresh?.cancel();
    super.dispose();
  }

  Future<void> _loadDays() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final (today, days) = await context.read<AppState>().fixtureDays();
      if (!mounted) return;
      _days = days;
      _selected ??= today;
      await _loadFixtures(_selected!);
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _loadFixtures(String date, {bool silent = false}) async {
    if (!silent) setState(() => _loading = true);
    try {
      final g = await context.read<AppState>().fixtures(date);
      if (mounted) setState(() {
        _groups = g;
        _error = null;
      });
    } on ApiException catch (e) {
      if (mounted && !silent) setState(() => _error = e.message);
    } finally {
      if (mounted && !silent) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      bottom: false,
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        BrandHeader(
          subtitle: 'Ratiba za Mpira',
          trailing: Container(
            padding: const EdgeInsets.all(8),
            decoration: BoxDecoration(
              color: MX.surface2,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: MX.border),
            ),
            child: const Icon(Icons.sports_soccer_rounded, size: 22, color: MX.orange),
          ),
        ),
        SizedBox(
          height: 56,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 14),
            itemCount: _days.length,
            separatorBuilder: (_, __) => const SizedBox(width: 8),
            itemBuilder: (_, i) => _dayTab(_days[i]),
          ),
        ),
        const SizedBox(height: 6),
        Expanded(child: _body()),
      ]),
    );
  }

  Widget _dayTab(FixtureDay d) {
    final date = Fmt.parseDay(d.date);
    final sel = d.date == _selected;
    return GestureDetector(
      onTap: () {
        setState(() => _selected = d.date);
        _loadFixtures(d.date);
      },
      child: Column(children: [
        AnimatedContainer(
          duration: const Duration(milliseconds: 180),
          width: 78,
          height: 44,
          decoration: BoxDecoration(
            color: sel ? MX.orange : MX.surface2,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: sel ? MX.orange : MX.border),
          ),
          child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
            Text(Fmt.relativeDay(date), style: TextStyle(fontSize: 12, fontWeight: sel ? FontWeight.w600 : FontWeight.w500)),
            Text(Fmt.dayMonth(date), style: TextStyle(fontSize: 10.5, color: sel ? Colors.white : MX.textDim)),
          ]),
        ),
        const SizedBox(height: 4),
        Container(width: 28, height: 3, decoration: BoxDecoration(color: sel ? MX.orange : Colors.transparent, borderRadius: BorderRadius.circular(2))),
      ]),
    );
  }

  Widget _body() {
    if (_error != null && _groups == null) return ErrorView(message: _error!, onRetry: _loadDays);
    if (_loading && _groups == null) return const Center(child: CircularProgressIndicator(color: MX.orange));
    final groups = _groups ?? [];
    return RefreshIndicator(
      color: MX.orange,
      onRefresh: () => _loadFixtures(_selected!),
      child: groups.isEmpty
          ? ListView(children: const [
              SizedBox(height: 110),
              Icon(Icons.event_busy, size: 42, color: MX.textDim),
              SizedBox(height: 8),
              Center(child: Text('Hakuna mechi siku hii', style: TextStyle(color: MX.textDim, fontSize: 13))),
            ])
          : ListView.builder(
              padding: const EdgeInsets.fromLTRB(14, 0, 14, 20),
              itemCount: groups.length,
              itemBuilder: (_, i) => LeagueSection(group: groups[i]),
            ),
    );
  }
}

class LeagueSection extends StatelessWidget {
  const LeagueSection({super.key, required this.group, this.showSeeAll = true});
  final FixtureGroup group;
  final bool showSeeAll;

  @override
  Widget build(BuildContext context) {
    final l = group.league;
    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      decoration: BoxDecoration(color: MX.surface, borderRadius: BorderRadius.circular(14), border: Border.all(color: MX.border)),
      clipBehavior: Clip.antiAlias,
      child: Column(children: [
        Container(
          color: MX.surface2,
          padding: const EdgeInsets.fromLTRB(10, 8, 8, 8),
          child: Row(children: [
            LeagueLogo(league: l),
            const SizedBox(width: 10),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(l.name, style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600, height: 1.15)),
                if (l.country != null) Text(l.country!, style: const TextStyle(fontSize: 11, color: MX.textDim)),
              ]),
            ),
            if (showSeeAll)
              Material(
                color: const Color(0xFF303036),
                borderRadius: BorderRadius.circular(20),
                child: InkWell(
                  borderRadius: BorderRadius.circular(20),
                  onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => LeagueFixturesScreen(league: l))),
                  child: const Padding(
                    padding: EdgeInsets.fromLTRB(10, 5, 4, 5),
                    child: Row(children: [
                      Text('Tazama Zote', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w500)),
                      Icon(Icons.chevron_right, size: 15),
                    ]),
                  ),
                ),
              ),
          ]),
        ),
        for (final f in group.fixtures) MatchRow(fixture: f),
      ]),
    );
  }
}

class LeagueLogo extends StatelessWidget {
  const LeagueLogo({super.key, required this.league});
  final League league;
  @override
  Widget build(BuildContext context) {
    const fallback = SizedBox(width: 26, height: 26, child: Icon(Icons.emoji_events_rounded, size: 20, color: MX.orange));
    if (league.logoUrl == null || league.logoUrl!.isEmpty) return fallback;
    return CachedNetworkImage(imageUrl: league.logoUrl!, width: 26, height: 26, fit: BoxFit.contain, errorWidget: (_, __, ___) => fallback);
  }
}

class MatchRow extends StatelessWidget {
  const MatchRow({super.key, required this.fixture, this.showDate = false});
  final Fixture fixture;
  final bool showDate;

  @override
  Widget build(BuildContext context) {
    final f = fixture;
    final s = context.read<AppState>();
    final channel = s.channelById(f.channelId);

    Widget center;
    if (f.isLive || f.isFinished) {
      center = Column(mainAxisSize: MainAxisSize.min, children: [
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3),
          decoration: BoxDecoration(color: f.isLive ? MX.live : MX.surface2, borderRadius: BorderRadius.circular(10)),
          child: Text('${f.homeScore ?? 0} - ${f.awayScore ?? 0}', style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
        ),
        const SizedBox(height: 2),
        Text(f.isLive ? (f.minute ?? 'LIVE') : 'FT', style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.w600, color: f.isLive ? MX.live : MX.textDim)),
      ]);
    } else {
      center = Column(mainAxisSize: MainAxisSize.min, children: [
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3),
          decoration: BoxDecoration(color: MX.orange, borderRadius: BorderRadius.circular(10)),
          child: Text(Fmt.time(f.kickoffAt), style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
        ),
        const SizedBox(height: 2),
        Text(showDate ? '${Fmt.relativeDay(f.kickoffAt)} ${Fmt.dayMonth(f.kickoffAt.toLocal())}' : Fmt.relativeDay(f.kickoffAt),
            style: const TextStyle(fontSize: 10.5, fontWeight: FontWeight.w400, color: MX.textDim)),
      ]);
    }

    return InkWell(
      onTap: channel == null
          ? () => showSnack(context, 'Kituo cha mechi hii kitatangazwa hivi karibuni')
          : () => openChannel(context, channel),
      child: Container(
        decoration: const BoxDecoration(border: Border(top: BorderSide(color: MX.border))),
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
        child: Row(children: [
          TeamLogo(team: f.home, size: 28),
          const SizedBox(width: 8),
          Expanded(child: Text(f.home.name, maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w500))),
          Container(width: 1, height: 32, color: MX.border),
          SizedBox(width: 72, child: Center(child: center)),
          Container(width: 1, height: 32, color: MX.border),
          const SizedBox(width: 8),
          Expanded(child: Text(f.away.name, maxLines: 2, overflow: TextOverflow.ellipsis, textAlign: TextAlign.end, style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w500))),
          const SizedBox(width: 8),
          TeamLogo(team: f.away, size: 28),
        ]),
      ),
    );
  }
}

class LeagueFixturesScreen extends StatelessWidget {
  const LeagueFixturesScreen({super.key, required this.league});
  final League league;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text(league.name)),
      body: FutureBuilder<(League, List<Fixture>)>(
        future: context.read<AppState>().leagueFixtures(league.id),
        builder: (ctx, snap) {
          if (snap.hasError) {
            return ErrorView(
              message: snap.error.toString(),
              onRetry: () => Navigator.of(ctx).pushReplacement(MaterialPageRoute(builder: (_) => LeagueFixturesScreen(league: league))),
            );
          }
          if (!snap.hasData) return const Center(child: CircularProgressIndicator(color: MX.orange));
          final fixtures = snap.data!.$2;
          if (fixtures.isEmpty) {
            return const Center(child: Text('Hakuna mechi zijazo', style: TextStyle(color: MX.textDim, fontSize: 14)));
          }
          return ListView(padding: const EdgeInsets.all(16), children: [
            Container(
              decoration: BoxDecoration(color: MX.surface, borderRadius: BorderRadius.circular(16), border: Border.all(color: MX.border)),
              clipBehavior: Clip.antiAlias,
              child: Column(children: [for (final f in fixtures) MatchRow(fixture: f, showDate: true)]),
            ),
          ]);
        },
      ),
    );
  }
}
