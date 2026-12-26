import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart';

/// A single high-resolution wallpaper item in the Wallpapers Magazine.
class WallpaperItem {
  const WallpaperItem({
    required this.id,
    required this.thumbUrl,
    required this.fullUrl,
    required this.title,
    required this.category,
    required this.resolution,
    this.width = 1080,
    this.height = 1920,
    this.colors = const [],
    this.views = 0,
    this.favorites = 0,
    this.author = 'Editorial',
  });

  final String id;
  final String thumbUrl;
  final String fullUrl;
  final String title;
  final String category;
  final String resolution;
  final int width;
  final int height;
  final List<String> colors;
  final int views;
  final int favorites;
  final String author;

  /// Human-friendly sharpness badge (4K, 2K, HD).
  String get qualityBadge {
    final maxSide = max(width, height);
    if (maxSide >= 3200) return '4K';
    if (maxSide >= 2200) return '2K';
    return 'HD';
  }

  /// Primary accent parsed from the wallpaper's extracted color palette.
  Color get accentColor {
    if (colors.isNotEmpty) {
      final parsed = _parseHexColor(colors.first);
      if (parsed != null) return parsed;
    }
    return const Color(0xFF23232B);
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'thumbUrl': thumbUrl,
        'fullUrl': fullUrl,
        'title': title,
        'category': category,
        'resolution': resolution,
        'width': width,
        'height': height,
        'colors': colors,
        'views': views,
        'favorites': favorites,
        'author': author,
      };

  factory WallpaperItem.fromJson(Map<String, dynamic> j) => WallpaperItem(
        id: (j['id'] ?? '').toString(),
        thumbUrl: (j['thumbUrl'] ?? '').toString(),
        fullUrl: (j['fullUrl'] ?? '').toString(),
        title: (j['title'] ?? 'Wallpaper').toString(),
        category: (j['category'] ?? 'Featured').toString(),
        resolution: (j['resolution'] ?? '1080x1920').toString(),
        width: (j['width'] as num?)?.toInt() ?? 1080,
        height: (j['height'] as num?)?.toInt() ?? 1920,
        colors: [for (final c in (j['colors'] as List? ?? const [])) c.toString()],
        views: (j['views'] as num?)?.toInt() ?? 0,
        favorites: (j['favorites'] as num?)?.toInt() ?? 0,
        author: (j['author'] ?? 'Editorial').toString(),
      );
}

Color? _parseHexColor(String hex) {
  final clean = hex.replaceAll('#', '').trim();
  if (clean.length != 6) return null;
  final v = int.tryParse('FF$clean', radix: 16);
  return v == null ? null : Color(v);
}

/// Curated editorial category in the Wallpapers Magazine.
class WallpaperCategory {
  const WallpaperCategory({
    required this.id,
    required this.name,
    required this.subtitle,
    required this.query,
    required this.icon,
    required this.accent,
    required this.accentEnd,
    required this.coverUrl,
    this.colorHex,
  });

  final String id;
  final String name;
  final String subtitle;
  final String query;
  final IconData icon;
  final Color accent;
  final Color accentEnd;
  final String coverUrl;
  final String? colorHex;
}

class WallpaperColorSwatch {
  const WallpaperColorSwatch(this.name, this.hex, this.color);
  final String name;
  final String hex;
  final Color color;
}

enum WallpaperSort {
  featured('Featured', 'toplist'),
  trending('Trending', 'hot'),
  latest('Latest', 'date_added'),
  topRated('Top Rated', 'favorites'),
  shuffle('Shuffle', 'random');

  const WallpaperSort(this.label, this.apiValue);
  final String label;
  final String apiValue;
}

class WallpaperPage {
  const WallpaperPage({
    required this.items,
    required this.page,
    required this.lastPage,
    this.seed,
  });

  final List<WallpaperItem> items;
  final int page;
  final int lastPage;
  final String? seed;

  bool get hasMore => page < lastPage && items.isNotEmpty;
}

