import 'dart:math';

import 'package:flutter/foundation.dart' hide Category;
import 'package:shared_preferences/shared_preferences.dart';

import '../core/api.dart';
import '../core/live_fixtures_feed.dart';
import '../core/push_service.dart';
import '../models/models.dart';
import '../player/embed_api_resolver.dart';
import '../player/playback_http_headers.dart';

enum PlayerMode { internal, external }

/// Single source of truth for session, catalogue and subscription state.
class AppState extends ChangeNotifier {
  AppState(this.api);

  final Api api;
  final PushService push = PushService();
  final LiveFixturesFeed _liveFeed = LiveFixturesFeed();
  late SharedPreferences _prefs;
  String? _lastUploadedPushToken;

  // Session
  AppUser? user;
  Subscription? subscription;
  bool get isSubscribed => subscription?.isActive ?? false;

  // Catalogue
  RemoteConfig config = RemoteConfig(const {});
  bool _configLoaded = false;
  bool _cachedMagazineMode = false;
  bool get isMagazineMode => _configLoaded ? config.magazineMode : _cachedMagazineMode;
  List<BannerItem> banners = [];
  List<Channel> featured = [];
  List<Channel> channels = [];
  List<Category> categories = [];
  List<Plan> plans = [];
  List<Offer> activeOffers = [];
  final Set<int> _dismissedOfferIds = {};

  /// First active, unexpired, unclaimed offer with remaining slots.
  Offer? get currentOffer {
    for (final o in activeOffers) {
      if (o.isAvailable) return o;
    }
    return null;
  }

  bool isOfferPopupDismissed(int offerId) => _dismissedOfferIds.contains(offerId);

  void dismissOfferPopup(int offerId) {
    if (_dismissedOfferIds.add(offerId)) notifyListeners();
  }

  bool loading = true;
  String? error;

  // Preferences
  PlayerMode playerMode = PlayerMode.internal;
  /// In-app engine the user picked in Settings: auto | exo | webview | basic.
  String playerEngine = 'auto';
  QualityPref quality = QualityPref.auto;
  /// Player picture fit: contain | fit | fill (stretch) | cover (zoom). Remembered between channels.
  String videoFit = 'contain';

  // Navigation (bottom tabs) - lets any screen jump to a tab, e.g. paywall -> Malipo.
  final ValueNotifier<int> tab = ValueNotifier(0);
  String? pendingPlanId;
  void goToTab(int i) => tab.value = i;
  void goToPayments({String? planId}) {
    pendingPlanId = planId;
    tab.value = 4;
  }

  Channel? channelById(int? id) {
    if (id == null) return null;
    for (final c in channels) {
      if (c.id == id) return c;
    }
    return null;
  }

  Future<void> bootstrap() async {
    _prefs = await SharedPreferences.getInstance();
    playerMode = _prefs.getString('playerMode') == 'external' ? PlayerMode.external : PlayerMode.internal;
    quality = QualityPref.parse(_prefs.getString('quality'));
    playerEngine = PlayerEngines.parse(_prefs.getString('playerEngine'));
    videoFit = _prefs.getString('videoFit') ?? 'contain';
    _cachedMagazineMode = _prefs.getBool('lastMagazineMode') ?? false;
    api.token = _prefs.getString('token');
    await refreshAll();
    push.init(onTokenChanged: (t) => _uploadPushToken(t)).ignore();
  }

  /// Registers this phone's FCM token with the backend so admin push notifications reach it.
  Future<void> syncPushToken() async {
    final tok = push.token ?? await push.refreshToken();
    if (tok != null && tok.isNotEmpty) {
      await _uploadPushToken(tok);
    }
  }

  Future<void> _uploadPushToken(String token, {bool force = false}) async {
    if (api.token == null || token.isEmpty) return;
    if (!force && _lastUploadedPushToken == token) return;
    try {
      await api.post('/push/token', {'token': token});
      _lastUploadedPushToken = token;
    } catch (e) {
      if (kDebugMode) debugPrint('push token upload failed: $e');
    }
  }

