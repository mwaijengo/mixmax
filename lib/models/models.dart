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
  /// Referer / Origin / User-Agent the stream server expects.
  final Map<String, String> headers;

  StreamInfo({required this.url, this.format = 'auto', this.drm, this.headers = const {}});

  bool get isDash => format == 'dash' || (format == 'auto' && url.toLowerCase().contains('.mpd'));
  bool get isHls => format == 'hls' || (format == 'auto' && url.toLowerCase().contains('.m3u8'));

  /// Only a plain link (no DRM, no special headers) can be handed to an outside player.
  bool get externalFriendly => drm == null && headers.keys.every((k) => k == 'User-Agent');

  factory StreamInfo.fromJson(Map<String, dynamic> j) => StreamInfo(
        url: j['url'].toString(),
        format: (j['format'] ?? 'auto').toString(),
        drm: j['drm'] is Map ? DrmInfo.fromJson(Map<String, dynamic>.from(j['drm'] as Map)) : null,
        headers: {
          for (final e in ((j['headers'] as Map?) ?? const {}).entries)
            if (e.value != null && e.value.toString().isNotEmpty) e.key.toString(): e.value.toString(),
        },
      );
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
  FixtureDay(this.date, this.matches);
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
}
