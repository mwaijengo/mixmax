import 'dart:convert';

import 'package:http/http.dart' as http;

import '../models/models.dart';

/// Direct real-time football feed (ESPN public soccer scoreboard) used to enrich
/// Ratiba with live scores, exact minutes, and full daily schedules across all
/// dates while preserving any admin-linked channels and manual fixtures from MixMax API.
class LiveFixturesFeed {
  LiveFixturesFeed({http.Client? client}) : _client = client ?? http.Client();

  final http.Client _client;
  static const _timeout = Duration(seconds: 12);

  /// Short-lived cache per ESPN compact date (`YYYYMMDD`) so switching tabs is instant
  /// while live polling every 30s still fetches fresh scores.
  final Map<String, ({DateTime at, List<FixtureGroup> groups})> _rawDayCache = {};
  static const _cacheTtl = Duration(seconds: 25);

  static const _knownLeagues = <String, ({String id, String name, String? country, int sort})>{
    'tza.1': (id: 'tpl', name: 'NBC Premier League', country: 'Tanzania', sort: 1),
    'caf.champions': (id: 'caf-cl', name: 'CAF Champions League', country: 'Afrika', sort: 2),
    'caf.confed': (id: 'caf-cc', name: 'CAF Confederation Cup', country: 'Afrika', sort: 3),
    'caf.nations': (id: 'afcon', name: 'Africa Cup of Nations', country: 'Afrika', sort: 4),
    'eng.1': (id: 'epl', name: 'Premier League', country: 'Uingereza', sort: 5),
    'uefa.champions': (id: 'ucl', name: 'UEFA Champions League', country: 'Ulaya', sort: 6),
    'uefa.europa': (id: 'uel', name: 'UEFA Europa League', country: 'Ulaya', sort: 7),
    'uefa.europa.conf': (id: 'uecl', name: 'UEFA Conference League', country: 'Ulaya', sort: 8),
    'esp.1': (id: 'laliga', name: 'La Liga', country: 'Hispania', sort: 9),
    'ita.1': (id: 'seriea', name: 'Serie A', country: 'Italia', sort: 10),
    'ger.1': (id: 'bundesliga', name: 'Bundesliga', country: 'Ujerumani', sort: 11),
    'fra.1': (id: 'ligue1', name: 'Ligue 1', country: 'Ufaransa', sort: 12),
    'eng.fa': (id: 'facup', name: 'FA Cup', country: 'Uingereza', sort: 13),
    'eng.league_cup': (id: 'carabao', name: 'Carabao Cup', country: 'Uingereza', sort: 14),
    'esp.copa_del_rey': (id: 'copadelrey', name: 'Copa del Rey', country: 'Hispania', sort: 15),
    'ita.coppa_italia': (id: 'coppaitalia', name: 'Coppa Italia', country: 'Italia', sort: 16),
    'ger.dfb_pokal': (id: 'dfbpokal', name: 'DFB-Pokal', country: 'Ujerumani', sort: 17),
    'fra.coupe_de_france': (id: 'coupedefrance', name: 'Coupe de France', country: 'Ufaransa', sort: 18),
    'fifa.world': (id: 'worldcup', name: 'FIFA World Cup', country: 'Kimataifa', sort: 19),
    'fifa.intercontinental_cup': (id: 'fifa-ic', name: 'FIFA Intercontinental Cup', country: 'Kimataifa', sort: 20),
    'fifa.friendly': (id: 'intl-friendly', name: 'Mechi za Kirafiki', country: 'Kimataifa', sort: 21),
    'ksa.1': (id: 'spl', name: 'Saudi Pro League', country: 'Saudi Arabia', sort: 22),
    'eng.2': (id: 'championship', name: 'EFL Championship', country: 'Uingereza', sort: 23),
    'ned.1': (id: 'eredivisie', name: 'Eredivisie', country: 'Uholanzi', sort: 24),
    'ned.cup': (id: 'knvb', name: 'KNVB Beker', country: 'Uholanzi', sort: 25),
    'por.1': (id: 'primeira', name: 'Primeira Liga', country: 'Ureno', sort: 26),
    'por.taca.portugal': (id: 'taca-por', name: 'Taça de Portugal', country: 'Ureno', sort: 27),
    'tur.1': (id: 'superlig', name: 'Süper Lig', country: 'Uturuki', sort: 28),
    'usa.1': (id: 'mls', name: 'MLS', country: 'Marekani', sort: 29),
    'uefa.wchampions': (id: 'uwcl', name: "UEFA Women's Champions League", country: 'Ulaya', sort: 30),
  };