  /// Reloads everything (used by splash, "Refresh App" and pull-to-refresh).
  Future<void> refreshAll() async {
    loading = true;
    error = null;
    notifyListeners();
    try {
      await _ensureSession();
      await Future.wait([loadHome(), loadMe(), _loadConfig(), _loadCategories(), _loadPlans(), loadOffers()]);
      if (push.token != null) {
        _uploadPushToken(push.token!).ignore();
      }
    } on ApiException catch (e) {
      error = e.message;
    } catch (e) {
      error = 'Hitilafu imetokea. Jaribu tena.';
      if (kDebugMode) debugPrint('refreshAll: $e');
    } finally {
      loading = false;
      notifyListeners();
    }
  }

  // ---------- First-time payment guide ----------

  /// New users (never subscribed, guide not seen yet) get the step-by-step payment guide
  /// the first time they open a locked channel.
  bool get isNewForPayGuide => !isSubscribed && subscription == null && !(_prefs.getBool('payGuideDone') ?? false);

  Future<void> markPayGuideDone() => _prefs.setBool('payGuideDone', true);

  /// Bumped to ask the payment screen to run the guide (after switching to that tab).
  final ValueNotifier<int> payGuideRequest = ValueNotifier(0);

  void startPayGuide() {
    goToPayments();
    payGuideRequest.value++;
  }

  /// This phone's ID (made on first launch). Users copy its short form for support.
  String get deviceId => _prefs.getString('deviceId') ?? '';

  Future<void> _ensureSession() async {
    if (api.token != null) return;
    var deviceId = _prefs.getString('deviceId');
    if (deviceId == null) {
      final r = Random.secure();
      deviceId = List.generate(32, (_) => r.nextInt(16).toRadixString(16)).join();
      await _prefs.setString('deviceId', deviceId);
    }
    final res = await api.post('/auth/device', {'deviceId': deviceId}) as Map<String, dynamic>;
    api.token = res['token'] as String;
    await _prefs.setString('token', api.token!);
  }

  Future<void> loadMe() async {
    try {
      final res = await api.get('/me') as Map<String, dynamic>;
      user = AppUser.fromJson(res['user'] as Map<String, dynamic>);
      final sub = res['subscription'];
      subscription = sub == null ? null : Subscription.fromJson(sub as Map<String, dynamic>);
      notifyListeners();
    } on ApiException catch (e) {
      if (e.status == 401) {
        // Token invalid (e.g. server DB reset) -> start a new session.
        api.token = null;
        _lastUploadedPushToken = null;
        await _prefs.remove('token');
        await _ensureSession();
        if (push.token != null) _uploadPushToken(push.token!, force: true).ignore();
        return loadMe();
      }
      rethrow;
    }
  }

  Future<void> loadHome() async {
    final res = await api.get('/home') as Map<String, dynamic>;
    banners = (res['banners'] as List).map((e) => BannerItem.fromJson(e as Map<String, dynamic>)).toList();
    featured = (res['featured'] as List).map((e) => Channel.fromJson(e as Map<String, dynamic>)).toList();
    channels = (res['channels'] as List).map((e) => Channel.fromJson(e as Map<String, dynamic>)).toList();
    notifyListeners();
  }

  Future<void> _loadConfig() async {
    config = RemoteConfig(Map<String, dynamic>.from(await api.get('/config') as Map));
    _configLoaded = true;
    _cachedMagazineMode = config.magazineMode;
    await _prefs.setBool('lastMagazineMode', _cachedMagazineMode);
  }

  Future<void> _loadCategories() async {
    categories = (await api.get('/categories') as List).map((e) => Category.fromJson(e as Map<String, dynamic>)).toList();
  }

  Future<void> _loadPlans() async {
    plans = (await api.get('/plans') as List).map((e) => Plan.fromJson(e as Map<String, dynamic>)).toList();
  }

  /// Fetches active, unclaimed offers for this user. Never throws so older servers stay safe.
  Future<void> loadOffers() async {
    try {
      final res = await api.get('/offers/active') as List;
      activeOffers = res
          .map((e) => Offer.fromJson(Map<String, dynamic>.from(e as Map)))
          .where((o) => o.isAvailable)
          .toList();
      final validIds = activeOffers.map((o) => o.id).toSet();
      _dismissedOfferIds.removeWhere((id) => !validIds.contains(id));
      notifyListeners();
    } catch (_) {
      // Keep last known offers or empty if server doesn't support /offers/active yet.
    }
  }

