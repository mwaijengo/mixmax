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

enum _MatchFilter { all, live, upcoming, finished }

class RatibaScreen extends StatefulWidget {
  const RatibaScreen({super.key});
  @override
  State<RatibaScreen> createState() => _RatibaScreenState();
}

class _RatibaScreenState extends State<RatibaScreen> {
  List<FixtureDay> _days = [];
  String? _today;
  String? _selected;
  final Map<String, List<FixtureGroup>> _cache = {};
  List<FixtureGroup> _liveNowGroups = const [];
  _MatchFilter _filter = _MatchFilter.all;
  String? _error;
  bool _loading = true;
  bool _syncing = false;
  DateTime? _lastUpdated;
  Timer? _livePoll;
  Timer? _clockTick;
  int _loadSeq = 0;

  @override
  void initState() {
    super.initState();
    _loadDays();
    // Keep live scores, minutes, and upcoming matches fresh every 30 seconds.
    _livePoll = Timer.periodic(const Duration(seconds: 30), (_) {
      if (!mounted) return;
      _refreshLive(silent: true);
    });
    // Refresh countdown labels ("Dakika 15") every minute without hitting the network.
    _clockTick = Timer.periodic(const Duration(seconds: 60), (_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _livePoll?.cancel();
    _clockTick?.cancel();
    super.dispose();
  }

  List<FixtureGroup>? get _currentGroups {
    if (_filter == _MatchFilter.live && _selected == _today && _liveNowGroups.isNotEmpty) {
      return _liveNowGroups;
    }
    if (_selected == null) return null;
    return _cache[_selected!];
  }

  int get _globalLiveCount => _liveNowGroups.fold(0, (acc, g) => acc + g.fixtures.length);

  Future<void> _loadDays() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final state = context.read<AppState>();
      final (today, days) = await state.fixtureDays();
      if (!mounted) return;
      _today = today;
      _days = days;
      _selected ??= days.any((d) => d.date == today) ? today : (days.isNotEmpty ? days.first.date : today);
      await Future.wait([
        _loadFixtures(_selected!, forceLive: true),
        _loadLiveNow(force: true),
      ]);
      // Warm neighboring dates in the background so tapping Kesho / other dates is instant
      // and every day pill shows its match count.
      unawaited(_prefetchOtherDays());
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } catch (_) {
      if (mounted) setState(() => _error = 'Imeshindikana kupakia ratiba. Jaribu tena.');
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _prefetchOtherDays() async {
    final state = context.read<AppState>();
    for (final d in _days) {
      if (!mounted) return;
      if (d.date == _selected || _cache.containsKey(d.date)) continue;
      try {
        final groups = await state.fixtures(d.date);
        if (!mounted) return;
        setState(() {
          _cache[d.date] = groups;
          _updateDayStatsFromCache();
        });
      } catch (_) {}
    }
  }

  Future<void> _loadLiveNow({bool force = false}) async {
    try {
      final live = await context.read<AppState>().liveFixtures(force: force);
      if (!mounted) return;
      setState(() {
        _liveNowGroups = live;
        _updateDayStatsFromCache();
      });
    } catch (_) {/* optional live indicator */}
  }

  Future<void> _loadFixtures(String date, {bool silent = false, bool forceLive = false}) async {
    final seq = ++_loadSeq;
    final hasCached = _cache.containsKey(date);
    if (!silent && !hasCached) {
      setState(() {
        _loading = true;
        _error = null;
      });
    } else if (silent) {
      setState(() => _syncing = true);
    }
    try {
      final groups = await context.read<AppState>().fixtures(date, forceLive: forceLive);
      if (!mounted || seq != _loadSeq) return;
      setState(() {
        _cache[date] = groups;
        _error = null;
        _lastUpdated = DateTime.now();
        _updateDayStatsFromCache();
      });
    } on ApiException catch (e) {
      if (mounted && seq == _loadSeq && !hasCached) setState(() => _error = e.message);
    } catch (_) {
      if (mounted && seq == _loadSeq && !hasCached) {
        setState(() => _error = 'Imeshindikana kupakia mechi za siku hii.');
      }
    } finally {
      if (mounted && seq == _loadSeq) {
        setState(() {
          _loading = false;
          _syncing = false;
        });
      }
    }
  }

  Future<void> _refreshLive({bool silent = false}) async {
    final date = _selected ?? _today;
    if (date == null) return;
    await Future.wait([
      _loadFixtures(date, silent: silent, forceLive: true),
      _loadLiveNow(force: true),
    ]);
  }

  void _updateDayStatsFromCache() {
    if (_days.isEmpty) return;
    _days = [
      for (final d in _days)
        if (_cache.containsKey(d.date))
          _statsForDay(d.date, _cache[d.date]!)
        else if (d.date == _today && _liveNowGroups.isNotEmpty)
          FixtureDay(
            d.date,
            d.matches > _globalLiveCount ? d.matches : _globalLiveCount,
            live: _globalLiveCount,
            upcoming: d.upcoming,
          )
        else
          d,
    ];
  }

  FixtureDay _statsForDay(String date, List<FixtureGroup> groups) {
    var total = 0;
    var live = 0;
    var upcoming = 0;
    for (final g in groups) {
      for (final f in g.fixtures) {
        total++;
        if (f.isLive) live++;
        if (f.isScheduled) upcoming++;
      }
    }
    return FixtureDay(date, total, live: live, upcoming: upcoming);
  }

  List<FixtureGroup> _applyFilter(List<FixtureGroup> groups) {
    if (_filter == _MatchFilter.all) return groups;
    bool keep(Fixture f) => switch (_filter) {
          _MatchFilter.live => f.isLive,
          _MatchFilter.upcoming => f.isScheduled,
          _MatchFilter.finished => f.isFinished,
          _MatchFilter.all => true,
        };
    return [
      for (final g in groups)
        if (g.fixtures.any(keep)) FixtureGroup(g.league, g.fixtures.where(keep).toList()),
    ];
  }

  ({int all, int live, int upcoming, int finished}) _counts(List<FixtureGroup> groups) {
    var all = 0, live = 0, upcoming = 0, finished = 0;
    for (final g in groups) {
      for (final f in g.fixtures) {
        all++;
        if (f.isLive) {
          live++;
        } else if (f.isScheduled) {
          upcoming++;
        } else {
          finished++;
        }
      }
    }
    if (_selected == _today && _globalLiveCount > live) {
      live = _globalLiveCount;
    }
    return (all: all, live: live, upcoming: upcoming, finished: finished);
  }

  @override
  Widget build(BuildContext context) {
    final baseGroups = _selected == null ? const <FixtureGroup>[] : (_cache[_selected!] ?? const <FixtureGroup>[]);
    final counts = _counts(baseGroups);

    return SafeArea(
      bottom: false,
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        BrandHeader(
          subtitle: _lastUpdated == null
              ? 'Ratiba za Mpira · Live'
              : 'Ratiba za Mpira · Live (${Fmt.time(_lastUpdated!)})',
          trailing: Row(mainAxisSize: MainAxisSize.min, children: [
            if (_globalLiveCount > 0) ...[
              GestureDetector(
                onTap: () {
                  setState(() {
                    if (_today != null) _selected = _today;
                    _filter = _MatchFilter.live;
                  });
                  _refreshLive(silent: true);
                },
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                  decoration: BoxDecoration(
                    color: MX.live.withAlpha(32),
                    borderRadius: BorderRadius.circular(20),
                    border: Border.all(color: MX.live.withAlpha(170)),
                  ),
                  child: Row(mainAxisSize: MainAxisSize.min, children: [
                    const _PulsingDot(color: MX.live, size: 7),
                    const SizedBox(width: 6),
                    Text(
                      '$_globalLiveCount LIVE',
                      style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w800, color: MX.live, letterSpacing: 0.4),
                    ),
                  ]),
                ),
              ),
              const SizedBox(width: 8),
            ],
            Material(
              color: MX.surface2,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(12),
                side: const BorderSide(color: MX.border),
              ),
              child: InkWell(
                borderRadius: BorderRadius.circular(12),
                onTap: _syncing ? null : () => _refreshLive(silent: false),
                child: Padding(
                  padding: const EdgeInsets.all(8),
                  child: _syncing
                      ? const SizedBox(
                          width: 20,
                          height: 20,
                          child: CircularProgressIndicator(strokeWidth: 2, color: MX.orange),
                        )
                      : const Icon(Icons.refresh_rounded, size: 20, color: MX.orange),
                ),
              ),
            ),
          ]),
        ),
        SizedBox(
          height: 64,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 14),
            itemCount: _days.length,
            separatorBuilder: (_, _) => const SizedBox(width: 8),
            itemBuilder: (_, i) => _dayTab(_days[i]),
          ),
        ),
        const SizedBox(height: 6),
        SizedBox(
          height: 36,
          child: ListView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 14),
            children: [
              _filterChip(_MatchFilter.all, 'Zote', counts.all),
              const SizedBox(width: 8),
              _filterChip(_MatchFilter.live, 'Live', counts.live, isLive: true),
              const SizedBox(width: 8),
              _filterChip(_MatchFilter.upcoming, 'Zijazo', counts.upcoming),
              const SizedBox(width: 8),
              _filterChip(_MatchFilter.finished, 'Zilizokwisha', counts.finished),
            ],
          ),
        ),
        const SizedBox(height: 8),
        Expanded(child: _body()),
      ]),
    );
  }

  Widget _filterChip(_MatchFilter f, String label, int count, {bool isLive = false}) {
    final active = _filter == f;
    final accent = isLive ? MX.live : MX.orange;
    return GestureDetector(
      onTap: () => setState(() => _filter = f),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 160),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
        decoration: BoxDecoration(
          color: active ? accent : MX.surface2,
          borderRadius: BorderRadius.circular(20),
          border: Border.all(color: active ? accent : (isLive && count > 0 ? MX.live.withAlpha(140) : MX.border)),
        ),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          if (isLive && count > 0) ...[
            _PulsingDot(color: active ? Colors.white : MX.live, size: 6.5),
            const SizedBox(width: 6),
          ],
          Text(
            count > 0 ? '$label ($count)' : label,
            style: TextStyle(
              fontSize: 12,
              fontWeight: active ? FontWeight.w700 : FontWeight.w500,
              color: active ? Colors.white : (isLive && count > 0 ? MX.live : MX.text),
            ),
          ),
        ]),
      ),
    );
  }

  Widget _dayTab(FixtureDay d) {
    final date = Fmt.parseDay(d.date);
    final sel = d.date == _selected;
    final hasLive = d.live > 0;
    return GestureDetector(
      onTap: () {
        setState(() {
          _selected = d.date;
          if (_filter == _MatchFilter.live && d.date != _today) {
            _filter = _MatchFilter.all;
          }
        });
        _loadFixtures(d.date);
      },
      child: Column(children: [
        AnimatedContainer(
          duration: const Duration(milliseconds: 180),
          width: 82,
          height: 52,
          padding: const EdgeInsets.symmetric(horizontal: 6),
          decoration: BoxDecoration(
            color: sel ? MX.orange : MX.surface2,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: sel ? MX.orange : (hasLive ? MX.live.withAlpha(150) : MX.border)),
          ),
          child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
            Row(mainAxisAlignment: MainAxisAlignment.center, mainAxisSize: MainAxisSize.min, children: [
              if (hasLive) ...[
                _PulsingDot(color: sel ? Colors.white : MX.live, size: 6),
                const SizedBox(width: 4),
              ],
              Flexible(
                child: Text(
                  Fmt.relativeDay(date),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 12, fontWeight: sel ? FontWeight.w700 : FontWeight.w500),
                ),
              ),
            ]),
            const SizedBox(height: 1),
            Text(
              d.matches > 0 ? '${Fmt.dayMonth(date)} · ${d.matches}' : Fmt.dayMonth(date),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 10.5, color: sel ? Colors.white : MX.textDim),
            ),
          ]),
        ),
        const SizedBox(height: 4),
        Container(
          width: 28,
          height: 3,
          decoration: BoxDecoration(
            color: sel ? MX.orange : Colors.transparent,
            borderRadius: BorderRadius.circular(2),
          ),
        ),
      ]),
    );
  }

  Widget _body() {
    final raw = _currentGroups;
    if (_error != null && (raw == null || raw.isEmpty)) {
      return ErrorView(message: _error!, onRetry: _loadDays);
    }
    if (_loading && raw == null) {
      return const Center(child: CircularProgressIndicator(color: MX.orange));
    }
    final groups = _applyFilter(raw ?? const []);
    final emptyMsg = switch (_filter) {
      _MatchFilter.live => 'Hakuna mechi inayoendelea live kwa sasa',
      _MatchFilter.upcoming => 'Hakuna mechi zijazo siku hii',
      _MatchFilter.finished => 'Hakuna mechi zilizokwisha siku hii',
      _MatchFilter.all => 'Hakuna mechi siku hii',
    };
    return RefreshIndicator(
      color: MX.orange,
      onRefresh: () => _refreshLive(silent: false),
      child: groups.isEmpty
          ? ListView(children: [
              const SizedBox(height: 110),
              Icon(
                _filter == _MatchFilter.live ? Icons.live_tv_rounded : Icons.event_busy,
                size: 42,
                color: MX.textDim,
              ),
              const SizedBox(height: 8),
              Center(child: Text(emptyMsg, style: const TextStyle(color: MX.textDim, fontSize: 13))),
              if (_filter != _MatchFilter.all) ...[
                const SizedBox(height: 12),
                Center(
                  child: TextButton(
                    onPressed: () => setState(() => _filter = _MatchFilter.all),
                    child: const Text('Onyesha Mechi Zote', style: TextStyle(color: MX.orange)),
                  ),
                ),
              ],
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
    final liveInLeague = group.fixtures.where((f) => f.isLive).length;
    final canSeeAll = showSeeAll && !l.id.startsWith('espn-');

    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      decoration: BoxDecoration(
        color: MX.surface,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: liveInLeague > 0 ? MX.live.withAlpha(110) : MX.border),
      ),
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
                Text(l.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600, height: 1.15)),
                Text(
                  [
                    if (l.country != null && l.country!.isNotEmpty) l.country!,
                    'Mechi ${group.fixtures.length}',
                  ].join(' · '),
                  style: const TextStyle(fontSize: 11, color: MX.textDim),
                ),
              ]),
            ),
            if (liveInLeague > 0) ...[
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
                decoration: BoxDecoration(
                  color: MX.live.withAlpha(35),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Row(mainAxisSize: MainAxisSize.min, children: [
                  const _PulsingDot(color: MX.live, size: 5.5),
                  const SizedBox(width: 4),
                  Text(
                    '$liveInLeague LIVE',
                    style: const TextStyle(fontSize: 10, fontWeight: FontWeight.w800, color: MX.live),
                  ),
                ]),
              ),
              const SizedBox(width: 6),
            ],
            if (canSeeAll)
              Material(
                color: const Color(0xFF303036),
                borderRadius: BorderRadius.circular(20),
                child: InkWell(
                  borderRadius: BorderRadius.circular(20),
                  onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => LeagueFixturesScreen(league: l))),
                  child: const Padding(
                    padding: EdgeInsets.fromLTRB(10, 5, 4, 5),
                    child: Row(children: [
                      Text('Zote', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w500)),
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
    return CachedNetworkImage(
      imageUrl: league.logoUrl!,
      width: 26,
      height: 26,
      fit: BoxFit.contain,
      errorWidget: (_, _, _) => fallback,
    );
  }
}