  static int leagueSort(String leagueId) {
    for (final entry in _knownLeagues.values) {
      if (entry.id == leagueId) return entry.sort;
    }
    return 50;
  }

  static String _localYmd(DateTime dt) {
    final l = dt.toLocal();
    final y = l.year.toString().padLeft(4, '0');
    final m = l.month.toString().padLeft(2, '0');
    final d = l.day.toString().padLeft(2, '0');
    return '$y-$m-$d';
  }

  static DateTime _parseYmd(String ymd) {
    final p = ymd.split('-').map(int.parse).toList();
    return DateTime(p[0], p[1], p[2]);
  }

  static String _compact(DateTime d) {
    final y = d.year.toString().padLeft(4, '0');
    final m = d.month.toString().padLeft(2, '0');
    final day = d.day.toString().padLeft(2, '0');
    return '$y$m$day';
  }

  Future<List<FixtureGroup>> _fetchRawEspnDay(String compactYmd, {bool force = false}) async {
    final hit = _rawDayCache[compactYmd];
    if (!force && hit != null && DateTime.now().difference(hit.at) < _cacheTtl) {
      return hit.groups;
    }
    final uri = Uri.parse(
      'https://site.api.espn.com/apis/v2/scoreboard/header?sport=soccer&dates=$compactYmd',
    );
    final res = await _client.get(uri, headers: const {'Accept': 'application/json'}).timeout(_timeout);
    if (res.statusCode < 200 || res.statusCode >= 300) return const [];
    final decoded = jsonDecode(utf8.decode(res.bodyBytes));
    final sports = decoded is Map ? decoded['sports'] : null;
    final leagues = (sports is List && sports.isNotEmpty && sports.first is Map)
        ? (sports.first as Map)['leagues']
        : null;
    if (leagues is! List) return const [];

    final groups = <FixtureGroup>[];
    for (final rawLeague in leagues) {
      if (rawLeague is! Map) continue;
      final slug = (rawLeague['slug'] ?? '').toString().trim().toLowerCase();
      final espnLeagueId = (rawLeague['id'] ?? '').toString().trim();
      final meta = _knownLeagues[slug];
      final leagueId = meta?.id ??
          'espn-${slug.replaceAll(RegExp(r'[^a-z0-9]+'), '-').replaceAll(RegExp(r'^-|-$'), '')}';
      final leagueName = meta?.name ??
          (rawLeague['name'] ?? rawLeague['shortName'] ?? slug).toString().trim();
      final leagueLogo = espnLeagueId.isNotEmpty
          ? 'https://a.espncdn.com/i/leaguelogos/soccer/500/$espnLeagueId.png'
          : null;
      final league = League(
        id: leagueId,
        name: leagueName,
        country: meta?.country,
        logoUrl: leagueLogo,
      );

      final events = rawLeague['events'];
      if (events is! List || events.isEmpty) continue;
      final fixtures = <Fixture>[];
      for (final rawEv in events) {
        if (rawEv is! Map) continue;
        final f = _parseEvent(rawEv, league);
        if (f != null) fixtures.add(f);
      }
      if (fixtures.isNotEmpty) {
        groups.add(FixtureGroup(league, fixtures));
      }
    }
    _rawDayCache[compactYmd] = (at: DateTime.now(), groups: groups);
    return groups;
  }