  /// Claims a free offer immediately and removes it so it never shows again to this user.
  Future<({String message, Subscription? subscription})> claimFreeOffer(int offerId) async {
    final res = await api.post('/offers/$offerId/claim', const {}) as Map<String, dynamic>;
    final sub = res['subscription'];
    if (sub is Map<String, dynamic>) {
      subscription = Subscription.fromJson(sub);
    }
    activeOffers.removeWhere((o) => o.id == offerId);
    _dismissedOfferIds.remove(offerId);
    notifyListeners();
    loadMe().catchError((_) {});
    return (
      message: (res['message'] as String?) ?? 'Hongera! Umepata ofa yako.',
      subscription: subscription,
    );
  }

  /// Starts Mobile Money payment for a discounted paid offer.
  Future<Payment> startOfferPayment(
    int offerId, {
    required String network,
    required String phone,
    required String name,
  }) async {
    final res = await api.post('/offers/$offerId/claim', {
      'network': network,
      'phone': phone,
      'name': name,
    }) as Map<String, dynamic>;
    final payment = res['payment'];
    if (payment is! Map) {
      throw ApiException(500, 'invalid_response', 'Imeshindwa kuanzisha malipo ya ofa.');
    }
    return Payment.fromJson(Map<String, dynamic>.from(payment));
  }

  /// Marks a paid offer as claimed once payment succeeds, so it never shows again to this user.
  Future<void> markOfferClaimed(int offerId) async {
    activeOffers.removeWhere((o) => o.id == offerId);
    _dismissedOfferIds.remove(offerId);
    notifyListeners();
    await Future.wait([
      loadMe().catchError((_) {}),
      loadOffers(),
    ]);
  }

  Future<List<Channel>> searchChannels({String? category, String? q}) async {
    final res = await api.get('/channels', query: {
      if (category != null) 'category': category,
      if (q != null && q.trim().isNotEmpty) 'q': q.trim(),
    }) as List;
    return res.map((e) => Channel.fromJson(e as Map<String, dynamic>)).toList();
  }

  // Stream answers, kept briefly so a tap can start loading before the player screen opens
  // and reopening a channel is instant. Failed requests are never kept.
  final Map<int, ({DateTime at, Future<(StreamInfo, PlayerSettings)> future})> _streamCache = {};
  static const _streamCacheFor = Duration(seconds: 45);

  /// The stream plus the player settings to use for it (fresh from the server, cached for 45 s).
  Future<(StreamInfo, PlayerSettings)> streamFor(int channelId) {
    final hit = _streamCache[channelId];
    if (hit != null && DateTime.now().difference(hit.at) < _streamCacheFor) return hit.future;
    final f = _fetchStream(channelId);
    _streamCache[channelId] = (at: DateTime.now(), future: f);
    f.catchError((Object _) {
      _streamCache.remove(channelId);
      return (StreamInfo(url: ''), const PlayerSettings());
    });
    return f;
  }

  /// Starts loading a channel's stream in the background (errors are handled when it's used).
  void prefetchStream(int channelId) => streamFor(channelId).ignore();

  /// Drops cached streams, e.g. after "Jaribu Tena" or expired tokens so the newest link/token is used.
  void forgetStream(int channelId) {
    _streamCache.remove(channelId);
    EmbedApiResolver.clearAllCache();
  }

