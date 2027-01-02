import 'dart:convert';

import '../player/cdn_token_headers.dart';
import '../player/playback_http_headers.dart';

DateTime? _date(dynamic v) => v == null ? null : DateTime.tryParse(v.toString());

class Channel {
  final int id;
  final String slug;
  final String name;
  /// How the card thumbnail is drawn: text (wordmark), url (image), or emoji.
  final String thumbStyle;
  final String? logoUrl;
  final String? category;
  final bool isFeatured;
  final bool isFree;
  final bool isLive;
  /// Protected stream: plays only in the MixMax player.
  final bool hasDrm;

  Channel({
    required this.id,
    required this.slug,
    required this.name,
    this.thumbStyle = 'text',
    this.logoUrl,
    this.category,
    this.isFeatured = false,
    this.isFree = false,
    this.isLive = true,
    this.hasDrm = false,
  });

  bool get useEmoji => thumbStyle == 'emoji' && logoUrl != null && logoUrl!.trim().isNotEmpty;
  bool get useImage => thumbStyle == 'url' && logoUrl != null && logoUrl!.trim().isNotEmpty;

  factory Channel.fromJson(Map<String, dynamic> j) {
    final style = (j['thumbStyle'] as String?)?.toLowerCase();
    final logo = j['logoUrl'] as String?;
    return Channel(
      id: j['id'] as int,
      slug: j['slug'] as String,
      name: j['name'] as String,
      thumbStyle: (style == 'url' || style == 'emoji' || style == 'text')
          ? style!
          : (logo != null && logo.isNotEmpty ? 'url' : 'text'),
      logoUrl: logo,
      category: j['category'] as String?,
      isFeatured: j['isFeatured'] == true,
      isFree: j['isFree'] == true,
      isLive: j['isLive'] != false,
      hasDrm: j['hasDrm'] == true,
    );
  }
}

/// The one link for a channel. HD/SD are variants inside it, picked by the player.
class StreamInfo {
  final String url;
  /// auto | hls | dash | other
  final String format;
  final DrmInfo? drm;
  /// Referer / Origin / User-Agent / extra headers the stream server expects.
  final Map<String, String> headers;

  StreamInfo({required String url, this.format = 'auto', this.drm, Map<String, String> headers = const {}})
      : url = parseInlineHeaders(url).url,
        headers = {
          ...parseInlineHeaders(url).inlineHeaders,
          for (final e in headers.entries)
            if (e.key.trim().isNotEmpty && e.value.trim().isNotEmpty)
              canonicalHeaderName(e.key.trim()): e.value.trim(),
        };

  StreamInfo copyWith({
    String? url,
    String? format,
    DrmInfo? drm,
    Map<String, String>? headers,
  }) =>
      StreamInfo(
        url: url ?? this.url,
        format: format ?? this.format,
        drm: drm ?? this.drm,
        headers: headers ?? this.headers,
      );

  bool get isDash => format == 'dash' || (format == 'auto' && url.toLowerCase().contains('.mpd'));

  /// YouTube video id when the link is a YouTube page (watch, youtu.be, live, shorts, embed), else null.
  String? get youTubeId => extractYouTubeVideoId(url);

  bool get isYouTube => youTubeId != null;
  bool get isHls => format == 'hls' || (format == 'auto' && url.toLowerCase().contains('.m3u8'));
  bool get isDirectMedia =>
      !isYouTube &&
      (format == 'hls' ||
          format == 'dash' ||
          isDirectMediaUrl(url) ||
          CdnTokenHeaders.isTokenizedCdnUrl(url));
  bool get isGateway =>
      !isYouTube &&
      format != 'hls' &&
      format != 'dash' &&
      (isGatewayPlaybackUrl(url) || isPublicEmbedService(url));

  /// Only a plain link (no DRM, no gateway page, no special headers) can be handed to an outside player.
  bool get externalFriendly =>
      drm == null && !isGateway && headers.keys.every((k) => k.toLowerCase() == 'user-agent');