/// Rich built-in magazine categories, trending tags, and color palettes.
class WallpaperCatalog {
  static const categories = <WallpaperCategory>[
    WallpaperCategory(
      id: 'amoled',
      name: 'AMOLED Dark',
      subtitle: 'Deep blacks & OLED glow',
      query: 'amoled dark',
      icon: Icons.dark_mode_rounded,
      accent: Color(0xFF1F1F29),
      accentEnd: Color(0xFF4B3F72),
      coverUrl: 'https://picsum.photos/id/1002/600/420',
      colorHex: '000000',
    ),
    WallpaperCategory(
      id: 'nature',
      name: 'Nature & Wild',
      subtitle: 'Forests, skies & valleys',
      query: 'nature landscape',
      icon: Icons.forest_rounded,
      accent: Color(0xFF1B4332),
      accentEnd: Color(0xFF52B788),
      coverUrl: 'https://picsum.photos/id/1018/600/420',
    ),
    WallpaperCategory(
      id: 'cars',
      name: 'Supercars',
      subtitle: 'Luxury & motorsport',
      query: 'supercar sports car',
      icon: Icons.directions_car_filled_rounded,
      accent: Color(0xFF7F1D1D),
      accentEnd: Color(0xFFEF4444),
      coverUrl: 'https://picsum.photos/id/1071/600/420',
    ),
    WallpaperCategory(
      id: 'space',
      name: 'Space & Cosmos',
      subtitle: 'Galaxies, stars & planets',
      query: 'space galaxy nebula',
      icon: Icons.auto_awesome_rounded,
      accent: Color(0xFF1E1B4B),
      accentEnd: Color(0xFF6366F1),
      coverUrl: 'https://picsum.photos/id/903/600/420',
    ),
    WallpaperCategory(
      id: 'architecture',
      name: 'Architecture',
      subtitle: 'Modern geometry & glass',
      query: 'architecture modern',
      icon: Icons.apartment_rounded,
      accent: Color(0xFF273449),
      accentEnd: Color(0xFF64748B),
      coverUrl: 'https://picsum.photos/id/1031/600/420',
    ),
    WallpaperCategory(
      id: 'abstract',
      name: 'Abstract 3D',
      subtitle: 'Fluid shapes & light',
      query: 'abstract 3d render',
      icon: Icons.blur_on_rounded,
      accent: Color(0xFF581C87),
      accentEnd: Color(0xFFEC4899),
      coverUrl: 'https://picsum.photos/id/1069/600/420',
    ),
    WallpaperCategory(
      id: 'minimal',
      name: 'Minimalist',
      subtitle: 'Clean, calm & crisp',
      query: 'minimalism simple',
      icon: Icons.crop_square_rounded,
      accent: Color(0xFF334155),
      accentEnd: Color(0xFF94A3B8),
      coverUrl: 'https://picsum.photos/id/1044/600/420',
    ),
    WallpaperCategory(
      id: 'cyberpunk',
      name: 'Neon & Cyber',
      subtitle: 'Futuristic glow & synth',
      query: 'cyberpunk neon',
      icon: Icons.bolt_rounded,
      accent: Color(0xFF31105F),
      accentEnd: Color(0xFF06B6D4),
      coverUrl: 'https://picsum.photos/id/1022/600/420',
    ),
    WallpaperCategory(
      id: 'mountains',
      name: 'Mountains',
      subtitle: 'Alpine peaks & snow',
      query: 'mountain peak snow',
      icon: Icons.terrain_rounded,
      accent: Color(0xFF0F2C4C),
      accentEnd: Color(0xFF38BDF8),
      coverUrl: 'https://picsum.photos/id/1036/600/420',
    ),
    WallpaperCategory(
      id: 'ocean',
      name: 'Ocean & Beach',
      subtitle: 'Waves, coasts & lagoons',
      query: 'ocean sea beach',
      icon: Icons.waves_rounded,
      accent: Color(0xFF0C4A6E),
      accentEnd: Color(0xFF22D3EE),
      coverUrl: 'https://picsum.photos/id/1041/600/420',
    ),
    WallpaperCategory(
      id: 'wildlife',
      name: 'Wildlife',
      subtitle: 'Safari & majestic beasts',
      query: 'wildlife animal lion',
      icon: Icons.pets_rounded,
      accent: Color(0xFF78350F),
      accentEnd: Color(0xFFF59E0B),
      coverUrl: 'https://picsum.photos/id/1074/600/420',
    ),
    WallpaperCategory(
      id: 'city',
      name: 'City Nights',
      subtitle: 'Skylines after dark',
      query: 'city night skyline',
      icon: Icons.location_city_rounded,
      accent: Color(0xFF1E293B),
      accentEnd: Color(0xFFFF7A00),
      coverUrl: 'https://picsum.photos/id/1048/600/420',
    ),
    WallpaperCategory(
      id: 'sports',
      name: 'Sports',
      subtitle: 'Football, speed & motion',
      query: 'sports football stadium',
      icon: Icons.sports_soccer_rounded,
      accent: Color(0xFF14532D),
      accentEnd: Color(0xFF22C55E),
      coverUrl: 'https://picsum.photos/id/1058/600/420',
    ),
    WallpaperCategory(
      id: 'anime',
      name: 'Anime & Art',
      subtitle: 'Scenic illustrations',
      query: 'anime scenery landscape',
      icon: Icons.palette_rounded,
      accent: Color(0xFF7C2D12),
      accentEnd: Color(0xFFFB923C),
      coverUrl: 'https://picsum.photos/id/1067/600/420',
    ),
    WallpaperCategory(
      id: 'flowers',
      name: 'Botanical',
      subtitle: 'Macro petals & bloom',
      query: 'flowers macro nature',
      icon: Icons.local_florist_rounded,
      accent: Color(0xFF831843),
      accentEnd: Color(0xFFF472B6),
      coverUrl: 'https://picsum.photos/id/106/600/420',
    ),
    WallpaperCategory(
      id: 'aesthetic',
      name: 'Sunset & Mood',
      subtitle: 'Golden hour & pastel',
      query: 'sunset aesthetic sky',
      icon: Icons.wb_twilight_rounded,
      accent: Color(0xFF9A3412),
      accentEnd: Color(0xFFFBBF24),
      coverUrl: 'https://picsum.photos/id/1015/600/420',
    ),
  ];