  Future<(StreamInfo, PlayerSettings)> _fetchStream(int channelId) async {
    final res = await api.get('/channels/$channelId/stream') as Map<String, dynamic>;
    final player = res['player'] is Map ? PlayerSettings.fromJson(res['player']) : config.player;
    StreamInfo stream;
    if (res['stream'] is Map) {
      stream = StreamInfo.fromJson(Map<String, dynamic>.from(res['stream'] as Map));
    } else {
      // Older server: first link of the multi-link list.
      final old = (res['streams'] as List?) ?? const [];
      if (old.isEmpty) throw ApiException(503, 'no_stream', 'Kituo hiki hakipatikani kwa sasa');
      stream = StreamInfo(url: (old.first as Map)['url'].toString());
    }
    // Resolve PHP / embed gateway URLs into direct HLS/DASH + DRM when not forced to WebView.
    if (player.channelEngine != 'webview' && EmbedApiResolver.isGatewayUrl(stream.url)) {
      final resolved = await EmbedApiResolver.resolve(stream.url, extraHeaders: stream.headers);
      if (resolved != null) {
        final mergedHeaders = mergePlaybackHeaders(
          resolved.streamUrl,
          fromApi: {...resolved.headers, ...stream.headers},
          fallbackUserAgent: player.userAgent,
        );
        DrmInfo? drm = stream.drm;
        if (resolved.clearKey.isNotEmpty) {
          final keys = <({String kid, String key})>[];
          for (final pair in resolved.clearKey.split(RegExp(r'[\s,;|]+'))) {
            final parts = pair.trim().split(':');
            if (parts.length == 2 && parts[0].isNotEmpty && parts[1].isNotEmpty) {
              keys.add((kid: parts[0].trim(), key: parts[1].trim()));
            }
          }
          if (keys.isNotEmpty) drm = DrmInfo(type: 'clearkey', keys: keys);
        } else if (resolved.licenseUrl.isNotEmpty) {
          drm = DrmInfo(type: 'widevine', licenseUrl: resolved.licenseUrl);
        }
        stream = stream.copyWith(
          url: resolved.streamUrl,
          format: resolved.format,
          drm: drm,
          headers: mergedHeaders,
        );
      }
    }
    return (stream, player);
  }

  /// Re-reads app settings (payments, player) without reloading everything.
  Future<void> refreshConfig() async {
    try {
      await _loadConfig();
      notifyListeners();
    } catch (_) {/* keep the last settings */}
  }

  Future<Fixture?> liveMatch(int channelId) async {
    final res = await api.get('/channels/$channelId/live-match');
    return res == null ? null : Fixture.fromJson(res as Map<String, dynamic>);
  }

  static String _ymd(DateTime dt) {
    final l = dt.toLocal();
    return '${l.year.toString().padLeft(4, '0')}-${l.month.toString().padLeft(2, '0')}-${l.day.toString().padLeft(2, '0')}';
  }

  /// Continuous date strip (Yesterday, Today, Tomorrow, + next 5 days) with match/live counts.
  Future<(String today, List<FixtureDay> days)> fixtureDays() async {
    final now = DateTime.now();
    final localToday = _ymd(now);
    final window = <String>[
      for (var offset = -1; offset <= 6; offset++) _ymd(now.add(Duration(days: offset))),
    ];

    Map<String, dynamic>? backendRes;
    try {
      backendRes = await api.get(
        '/fixtures/days',
        query: {'count': '8', 'includeYesterday': '1'},
      ) as Map<String, dynamic>;
    } catch (_) {
      backendRes = null;
    }

    final backendByDate = <String, FixtureDay>{};
    if (backendRes != null && backendRes['days'] is List) {
      for (final e in backendRes['days'] as List) {
        if (e is Map && e['date'] != null) {
          final d = e['date'].toString();
          backendByDate[d] = FixtureDay(
            d,
            (e['matches'] as num?)?.toInt() ?? 0,
            live: (e['live'] as num?)?.toInt() ?? 0,
            upcoming: (e['upcoming'] as num?)?.toInt() ?? 0,
          );
        }
      }
    }

    final today = (backendRes?['today'] as String?) ?? localToday;
    final days = [
      for (final ymd in window) backendByDate[ymd] ?? FixtureDay(ymd, 0),
    ];
    return (today, days);
  }