  factory StreamInfo.fromJson(Map<String, dynamic> j) {
    var drm = j['drm'] is Map ? DrmInfo.fromJson(Map<String, dynamic>.from(j['drm'] as Map)) : null;
    final headers = <String, String>{
      for (final e in ((j['headers'] as Map?) ?? const {}).entries)
        if (e.value != null && e.value.toString().isNotEmpty) e.key.toString(): e.value.toString(),
    };
    // Fallback if backend stores custom headers JSON inside drm.licenseUrl (matches JamboPlus).
    final lic = drm?.licenseUrl?.trim() ?? '';
    if (lic.startsWith('{')) {
      try {
        final decoded = jsonDecode(lic);
        if (decoded is Map) {
          final ref = (decoded['ref'] ?? decoded['referer'])?.toString().trim() ?? '';
          final orig = (decoded['orig'] ?? decoded['origin'])?.toString().trim() ?? '';
          final ua = (decoded['ua'] ?? decoded['userAgent'])?.toString().trim() ?? '';
          if (ref.isNotEmpty) headers.putIfAbsent('Referer', () => ref);
          if (orig.isNotEmpty) headers.putIfAbsent('Origin', () => orig);
          if (ua.isNotEmpty) headers.putIfAbsent('User-Agent', () => ua);
          drm = drm!.keys.isNotEmpty ? DrmInfo(type: drm.type, keys: drm.keys) : null;
        }
      } catch (_) {}
    }
    return StreamInfo(
      url: j['url'].toString(),
      format: (j['format'] ?? 'auto').toString(),
      drm: drm,
      headers: headers,
    );
  }
}

class DrmInfo {
  /// clearkey | widevine
  final String type;
  final String? licenseUrl;
  /// ClearKey pairs as hex.
  final List<({String kid, String key})> keys;
  DrmInfo({required this.type, this.licenseUrl, this.keys = const []});

  factory DrmInfo.fromJson(Map<String, dynamic> j) => DrmInfo(
        type: j['type'].toString(),
        licenseUrl: j['licenseUrl'] as String?,
        keys: [
          for (final k in (j['keys'] as List? ?? const []))
            if (k is Map) (kid: k['kid'].toString(), key: k['key'].toString()),
        ],
      );
}

/// The user's default picture quality. The player picks the matching variant of the stream.
enum QualityPref {
  auto('Auto', 'Inabadilika kulingana na mtandao wako'),
  high('Juu (HD)', 'Picha bora zaidi, hutumia data nyingi'),
  medium('Wastani', 'Karibu 480p, uwiano wa picha na data'),
  low('Chini', 'Okoa data, picha ndogo');

  const QualityPref(this.label, this.hint);
  final String label;
  final String hint;

  static QualityPref parse(String? v) => switch (v?.toLowerCase()) {
        'high' || 'hd' => QualityPref.high,
        'medium' => QualityPref.medium,
        'low' || 'sd' => QualityPref.low,
        _ => QualityPref.auto,
      };
}

class Category {
  final String id;
  final String name;
  Category(this.id, this.name);
  factory Category.fromJson(Map<String, dynamic> j) => Category(j['id'].toString(), j['name'].toString());
}

class BannerItem {
  final int id;
  final String title;
  final String? subtitle;
  final String? imageUrl;
  final String ctaLabel;
  final int? channelId;
  BannerItem({required this.id, required this.title, this.subtitle, this.imageUrl, required this.ctaLabel, this.channelId});
  factory BannerItem.fromJson(Map<String, dynamic> j) => BannerItem(
        id: j['id'] as int,
        title: j['title'] as String,
        subtitle: j['subtitle'] as String?,
        imageUrl: j['imageUrl'] as String?,
        ctaLabel: (j['ctaLabel'] as String?) ?? 'Tazama Sasa',
        channelId: j['channelId'] as int?,
      );
}

class League {
  final String id;
  final String name;
  final String? country;
  final String? logoUrl;
  League({required this.id, required this.name, this.country, this.logoUrl});
  factory League.fromJson(Map<String, dynamic> j) =>
      League(id: j['id'] as String, name: j['name'] as String, country: j['country'] as String?, logoUrl: j['logoUrl'] as String?);
}

class Team {
  final String name;
  final String? short;
  final String? logoUrl;
  Team(this.name, this.short, this.logoUrl);
  factory Team.fromJson(Map<String, dynamic> j) => Team(j['name'] as String, j['short'] as String?, j['logoUrl'] as String?);
  String get code => (short != null && short!.isNotEmpty) ? short! : name.substring(0, name.length < 3 ? name.length : 3).toUpperCase();
}

