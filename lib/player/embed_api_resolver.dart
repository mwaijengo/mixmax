import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import 'gateway_stream_extractor.dart';
import 'playback_http_headers.dart';

/// Direct stream + DRM metadata resolved from a PHP / embed gateway URL.
class EmbedApiResolved {
  const EmbedApiResolved({
    required this.streamUrl,
    required this.format,
    required this.headers,
    this.licenseUrl = '',
    this.authToken = '',
    this.clearKey = '',
  });

  final String streamUrl;
  /// `hls` | `dash` | `auto`
  final String format;
  final String licenseUrl;
  final String authToken;
  final String clearKey;
  final Map<String, String> headers;
}

/// Resolves PHP / embed gateway pages (`embed.php`, `player.php`, XOR-encrypted
/// HTML players) into direct DASH/HLS stream URLs + DRM + headers so ExoPlayer
/// can play them natively and fast.
class EmbedApiResolver {
  EmbedApiResolver._();

  static const _cacheTtl = Duration(seconds: 60);
  static const _timeout = Duration(seconds: 8);
  static final Map<String, ({EmbedApiResolved value, DateTime at})> _cache = {};
  static final http.Client _client = http.Client();

  static bool isEmbedApiPlayer(String rawUrl) {
    final clean = parseInlineHeaders(rawUrl).url;
    final uri = Uri.tryParse(clean);
    if (uri == null) return false;
    final path = uri.path.toLowerCase();
    return path.contains('embed.php') || path.contains('player.php') || path.contains('/v2/player');
  }

  static bool isGatewayUrl(String rawUrl) {
    if (isPublicEmbedService(rawUrl)) return false;
    return isEmbedApiPlayer(rawUrl) || isGatewayPlaybackUrl(rawUrl);
  }

  static void clearCache(String rawUrl) {
    _cache.remove(parseInlineHeaders(rawUrl).url);
  }

  static void clearAllCache() {
    _cache.clear();
  }

  static Future<EmbedApiResolved?> resolve(
    String rawUrl, {
    Map<String, String>? extraHeaders,
    String packageName = playbackAppPackageMarker,
  }) async {
    final url = parseInlineHeaders(rawUrl).url;
    if (url.isEmpty) return null;

    final cached = _cache[url];
    if (cached != null && DateTime.now().difference(cached.at) < _cacheTtl) {
      return cached.value;
    }

    try {
      final resolved = await _resolveOnce(url, extraHeaders, packageName);
      if (resolved != null) {
        _cache[url] = (value: resolved, at: DateTime.now());
      }
      return resolved;
    } catch (e) {
      if (kDebugMode) debugPrint('EmbedApiResolver: $e');
      return null;
    }
  }