  Fixture? _parseEvent(Map rawEv, League league) {
    final comps = rawEv['competitors'];
    if (comps is! List || comps.length < 2) return null;
    Map? homeMap;
    Map? awayMap;
    for (final c in comps) {
      if (c is! Map) continue;
      final side = (c['homeAway'] ?? '').toString().toLowerCase();
      if (side == 'home') homeMap = c;
      if (side == 'away') awayMap = c;
    }
    homeMap ??= comps[0] as Map?;
    awayMap ??= comps[1] as Map?;
    if (homeMap == null || awayMap == null) return null;

    final dateStr = (rawEv['date'] ?? '').toString().trim();
    final kickoff = DateTime.tryParse(dateStr);
    if (kickoff == null) return null;

    final fullStatus = rawEv['fullStatus'];
    final typeMap = (fullStatus is Map && fullStatus['type'] is Map)
        ? fullStatus['type'] as Map
        : const {};
    final typeName = (typeMap['name'] ?? '').toString().toUpperCase();
    if (typeName.contains('POSTPONED') ||
        typeName.contains('CANCELED') ||
        typeName.contains('CANCELLED') ||
        typeName.contains('ABANDONED')) {
      return null;
    }

    final state = (rawEv['status'] ?? typeMap['state'] ?? 'pre').toString().toLowerCase();
    final status = switch (state) {
      'in' => 'live',
      'post' => 'finished',
      _ => 'scheduled',
    };

    String? minute;
    if (status == 'live') {
      final summary = (rawEv['summary'] ?? '').toString().trim();
      if (typeName.contains('HALFTIME') || summary.toUpperCase() == 'HT') {
        minute = 'HT';
      } else {
        final rawClock = (typeMap['shortDetail'] ?? rawEv['clock'] ?? summary).toString().trim();
        minute = (rawClock.isNotEmpty && rawClock.length <= 12) ? rawClock : 'LIVE';
      }
    } else if (status == 'finished') {
      final sd = (typeMap['shortDetail'] ?? '').toString().trim().toUpperCase();
      if (sd == 'AET' || sd == 'PEN' || sd == 'FT-P') minute = sd;
    }

    int? parseScore(dynamic v) => int.tryParse((v ?? '').toString().trim());
    final rawId = int.tryParse((rawEv['id'] ?? '').toString()) ?? kickoff.millisecondsSinceEpoch ~/ 1000;

    return Fixture(
      id: -rawId.abs(),
      leagueId: league.id,
      home: Team(
        (homeMap['displayName'] ?? homeMap['name'] ?? '').toString().trim(),
        homeMap['abbreviation']?.toString().trim(),
        homeMap['logo']?.toString().trim(),
      ),
      away: Team(
        (awayMap['displayName'] ?? awayMap['name'] ?? '').toString().trim(),
        awayMap['abbreviation']?.toString().trim(),
        awayMap['logo']?.toString().trim(),
      ),
      kickoffAt: kickoff.toUtc(),
      status: status,
      homeScore: status == 'scheduled' ? null : parseScore(homeMap['score']),
      awayScore: status == 'scheduled' ? null : parseScore(awayMap['score']),
      minute: minute,
      league: league,
    );
  }

  /// Fetches all fixtures that fall on local date [ymd] (`YYYY-MM-DD`), querying
  /// neighboring UTC/ESPN calendar days so matches around midnight EAT are never missed.
  Future<List<FixtureGroup>> fixturesForLocalDate(String ymd, {bool force = false}) async {
    final base = _parseYmd(ymd);
    final prev = base.subtract(const Duration(days: 1));
    final queries = [_compact(prev), _compact(base)];
    final fetched = await Future.wait(
      queries.map((q) => _fetchRawEspnDay(q, force: force).catchError((_) => const <FixtureGroup>[])),
    );

    final byId = <int, (League, Fixture)>{};
    for (final list in fetched) {
      for (final g in list) {
        for (final f in g.fixtures) {
          if (_localYmd(f.kickoffAt) == ymd) {
            byId[f.id] = (g.league, f);
          }
        }
      }
    }
    return groupAndSort(byId.values.toList());
  }

  /// Fetches all matches currently LIVE right now across all competitions.
  Future<List<FixtureGroup>> liveNow({bool force = false}) async {
    final now = DateTime.now();
    final queries = [
      _compact(now.subtract(const Duration(days: 1))),
      _compact(now),
    ];
    final fetched = await Future.wait(
      queries.map((q) => _fetchRawEspnDay(q, force: force).catchError((_) => const <FixtureGroup>[])),
    );
    final byId = <int, (League, Fixture)>{};
    for (final list in fetched) {
      for (final g in list) {
        for (final f in g.fixtures) {
          if (f.isLive) byId[f.id] = (g.league, f);
        }
      }
    }
    return groupAndSort(byId.values.toList());
  }