class Fixture {
  final int id;
  final String leagueId;
  final Team home;
  final Team away;
  final DateTime kickoffAt;
  final int? channelId;
  final String status; // scheduled | live | finished
  final int? homeScore;
  final int? awayScore;
  final String? minute;
  final League? league;

  Fixture({
    required this.id,
    required this.leagueId,
    required this.home,
    required this.away,
    required this.kickoffAt,
    this.channelId,
    required this.status,
    this.homeScore,
    this.awayScore,
    this.minute,
    this.league,
  });

  bool get isLive => status == 'live';
  bool get isScheduled => status == 'scheduled';
  bool get isFinished => status == 'finished';

  factory Fixture.fromJson(Map<String, dynamic> j) => Fixture(
        id: j['id'] as int,
        leagueId: j['leagueId'] as String,
        home: Team.fromJson(j['home'] as Map<String, dynamic>),
        away: Team.fromJson(j['away'] as Map<String, dynamic>),
        kickoffAt: DateTime.parse(j['kickoffAt'] as String),
        channelId: j['channelId'] as int?,
        status: (j['status'] as String?) ?? 'scheduled',
        homeScore: j['homeScore'] as int?,
        awayScore: j['awayScore'] as int?,
        minute: j['minute'] as String?,
        league: j['league'] is Map ? League.fromJson(j['league'] as Map<String, dynamic>) : null,
      );
}

class FixtureGroup {
  final League league;
  final List<Fixture> fixtures;
  FixtureGroup(this.league, this.fixtures);
  factory FixtureGroup.fromJson(Map<String, dynamic> j) => FixtureGroup(
        League.fromJson(j['league'] as Map<String, dynamic>),
        (j['fixtures'] as List).map((e) => Fixture.fromJson(e as Map<String, dynamic>)).toList(),
      );
}

class FixtureDay {
  final String date; // YYYY-MM-DD
  final int matches;
  final int live;
  final int upcoming;
  FixtureDay(this.date, this.matches, {this.live = 0, this.upcoming = 0});
}

class Plan {
  final String id;
  final String name;
  final int price;
  final int durationDays;
  final bool isPopular;
  Plan({required this.id, required this.name, required this.price, required this.durationDays, this.isPopular = false});
  factory Plan.fromJson(Map<String, dynamic> j) => Plan(
        id: j['id'] as String,
        name: j['name'] as String,
        price: j['price'] as int,
        durationDays: j['durationDays'] as int,
        isPopular: j['isPopular'] == true,
      );
}

class Subscription {
  final String planId;
  final String planName;
  final int price;
  final DateTime startsAt;
  final DateTime expiresAt;
  final int daysLeft;
  Subscription({required this.planId, required this.planName, required this.price, required this.startsAt, required this.expiresAt, required this.daysLeft});
  factory Subscription.fromJson(Map<String, dynamic> j) => Subscription(
        planId: j['planId'] as String,
        planName: j['planName'] as String,
        price: j['price'] as int,
        startsAt: _date(j['startsAt'])!,
        expiresAt: _date(j['expiresAt'])!,
        daysLeft: (j['daysLeft'] as int?) ?? 0,
      );
  bool get isActive => expiresAt.isAfter(DateTime.now());
}

class AppUser {
  final int id;
  final String? name;
  final String? phone;
  AppUser({required this.id, this.name, this.phone});
  factory AppUser.fromJson(Map<String, dynamic> j) => AppUser(id: j['id'] as int, name: j['name'] as String?, phone: j['phone'] as String?);

  /// 255754123456 -> 0754123456 for display/editing.
  String get localPhone {
    final p = phone ?? '';
    return p.startsWith('255') && p.length == 12 ? '0${p.substring(3)}' : p;
  }
}

class Payment {
  final String reference;
  final String planId;
  final int amount;
  final String network;
  final String phone;
  final String status; // pending | success | failed
  final String? message;
  final DateTime? createdAt;
  Payment({required this.reference, required this.planId, required this.amount, required this.network, required this.phone, required this.status, this.message, this.createdAt});
  factory Payment.fromJson(Map<String, dynamic> j) => Payment(
        reference: j['reference'] as String,
        planId: j['planId'] as String,
        amount: j['amount'] as int,
        network: j['network'] as String,
        phone: j['phone'] as String,
        status: j['status'] as String,
        message: j['message'] as String?,
        // SQLite datetime('now') is UTC without a zone marker.
        createdAt: j['createdAt'] == null ? null : DateTime.tryParse('${j['createdAt'].toString().replaceFirst(' ', 'T')}Z'),
      );
  bool get isPending => status == 'pending';
  bool get isSuccess => status == 'success';
}