class MatchRow extends StatelessWidget {
  const MatchRow({super.key, required this.fixture, this.showDate = false});
  final Fixture fixture;
  final bool showDate;

  String _upcomingLabel(DateTime kickoff) {
    final diff = kickoff.toLocal().difference(DateTime.now());
    if (!diff.isNegative && diff.inMinutes < 180) {
      if (diff.inMinutes <= 1) return 'Inaanza sasa';
      if (diff.inMinutes < 60) return 'Dakika ${diff.inMinutes}';
      final h = diff.inHours;
      final m = diff.inMinutes % 60;
      return m == 0 ? 'Baada ya saa $h' : 'Saa ${h}h ${m}m';
    }
    return showDate
        ? '${Fmt.relativeDay(kickoff)} ${Fmt.dayMonth(kickoff.toLocal())}'
        : Fmt.relativeDay(kickoff);
  }

  @override
  Widget build(BuildContext context) {
    final f = fixture;
    final s = context.read<AppState>();
    final channel = s.channelById(f.channelId);

    Widget center;
    if (f.isLive) {
      center = Column(mainAxisSize: MainAxisSize.min, children: [
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
          decoration: BoxDecoration(color: MX.live, borderRadius: BorderRadius.circular(10)),
          child: Text('${f.homeScore ?? 0} - ${f.awayScore ?? 0}', style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700)),
        ),
        const SizedBox(height: 3),
        Row(mainAxisAlignment: MainAxisAlignment.center, mainAxisSize: MainAxisSize.min, children: [
          const _PulsingDot(color: MX.live, size: 5.5),
          const SizedBox(width: 4),
          Text(
            f.minute ?? 'LIVE',
            style: const TextStyle(fontSize: 10.5, fontWeight: FontWeight.w700, color: MX.live),
          ),
        ]),
      ]);
    } else if (f.isFinished) {
      center = Column(mainAxisSize: MainAxisSize.min, children: [
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
          decoration: BoxDecoration(color: MX.surface2, borderRadius: BorderRadius.circular(10)),
          child: Text('${f.homeScore ?? 0} - ${f.awayScore ?? 0}', style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
        ),
        const SizedBox(height: 2),
        Text(f.minute ?? 'FT', style: const TextStyle(fontSize: 10.5, fontWeight: FontWeight.w600, color: MX.textDim)),
      ]);
    } else {
      center = Column(mainAxisSize: MainAxisSize.min, children: [
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3),
          decoration: BoxDecoration(color: MX.orange, borderRadius: BorderRadius.circular(10)),
          child: Text(Fmt.time(f.kickoffAt), style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700)),
        ),
        const SizedBox(height: 2),
        Text(
          _upcomingLabel(f.kickoffAt),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(fontSize: 10, fontWeight: FontWeight.w500, color: MX.textDim),
        ),
      ]);
    }

    return InkWell(
      onTap: channel == null
          ? () => showSnack(context, 'Kituo cha mechi hii kitatangazwa hivi karibuni')
          : () => openChannel(context, channel),
      child: Container(
        decoration: BoxDecoration(
          color: f.isLive ? MX.live.withAlpha(14) : null,
          border: const Border(top: BorderSide(color: MX.border)),
        ),
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
        child: Column(children: [
          Row(children: [
            TeamLogo(team: f.home, size: 28),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                f.home.name,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 12, fontWeight: f.isLive ? FontWeight.w600 : FontWeight.w500),
              ),
            ),
            Container(width: 1, height: 32, color: MX.border),
            SizedBox(width: 78, child: Center(child: center)),
            Container(width: 1, height: 32, color: MX.border),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                f.away.name,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                textAlign: TextAlign.end,
                style: TextStyle(fontSize: 12, fontWeight: f.isLive ? FontWeight.w600 : FontWeight.w500),
              ),
            ),
            const SizedBox(width: 8),
            TeamLogo(team: f.away, size: 28),
          ]),
          if (channel != null)
            Padding(
              padding: const EdgeInsets.only(top: 5),
              child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
                Icon(Icons.play_circle_filled_rounded, size: 13, color: f.isLive ? MX.live : MX.orange),
                const SizedBox(width: 4),
                Text(
                  'Tazama: ${channel.name}',
                  style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.w600, color: f.isLive ? MX.live : MX.orange),
                ),
              ]),
            ),
        ]),
      ),
    );
  }
}

class _PulsingDot extends StatefulWidget {
  const _PulsingDot({required this.color, this.size = 7});
  final Color color;
  final double size;

  @override
  State<_PulsingDot> createState() => _PulsingDotState();
}

class _PulsingDotState extends State<_PulsingDot> with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 950),
  )..repeat(reverse: true);

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return FadeTransition(
      opacity: Tween<double>(begin: 0.35, end: 1.0).animate(_c),
      child: Container(
        width: widget.size,
        height: widget.size,
        decoration: BoxDecoration(color: widget.color, shape: BoxShape.circle),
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