  /// Merges backend groups (which carry admin-linked `channelId`s and manual fixtures)
  /// with live ESPN groups, deduplicating by normalized team names + kickoff proximity.
  static List<FixtureGroup> mergeGroups(
    List<FixtureGroup> backendGroups,
    List<FixtureGroup> liveGroups,
  ) {
    final combined = <(League, Fixture)>[];
    final indexByKey = <String, int>{};

    String matchKey(Fixture f) {
      String norm(String s) => s.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]'), '');
      final day = _localYmd(f.kickoffAt);
      return '${norm(f.home.name)}|${norm(f.away.name)}|$day';
    }

    for (final g in backendGroups) {
      for (final f in g.fixtures) {
        final key = matchKey(f);
        indexByKey[key] = combined.length;
        combined.add((g.league, f));
      }
    }

    for (final g in liveGroups) {
      for (final f in g.fixtures) {
        final key = matchKey(f);
        final existingIdx = indexByKey[key];
        if (existingIdx != null) {
          // Keep backend fixture ID & admin-linked channelId, but take fresher live score/status/minute!
          final (bgLeague, bg) = combined[existingIdx];
          final useLiveState = f.isLive || (f.isFinished && bg.isScheduled);
          combined[existingIdx] = (
            bgLeague,
            Fixture(
              id: bg.id,
              leagueId: bg.leagueId,
              home: Team(
                bg.home.name,
                bg.home.short ?? f.home.short,
                (bg.home.logoUrl?.isNotEmpty == true) ? bg.home.logoUrl : f.home.logoUrl,
              ),
              away: Team(
                bg.away.name,
                bg.away.short ?? f.away.short,
                (bg.away.logoUrl?.isNotEmpty == true) ? bg.away.logoUrl : f.away.logoUrl,
              ),
              kickoffAt: bg.kickoffAt,
              channelId: bg.channelId,
              status: useLiveState ? f.status : bg.status,
              homeScore: useLiveState ? (f.homeScore ?? bg.homeScore) : (bg.homeScore ?? f.homeScore),
              awayScore: useLiveState ? (f.awayScore ?? bg.awayScore) : (bg.awayScore ?? f.awayScore),
              minute: useLiveState ? (f.minute ?? bg.minute) : bg.minute,
              league: bgLeague,
            ),
          );
        } else {
          indexByKey[key] = combined.length;
          combined.add((g.league, f));
        }
      }
    }

    return groupAndSort(combined);
  }

  /// Groups fixtures by league and sorts:
  /// - Leagues with currently LIVE matches first, then by priority sort order.
  /// - Inside each league: LIVE first, then UPCOMING (`scheduled`) by kickoff time, then FINISHED.
  static List<FixtureGroup> groupAndSort(List<(League, Fixture)> items) {
    final leagueById = <String, League>{};
    final listById = <String, List<Fixture>>{};
    for (final (league, fixture) in items) {
      leagueById.putIfAbsent(league.id, () => league);
      listById.putIfAbsent(league.id, () => []).add(fixture);
    }

    int statusRank(Fixture f) => f.isLive ? 0 : (f.isScheduled ? 1 : 2);

    final groups = <FixtureGroup>[];
    for (final entry in listById.entries) {
      final fixtures = entry.value
        ..sort((a, b) {
          final r = statusRank(a).compareTo(statusRank(b));
          if (r != 0) return r;
          return a.kickoffAt.compareTo(b.kickoffAt);
        });
      groups.add(FixtureGroup(leagueById[entry.key]!, fixtures));
    }

    groups.sort((a, b) {
      final aLive = a.fixtures.any((f) => f.isLive);
      final bLive = b.fixtures.any((f) => f.isLive);
      if (aLive != bLive) return aLive ? -1 : 1;
      final bySort = leagueSort(a.league.id).compareTo(leagueSort(b.league.id));
      if (bySort != 0) return bySort;
      return a.league.name.compareTo(b.league.name);
    });
    return groups;
  }
}