  static const colorSwatches = <WallpaperColorSwatch>[
    WallpaperColorSwatch('Pure Black', '000000', Color(0xFF111114)),
    WallpaperColorSwatch('Sunset Orange', 'ff6600', Color(0xFFFF7A00)),
    WallpaperColorSwatch('Crimson', 'cc0000', Color(0xFFE53935)),
    WallpaperColorSwatch('Golden', 'ffcc33', Color(0xFFFFC928)),
    WallpaperColorSwatch('Emerald', '009966', Color(0xFF10B981)),
    WallpaperColorSwatch('Ocean Blue', '0099cc', Color(0xFF0EA5E9)),
    WallpaperColorSwatch('Deep Indigo', '003366', Color(0xFF2563EB)),
    WallpaperColorSwatch('Royal Violet', '663399', Color(0xFF8B5CF6)),
    WallpaperColorSwatch('Rose', 'ff6699', Color(0xFFEC4899)),
    WallpaperColorSwatch('Pure Light', 'ffffff', Color(0xFFF1F5F9)),
  ];

  static const trendingTags = <String>[
    'AMOLED',
    'Sunset',
    'Lamborghini',
    'Galaxy',
    'Tokyo Night',
    'Minimal',
    'Lion',
    'Cyberpunk',
    'Mountains',
    'Ocean',
    'Ferrari',
    'Forest',
  ];
}

/// Fetches unlimited SFW wallpapers with infinite pagination.
/// Primary source: Wallhaven public API v1 (high-res portrait wallpapers, strict SFW purity=100).
/// Automatic fallback: Lorem Picsum (1080x1920 portrait photos) so the magazine never hits a dead end.
class WallpaperService {
  WallpaperService({http.Client? client}) : _client = client ?? http.Client();

  final http.Client _client;
  static const _timeout = Duration(seconds: 14);
  static const _headers = {
    'Accept': 'application/json',
    'User-Agent': 'MixMax-Magazine/1.0',
  };