/// Time-limited promotional offer created by admin (free or discounted viewing time).
class Offer {
  final int id;
  final String name;
  final String description;
  final int durationValue;
  /// hours | days | weeks | months
  final String durationUnit;
  final bool isFree;
  final int price;
  final int? originalPrice;
  final int maxClaims;
  final int claimedCount;
  final int remaining;
  final DateTime expiresAt;
  final bool isActive;

  Offer({
    required this.id,
    required this.name,
    this.description = '',
    required this.durationValue,
    required this.durationUnit,
    required this.isFree,
    required this.price,
    this.originalPrice,
    required this.maxClaims,
    required this.claimedCount,
    required this.remaining,
    required this.expiresAt,
    this.isActive = true,
  });

  bool get isExpired => !expiresAt.isAfter(DateTime.now());
  bool get isAvailable => isActive && !isExpired && remaining > 0;

  Duration get timeLeft {
    final d = expiresAt.difference(DateTime.now());
    return d.isNegative ? Duration.zero : d;
  }

  double get remainingFraction => maxClaims <= 0 ? 0.0 : (remaining / maxClaims).clamp(0.0, 1.0);

  int? get discountPercent {
    if (isFree || originalPrice == null || originalPrice! <= price || price <= 0) return null;
    return (((originalPrice! - price) / originalPrice!) * 100).round().clamp(1, 99);
  }

  String get durationLabel {
    return switch (durationUnit) {
      'hours' => durationValue == 1 ? 'Saa 1' : 'Masaa $durationValue',
      'days' => 'Siku $durationValue',
      'weeks' => 'Wiki $durationValue',
      'months' => durationValue == 1 ? 'Mwezi 1' : 'Miezi $durationValue',
      _ => '$durationValue $durationUnit',
    };
  }

  factory Offer.fromJson(Map<String, dynamic> j) {
    final maxC = _int(j['maxClaims'], 0);
    final claimedC = _int(j['claimedCount'], 0);
    final rem = j['remaining'] != null ? _int(j['remaining'], 0) : (maxC - claimedC).clamp(0, maxC);
    return Offer(
      id: _int(j['id'], 0),
      name: _str(j['name'], 'Ofa Maalum'),
      description: _str(j['description'], ''),
      durationValue: _int(j['durationValue'], 1),
      durationUnit: _str(j['durationUnit'], 'days'),
      isFree: j['isFree'] == true,
      price: _int(j['price'], 0),
      originalPrice: j['originalPrice'] == null ? null : _int(j['originalPrice'], 0),
      maxClaims: maxC,
      claimedCount: claimedC,
      remaining: rem,
      expiresAt: _date(j['expiresAt']) ?? DateTime.now(),
      isActive: j['isActive'] != false,
    );
  }
}

/// Remote app config (support contacts, versions, texts).
class RemoteConfig {
  final Map<String, dynamic> raw;
  RemoteConfig(this.raw);
  String s(String key, [String fallback = '']) => raw[key]?.toString() ?? fallback;

  String get whatsapp => s('whatsappNumber');
  String get supportPhone => s('supportPhone');
  String get supportSms => s('supportSms', supportPhone);
  String get latestVersion => s('latestVersion', '0.0.0');
  String get minVersion => s('minVersion', '0.0.0');
  String get updateUrl => s('updateUrl');
  String get updateNotes => s('updateNotes');
  String get moreChannelsTitle => s('moreChannelsTitle', 'Zaidi ya Vituo 100+');
  String get moreChannelsSubtitle => s('moreChannelsSubtitle', 'Burudani zaidi, katika MixMax');
  String get aboutText => s('aboutText');
  String get termsUrl => s('termsUrl');
  String get privacyUrl => s('privacyUrl');

  /// When true (toggled from admin), the app displays the Wallpapers Magazine UI instead of Channels UI.
  bool get magazineMode {
    final ui = raw['ui'];
    if (ui is Map && ui['magazineMode'] != null) {
      return ui['magazineMode'] == true;
    }
    return raw['magazineMode'] == true;
  }