  /// Fixtures for a specific local date (`YYYY-MM-DD`), merging MixMax backend
  /// (admin channels & manual fixtures) with real-time live ESPN scores & schedules.
  Future<List<FixtureGroup>> fixtures(String date, {bool forceLive = false}) async {
    Future<List<FixtureGroup>> fromBackend() async {
      try {
        final res = await api.get('/fixtures', query: {'date': date}) as Map<String, dynamic>;
        return (res['groups'] as List)
            .map((e) => FixtureGroup.fromJson(e as Map<String, dynamic>))
            .toList();
      } catch (_) {
        return const [];
      }
    }

    Future<List<FixtureGroup>> fromLiveFeed() async {
      try {
        return await _liveFeed.fixturesForLocalDate(date, force: forceLive);
      } catch (_) {
        return const [];
      }
    }

    final results = await Future.wait([fromBackend(), fromLiveFeed()]);
    return LiveFixturesFeed.mergeGroups(results[0], results[1]);
  }

  /// All currently live matches right now across all leagues.
  Future<List<FixtureGroup>> liveFixtures({bool force = false}) async {
    Future<List<FixtureGroup>> fromBackend() async {
      try {
        final res = await api.get('/fixtures/live') as Map<String, dynamic>;
        return (res['groups'] as List)
            .map((e) => FixtureGroup.fromJson(e as Map<String, dynamic>))
            .toList();
      } catch (_) {
        return const [];
      }
    }

    Future<List<FixtureGroup>> fromLiveFeed() async {
      try {
        return await _liveFeed.liveNow(force: force);
      } catch (_) {
        return const [];
      }
    }

    final results = await Future.wait([fromBackend(), fromLiveFeed()]);
    final merged = LiveFixturesFeed.mergeGroups(results[0], results[1]);
    return [
      for (final g in merged)
        if (g.fixtures.any((f) => f.isLive))
          FixtureGroup(g.league, g.fixtures.where((f) => f.isLive).toList()),
    ];
  }

  Future<(League, List<Fixture>)> leagueFixtures(String leagueId) async {
    final res = await api.get('/leagues/$leagueId/fixtures') as Map<String, dynamic>;
    return (
      League.fromJson(res['league'] as Map<String, dynamic>),
      (res['fixtures'] as List).map((e) => Fixture.fromJson(e as Map<String, dynamic>)).toList(),
    );
  }

  Future<Payment> startPayment({required String planId, required String network, required String phone, required String name}) async {
    final res = await api.post('/payments', {'planId': planId, 'network': network, 'phone': phone, 'name': name});
    return Payment.fromJson(res as Map<String, dynamic>);
  }

  Future<Payment> paymentStatus(String reference) async =>
      Payment.fromJson(await api.get('/payments/$reference') as Map<String, dynamic>);

  Future<List<Payment>> paymentHistory() async =>
      (await api.get('/payments') as List).map((e) => Payment.fromJson(e as Map<String, dynamic>)).toList();

  Future<void> updateProfile({String? name, String? phone}) async {
    final res = await api.patch('/me', {if (name != null) 'name': name, if (phone != null) 'phone': phone}) as Map<String, dynamic>;
    user = AppUser.fromJson(res['user'] as Map<String, dynamic>);
    notifyListeners();
  }

  Future<void> setPlayerMode(PlayerMode m) async {
    playerMode = m;
    await _prefs.setString('playerMode', m.name);
    notifyListeners();
  }

  /// Settings > Set Player: an in-app engine ('auto', 'exo', 'webview', 'basic') or 'external'.
  Future<void> setPlayerChoice(String choice) async {
    if (choice == 'external') {
      playerMode = PlayerMode.external;
    } else {
      playerMode = PlayerMode.internal;
      playerEngine = PlayerEngines.parse(choice);
      await _prefs.setString('playerEngine', playerEngine);
    }
    await _prefs.setString('playerMode', playerMode.name);
    notifyListeners();
  }

  String get playerChoiceLabel =>
      playerMode == PlayerMode.external ? 'Player ya nje (VLC, MX...)' : PlayerEngines.labels[playerEngine]!;

  Future<void> setVideoFit(String fit) => _prefs.setString('videoFit', videoFit = fit);

  Future<void> setQuality(QualityPref q) async {
    quality = q;
    await _prefs.setString('quality', q.name);
    notifyListeners();
  }
}