  Future<WallpaperPage> fetch({
    int page = 1,
    String? query,
    String? colorHex,
    WallpaperSort sort = WallpaperSort.featured,
    String? categoryLabel,
    String? seed,
    bool preferPortrait = true,
  }) async {
    try {
      final res = await _fetchWallhaven(
        page: page,
        query: query,
        colorHex: colorHex,
        sort: sort,
        categoryLabel: categoryLabel,
        seed: seed,
        portraitOnly: preferPortrait,
      );
      // If a narrow search returned nothing on page 1 with portrait-only filter, retry all ratios.
      if (res.items.isEmpty && page == 1 && preferPortrait && ((query?.isNotEmpty ?? false) || (colorHex?.isNotEmpty ?? false))) {
        final broad = await _fetchWallhaven(
          page: page,
          query: query,
          colorHex: colorHex,
          sort: sort,
          categoryLabel: categoryLabel,
          seed: seed,
          portraitOnly: false,
        );
        if (broad.items.isNotEmpty) return broad;
      }
      if (res.items.isNotEmpty) return res;
    } catch (_) {
      // Fall through to Picsum fallback below.
    }
    return _fetchPicsumFallback(
      page: page,
      categoryLabel: categoryLabel ?? (query?.trim().isNotEmpty == true ? query!.trim() : 'Editorial'),
    );
  }

  Future<WallpaperPage> _fetchWallhaven({
    required int page,
    String? query,
    String? colorHex,
    required WallpaperSort sort,
    String? categoryLabel,
    String? seed,
    required bool portraitOnly,
  }) async {
    final params = <String, String>{
      'purity': '100', // Strict SFW only
      'categories': '110', // General + Anime art (clean wallpapers)
      'sorting': sort.apiValue,
      'page': page.toString(),
    };
    if (sort == WallpaperSort.featured) {
      params['topRange'] = '3M';
    }
    if (sort == WallpaperSort.shuffle && seed != null && seed.isNotEmpty) {
      params['seed'] = seed;
    }
    if (portraitOnly) {
      params['ratios'] = 'portrait';
    }
    if (query != null && query.trim().isNotEmpty) {
      params['q'] = query.trim();
    }
    if (colorHex != null && colorHex.trim().isNotEmpty) {
      params['colors'] = colorHex.replaceAll('#', '').trim().toLowerCase();
    }

    final uri = Uri.https('wallhaven.cc', '/api/v1/search', params);
    final resp = await _client.get(uri, headers: _headers).timeout(_timeout);
    if (resp.statusCode != 200) {
      throw HttpException('Wallhaven HTTP ${resp.statusCode}');
    }
    final decoded = jsonDecode(utf8.decode(resp.bodyBytes));
    if (decoded is! Map) throw const FormatException('Invalid response');
    final data = (decoded['data'] as List?) ?? const [];
    final meta = decoded['meta'] is Map ? decoded['meta'] as Map : const {};
    final lastPage = (meta['last_page'] as num?)?.toInt() ?? (data.isEmpty ? page : page + 1);
    final respSeed = meta['seed']?.toString();

    final items = <WallpaperItem>[];
    for (final raw in data) {
      if (raw is! Map) continue;
      final id = (raw['id'] ?? '').toString();
      final fullUrl = (raw['path'] ?? '').toString();
      final thumbs = raw['thumbs'] is Map ? raw['thumbs'] as Map : const {};
      final thumbUrl = (thumbs['large'] ?? thumbs['original'] ?? thumbs['small'] ?? fullUrl).toString();
      if (id.isEmpty || fullUrl.isEmpty || thumbUrl.isEmpty) continue;

      final w = (raw['dimension_x'] as num?)?.toInt() ?? 1080;
      final h = (raw['dimension_y'] as num?)?.toInt() ?? 1920;
      final resolution = (raw['resolution'] ?? '${w}x$h').toString();
      final colors = [
        for (final c in (raw['colors'] as List? ?? const []))
          if (c != null && c.toString().isNotEmpty) c.toString(),
      ];
      final rawCat = (raw['category'] ?? '').toString();
      final catName = categoryLabel ??
          (query != null && query.trim().isNotEmpty
              ? _titleCase(query.trim())
              : rawCat == 'anime'
                  ? 'Anime & Art'
                  : 'Editorial');
      items.add(WallpaperItem(
        id: 'wh_$id',
        thumbUrl: thumbUrl,
        fullUrl: fullUrl,
        title: '$catName #${id.toUpperCase()}',
        category: catName,
        resolution: resolution,
        width: w,
        height: h,
        colors: colors,
        views: (raw['views'] as num?)?.toInt() ?? 0,
        favorites: (raw['favorites'] as num?)?.toInt() ?? 0,
        author: 'Wallhaven',
      ));
    }

    return WallpaperPage(
      items: items,
      page: page,
      lastPage: max(lastPage, page),
      seed: respSeed ?? seed,
    );
  }