  PlayerSettings get player => PlayerSettings.fromJson(raw['player']);
  AboutInfo get about => AboutInfo.fromConfig(this);
  PaymentSettings get payments => PaymentSettings.fromJson(raw['payments']);
}

int _int(dynamic v, int d) => v is num ? v.toInt() : int.tryParse('$v') ?? d;
bool _bool(dynamic v, bool d) => v is bool ? v : d;
String _str(dynamic v, String d) => v is String ? v : d;

/// Player behaviour set from the admin (server). The defaults here are only used
/// when the server can't be reached; they match the server's own defaults.
/// The in-app player engines and the order to try them in.
class PlayerEngines {
  static const all = ['exo', 'webview', 'basic'];
  static const labels = {
    'auto': 'Auto (Inapendekezwa)',
    'exo': 'ExoPlayer',
    'webview': 'Web Player',
    'basic': 'Player Rahisi',
  };
  static String parse(Object? v) => all.contains(v) ? v as String : 'auto';

  /// Engines to try, best first. Fixed cases: YouTube plays in YouTube's embed player,
  /// unresolved HTML/PHP gateway pages play in WebView, Widevine plays in ExoPlayer, and
  /// ClearKey tries ExoPlayer first with WebView Shaka fallback. Otherwise: admin channel
  /// choice > user choice > admin default > best order for link type.
  static List<String> orderFor(StreamInfo s, PlayerSettings st, String userPick) {
    if (s.isYouTube) return const ['youtube'];
    if (s.isGateway) return const ['webview'];
    if (s.drm != null) {
      if (s.drm!.type == 'clearkey' && s.drm!.keys.isNotEmpty && st.fallbackEngine) {
        return const ['exo', 'webview'];
      }
      return const ['exo'];
    }
    final byType = s.isDash
        ? const ['exo', 'webview', 'basic']
        : s.isHls
            ? const ['exo', 'webview', 'basic']
            : const ['exo', 'basic', 'webview']; // MP4 / plain files / unknown
    final out = <String>[];
    for (final e in [st.channelEngine, userPick, st.engine, ...byType]) {
      if (e != null && all.contains(e) && !out.contains(e)) out.add(e);
    }
    return st.fallbackEngine ? out : out.take(1).toList();
  }
}

class PlayerSettings {
  final String engine; // auto | exo | webview | basic (admin default for all channels)
  /// Engine the admin forced for this one channel (sent with its stream), or null.
  final String? channelEngine;
  final bool fallbackEngine;
  final String userAgent;
  final int retries;
  final int retryDelaySeconds;
  final int startTimeoutSeconds;
  final bool liveStream;
  final int minBufferMs, maxBufferMs, bufferForPlaybackMs, bufferForPlaybackAfterRebufferMs;
  final int mediumMaxHeight;
  final bool allowExternal;
  final String errorMessage;
  final String notice;

  const PlayerSettings({
    this.engine = 'auto',
    this.channelEngine,
    this.fallbackEngine = true,
    this.userAgent = playbackChromeUserAgent,
    this.retries = 3,
    this.retryDelaySeconds = 2,
    this.startTimeoutSeconds = 15,
    this.liveStream = true,
    this.minBufferMs = 15000,
    this.maxBufferMs = 30000,
    this.bufferForPlaybackMs = 1500,
    this.bufferForPlaybackAfterRebufferMs = 2500,
    this.mediumMaxHeight = 540,
    this.allowExternal = true,
    this.errorMessage = 'Kituo hakipatikani kwa sasa. Jaribu tena baadaye.',
    this.notice = '',
  });