  static Future<EmbedApiResolved?> _resolveOnce(
    String url,
    Map<String, String>? extraHeaders,
    String packageName,
  ) async {
    final headers = mergePlaybackHeaders(url, fromApi: extraHeaders);
    headers.putIfAbsent('X-Requested-With', () => packageName);

    final pageResp = await _client.get(Uri.parse(url), headers: headers).timeout(_timeout);
    if (pageResp.statusCode >= 500) return null;

    final pageHtml = utf8.decode(pageResp.bodyBytes, allowMalformed: true);
    final trimmedLeft = pageHtml.trimLeft();
    if (pageHtml.contains('App Haijatambuliwa')) return null;

    final originUri = Uri.parse(url);
    final port = (originUri.hasPort && originUri.port != 80 && originUri.port != 443)
        ? ':${originUri.port}'
        : '';
    final origin = '${originUri.scheme}://${originUri.host}$port';

    // Some `.php` links return a raw HLS playlist or DASH MPD directly.
    if (trimmedLeft.startsWith('#EXTM3U')) {
      return EmbedApiResolved(
        streamUrl: url,
        format: 'hls',
        headers: {
          'User-Agent': headerIgnoreCase(headers, 'user-agent') ?? playbackChromeUserAgent,
          'Referer': '$origin/',
          'Origin': origin,
        },
      );
    }
    if (trimmedLeft.startsWith('<?xml') || trimmedLeft.startsWith('<MPD')) {
      return EmbedApiResolved(
        streamUrl: url,
        format: 'dash',
        headers: {
          'User-Agent': headerIgnoreCase(headers, 'user-agent') ?? playbackChromeUserAgent,
          'Referer': '$origin/',
          'Origin': origin,
        },
      );
    }

    // Encrypted PHP HTML fields (XOR / __PLAYER_CONFIG__).
    final extracted = GatewayStreamExtractor.extract(pageHtml);
    if (extracted != null && extracted.streamUrl.startsWith('http')) {
      final outHeaders = <String, String>{
        'User-Agent': headerIgnoreCase(headers, 'user-agent') ?? playbackChromeUserAgent,
        'Referer': '$origin/',
        'Origin': origin,
        'X-Requested-With': packageName,
        if (extracted.authToken.isNotEmpty) 'nv-authorizations': extracted.authToken,
      };
      return EmbedApiResolved(
        streamUrl: extracted.streamUrl,
        format: extracted.isHls
            ? 'hls'
            : (extracted.streamUrl.toLowerCase().contains('.mpd') ? 'dash' : 'auto'),
        licenseUrl: extracted.licenseUrl,
        authToken: extracted.authToken,
        clearKey: extracted.clearKeyRaw,
        headers: outHeaders,
      );
    }

    // JSON API endpoint (e.g., player.php?api=1).
    final apiUrl = _findApiUrl(url, pageHtml);
    if (apiUrl == null) return null;

    final apiHeaders = Map<String, String>.from(headers)
      ..['Accept'] = 'application/json'
      ..['X-Requested-With'] = packageName;
    final setCookie = pageResp.headers['set-cookie'];
    if (setCookie != null && setCookie.isNotEmpty) {
      apiHeaders['Cookie'] = setCookie.split(';').first;
    }

    final apiResp = await _client.get(Uri.parse(apiUrl), headers: apiHeaders).timeout(_timeout);
    if (apiResp.statusCode < 200 || apiResp.statusCode >= 300) return null;

    dynamic decoded;
    try {
      decoded = jsonDecode(utf8.decode(apiResp.bodyBytes, allowMalformed: true));
    } catch (_) {
      return null;
    }
    if (decoded is! Map) return null;

    final mpdPath = _firstNonEmpty([
      decoded['mpdPath']?.toString(),
      decoded['streamUrl']?.toString(),
      decoded['url']?.toString(),
    ]);
    if (mpdPath.isEmpty || !mpdPath.startsWith('http')) return null;

    final licenseUrl = decoded['licenseUrl']?.toString().trim() ?? '';
    final authToken = _firstNonEmpty([
      decoded['authXmlToken']?.toString(),
      decoded['authToken']?.toString(),
    ]);
    final outHeaders = <String, String>{
      'User-Agent': headerIgnoreCase(headers, 'user-agent') ?? playbackChromeUserAgent,
      'Referer': '$origin/',
      'Origin': origin,
      'X-Requested-With': packageName,
      if (authToken.isNotEmpty) 'nv-authorizations': authToken,
    };

    return EmbedApiResolved(
      streamUrl: mpdPath,
      format: mpdPath.toLowerCase().contains('.mpd')
          ? 'dash'
          : (mpdPath.toLowerCase().contains('.m3u8') ? 'hls' : 'auto'),
      licenseUrl: licenseUrl,
      authToken: authToken,
      headers: outHeaders,
    );
  }

  static String _firstNonEmpty(List<String?> items) {
    for (final s in items) {
      final t = (s ?? '').trim();
      if (t.isNotEmpty) return t;
    }
    return '';
  }

  static String? _findApiUrl(String gatewayUrl, String html) {
    final inline = RegExp(
      r'''API_URL\s*=\s*["']([^"']+)["']''',
      caseSensitive: false,
    ).firstMatch(html)?.group(1)?.trim();
    if (inline != null && inline.isNotEmpty) {
      return _absolutize(gatewayUrl, _unescape(inline));
    }

    final base = Uri.parse(gatewayUrl);
    final path = base.path.toLowerCase();
    if (path.contains('embed.php') || path.contains('player.php')) {
      final app = base.queryParameters['app'] ?? '';
      final key = base.queryParameters['key'] ?? '';
      if (app.isNotEmpty && key.isNotEmpty) {
        final playerPath = base.path.replaceFirst(
          RegExp(r'embed\.php', caseSensitive: false),
          'player.php',
        );
        return base.replace(
          path: playerPath,
          queryParameters: {
            'app': app,
            'key': key,
            'api': '1',
            't': DateTime.now().millisecondsSinceEpoch.toString(),
          },
        ).toString();
      }
    }

    final href = RegExp(
      r'''(?:href|src)=["']([^"']*player\.php\?[^"']+)["']''',
      caseSensitive: false,
    ).firstMatch(html)?.group(1)?.trim();
    if (href != null && href.isNotEmpty) {
      final abs = _absolutize(gatewayUrl, href);
      if (abs.contains('api=')) return abs;
      final u = Uri.parse(abs);
      return u.replace(
        queryParameters: {
          ...u.queryParameters,
          'api': '1',
          't': DateTime.now().millisecondsSinceEpoch.toString(),
        },
      ).toString();
    }
    return null;
  }

  static String _unescape(String raw) =>
      raw.replaceAll(r'\u0026', '&').replaceAll(r'\/', '/');

  static String _absolutize(String baseUrl, String maybeRelative) {
    final t = maybeRelative.trim();
    if (t.startsWith('http://') || t.startsWith('https://')) return t;
    final base = Uri.parse(baseUrl);
    if (t.startsWith('/')) return '${base.scheme}://${base.authority}$t';
    final parent = base.path.contains('/')
        ? base.path.substring(0, base.path.lastIndexOf('/'))
        : '';
    return '${base.scheme}://${base.authority}$parent/$t';
  }
}