  Future<WallpaperPage> _fetchPicsumFallback({
    required int page,
    required String categoryLabel,
  }) async {
    final uri = Uri.https('picsum.photos', '/v2/list', {
      'page': page.toString(),
      'limit': '24',
    });
    final resp = await _client.get(uri, headers: _headers).timeout(_timeout);
    if (resp.statusCode != 200) {
      return WallpaperPage(items: const [], page: page, lastPage: page);
    }
    final list = jsonDecode(utf8.decode(resp.bodyBytes));
    if (list is! List) return WallpaperPage(items: const [], page: page, lastPage: page);

    final items = <WallpaperItem>[];
    for (final raw in list) {
      if (raw is! Map) continue;
      final id = (raw['id'] ?? '').toString();
      if (id.isEmpty) continue;
      final author = (raw['author'] ?? 'Editorial').toString();
      items.add(WallpaperItem(
        id: 'ps_$id',
        thumbUrl: 'https://picsum.photos/id/$id/540/960',
        fullUrl: 'https://picsum.photos/id/$id/1080/1920',
        title: author,
        category: _titleCase(categoryLabel),
        resolution: '1080x1920',
        width: 1080,
        height: 1920,
        author: author,
      ));
    }
    return WallpaperPage(
      items: items,
      page: page,
      lastPage: items.isEmpty ? page : page + 20,
    );
  }

  static String _titleCase(String s) => s
      .split(RegExp(r'\s+'))
      .where((w) => w.isNotEmpty)
      .map((w) => '${w[0].toUpperCase()}${w.length > 1 ? w.substring(1).toLowerCase() : ''}')
      .join(' ');
}

/// Persistent local Favorites store for the Wallpapers Magazine.
class WallpaperFavorites extends ChangeNotifier {
  static const _storageKey = 'wallpaper_magazine_favorites_v1';

  final List<WallpaperItem> _items = [];
  bool _loaded = false;

  List<WallpaperItem> get items => List.unmodifiable(_items);
  int get count => _items.length;
  bool isFavorite(String id) => _items.any((e) => e.id == id);

  Future<void> init() async {
    if (_loaded) return;
    _loaded = true;
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_storageKey);
      if (raw != null && raw.isNotEmpty) {
        final decoded = jsonDecode(raw);
        if (decoded is List) {
          _items
            ..clear()
            ..addAll([
              for (final e in decoded)
                if (e is Map) WallpaperItem.fromJson(Map<String, dynamic>.from(e)),
            ]);
          notifyListeners();
        }
      }
    } catch (_) {
      // Ignore corrupt local cache.
    }
  }

  Future<bool> toggle(WallpaperItem item) async {
    final idx = _items.indexWhere((e) => e.id == item.id);
    final added = idx == -1;
    if (added) {
      _items.insert(0, item);
    } else {
      _items.removeAt(idx);
    }
    notifyListeners();
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_storageKey, jsonEncode([for (final x in _items) x.toJson()]));
    } catch (_) {}
    return added;
  }
}

/// Native Android wallpaper actions (Set Home/Lock/Both + Save to Gallery).
class WallpaperPlatform {
  static const _channel = MethodChannel('com.mixmax/wallpaper');

  /// Sets [url] as the device wallpaper on Android (`target`: 'home' | 'lock' | 'both').
  static Future<void> setWallpaper(String url, {required String target}) async {
    if (!Platform.isAndroid) {
      await launchUrl(Uri.parse(url), mode: LaunchMode.externalApplication);
      return;
    }
    await _channel.invokeMethod('setWallpaper', {'url': url, 'target': target});
  }

  /// Downloads [url] into Pictures/MixMax Wallpapers on Android.
  static Future<String> saveWallpaper(String url, {required String name}) async {
    if (!Platform.isAndroid) {
      await launchUrl(Uri.parse(url), mode: LaunchMode.externalApplication);
      return name;
    }
    final res = await _channel.invokeMethod<String>('saveWallpaper', {'url': url, 'name': name});
    return res ?? name;
  }
}