  factory PlayerSettings.fromJson(dynamic raw) {
    final j = raw is Map ? raw : const {};
    const d = PlayerSettings();
    final rawUa = _str(j['userAgent'], d.userAgent).trim();
    final effectiveUa = isLegacyDefaultUserAgent(rawUa) ? playbackChromeUserAgent : rawUa;
    return PlayerSettings(
      engine: PlayerEngines.parse(j['defaultEngine'] ?? j['engine']),
      channelEngine: PlayerEngines.all.contains(j['channelEngine']) ? j['channelEngine'] as String : null,
      fallbackEngine: _bool(j['fallbackEngine'], d.fallbackEngine),
      userAgent: effectiveUa,
      retries: _int(j['retries'], d.retries),
      retryDelaySeconds: _int(j['retryDelaySeconds'], d.retryDelaySeconds),
      startTimeoutSeconds: _int(j['startTimeoutSeconds'], d.startTimeoutSeconds),
      liveStream: _bool(j['liveStream'], d.liveStream),
      minBufferMs: _int(j['minBufferMs'], d.minBufferMs),
      maxBufferMs: _int(j['maxBufferMs'], d.maxBufferMs),
      bufferForPlaybackMs: _int(j['bufferForPlaybackMs'], d.bufferForPlaybackMs),
      bufferForPlaybackAfterRebufferMs: _int(j['bufferForPlaybackAfterRebufferMs'], d.bufferForPlaybackAfterRebufferMs),
      mediumMaxHeight: _int(j['mediumMaxHeight'], d.mediumMaxHeight),
      allowExternal: _bool(j['allowExternal'], d.allowExternal),
      errorMessage: _str(j['errorMessage'], '').trim().isEmpty ? d.errorMessage : j['errorMessage'] as String,
      notice: _str(j['notice'], ''),
    );
  }
}

class PayNetwork {
  final String id;
  final String name;
  final List<String> prefixes;
  const PayNetwork(this.id, this.name, this.prefixes);
}

/// Payment screen behaviour set from the admin (server).
class PaymentSettings {
  final bool enabled;
  final String disabledMessage;
  final List<PayNetwork> networks; // enabled ones only, in display order
  final int pollSeconds;
  final int waitSeconds;
  final String waitMessage;
  final String successMessage;
  final String pendingMessage;
  final String secureNote;
  final String notice;

  const PaymentSettings({
    this.enabled = true,
    this.disabledMessage = 'Malipo yamesimamishwa kwa muda. Jaribu tena baadaye.',
    this.networks = const [
      PayNetwork('mpesa', 'M-Pesa', ['074', '075', '076', '079']),
      PayNetwork('airtel', 'Airtel Money', ['068', '069', '078']),
      PayNetwork('tigo', 'Mixx by Yas', ['065', '067', '071', '077']),
      PayNetwork('halopesa', 'HaloPesa', ['061', '062']),
    ],
    this.pollSeconds = 3,
    this.waitSeconds = 180,
    this.waitMessage = 'Tumetuma ombi la Tsh {amount} kwenda {network} ({phone}).\n\nWeka PIN yako kwenye simu kukamilisha malipo.',
    this.successMessage = 'Hongera! Kifurushi chako kimewashwa.',
    this.pendingMessage = 'Bado tunasubiri uthibitisho. Kifurushi kitawashwa malipo yakikamilika.',
    this.secureNote = 'Malipo yako ni salama na ya uhakika',
    this.notice = '',
  });

  factory PaymentSettings.fromJson(dynamic raw) {
    final j = raw is Map ? raw : const {};
    const d = PaymentSettings();
    String txt(String k, String def) => _str(j[k], '').trim().isEmpty ? def : j[k] as String;
    final nets = <PayNetwork>[
      for (final n in (j['networks'] is List ? j['networks'] as List : const []))
        if (n is Map && n['enabled'] != false && n['id'] != null)
          PayNetwork(
            n['id'].toString().trim().toLowerCase(),
            (n['name'] ?? n['id']).toString().trim(),
            _parsePrefixes(n['prefixes']),
          ),
    ];
    return PaymentSettings(
      enabled: _bool(j['enabled'], true),
      disabledMessage: txt('disabledMessage', d.disabledMessage),
      networks: nets.isEmpty ? d.networks : nets,
      pollSeconds: _int(j['pollSeconds'], d.pollSeconds).clamp(1, 30),
      waitSeconds: _int(j['waitSeconds'], d.waitSeconds).clamp(30, 900),
      waitMessage: txt('waitMessage', d.waitMessage),
      successMessage: txt('successMessage', d.successMessage),
      pendingMessage: txt('pendingMessage', d.pendingMessage),
      secureNote: txt('secureNote', d.secureNote),
      notice: _str(j['notice'], ''),
    );
  }

  static List<String> _parsePrefixes(dynamic raw) {
    final items = raw is List ? raw : raw?.toString().split(RegExp(r'[\s,;|]+')) ?? const [];
    final out = <String>[];
    for (final item in items) {
      var p = item.toString().replaceAll(RegExp(r'\D'), '');
      if (p.isEmpty) continue;
      if (p.startsWith('00255')) {
        p = '0${p.substring(5)}';
      } else if (p.startsWith('2550') && p.length >= 6) {
        p = p.substring(3);
      } else if (p.startsWith('255') && p.length >= 5) {
        p = '0${p.substring(3)}';
      } else if (!p.startsWith('0') && (p.length == 2 || p.length == 3)) {
        p = '0$p';
      }
      if (RegExp(r'^0\d{2,3}$').hasMatch(p) && !out.contains(p)) out.add(p);
    }
    return out;
  }

  /// Normalises partial or full Tanzanian phone input into local 0XXXXXXXXX form.
  String normalizeLocalPhone(String phone) {
    var p = phone.replaceAll(RegExp(r'\D'), '');
    if (p.isEmpty) return '';
    if (p.startsWith('00255')) {
      p = '0${p.substring(5)}';
    } else if (p.startsWith('2550')) {
      p = p.substring(3);
    } else if (p.startsWith('255')) {
      p = '0${p.substring(3)}';
    } else if (!p.startsWith('0')) {
      if (p.startsWith('6') || p.startsWith('7')) {
        p = '0$p';
      } else if (p.length >= 2) {
        final withZero = '0$p';
        final matchesPrefix = networks.any((n) => n.prefixes.any((pre) => pre.isNotEmpty && withZero.startsWith(pre)));
        if (matchesPrefix) p = withZero;
      }
    }
    return p;
  }

  /// Returns true when the phone is a valid 10-digit Tanzanian mobile number
  /// (standard 06/07 or matching any admin-configured network prefix).
  bool isValidPhone(String phone) {
    final local = normalizeLocalPhone(phone);
    if (!RegExp(r'^0\d{9}$').hasMatch(local)) return false;
    if (local.startsWith('06') || local.startsWith('07')) return true;
    return networks.any((n) => n.prefixes.any((pre) => pre.isNotEmpty && local.startsWith(pre)));
  }

  /// Picks the network with the longest matching prefix (supports both 3-digit and 4-digit prefixes).
  String? networkFor(String phone) {
    final local = normalizeLocalPhone(phone);
    if (local.length < 3) return null;
    String? bestId;
    var bestLen = 0;
    for (final n in networks) {
      for (final pre in n.prefixes) {
        if (pre.isNotEmpty && local.startsWith(pre) && pre.length > bestLen) {
          bestLen = pre.length;
          bestId = n.id;
        }
      }
    }
    return bestId;
  }

  String nameOf(String id) => networks.where((n) => n.id == id).map((n) => n.name).firstOrNull ?? id;
}


/// "Kuhusu MixMax" page content, written by the admin (About page).
class AboutInfo {
  final String tagline;
  final String intro;
  final List<({String title, String body})> sections;
  final List<({String label, String url, String icon})> links;
  final String footer;
  const AboutInfo({this.tagline = 'Burudani Isiyoisha', this.intro = '', this.sections = const [], this.links = const [], this.footer = ''});

  /// From /config "about"; servers from before the About page send only aboutText / termsUrl / privacyUrl.
  factory AboutInfo.fromConfig(RemoteConfig c) {
    final j = c.raw['about'];
    if (j is! Map) {
      return AboutInfo(intro: c.aboutText, links: [
        if (c.termsUrl.isNotEmpty) (label: 'Vigezo na Masharti', url: c.termsUrl, icon: 'document'),
        if (c.privacyUrl.isNotEmpty) (label: 'Sera ya Faragha', url: c.privacyUrl, icon: 'privacy'),
      ]);
    }
    return AboutInfo(
      tagline: _str(j['tagline'], 'Burudani Isiyoisha'),
      intro: _str(j['intro'], ''),
      sections: [
        for (final x in (j['sections'] is List ? j['sections'] as List : const []))
          if (x is Map) (title: _str(x['title'], ''), body: _str(x['body'], '')),
      ],
      links: [
        for (final x in (j['links'] is List ? j['links'] as List : const []))
          if (x is Map && _str(x['url'], '').isNotEmpty) (label: _str(x['label'], ''), url: _str(x['url'], ''), icon: _str(x['icon'], 'link')),
      ],
      footer: _str(j['footer'], ''),
    );
  }
}
