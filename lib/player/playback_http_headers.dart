import 'cdn_token_headers.dart';

/// Modern Android Chrome Mobile User-Agent (mirrors JamboPlus).
/// YouTube embeds, Cloudflare CDNs, and most IPTV/HLS/DASH servers reject
/// custom app User-Agents (such as `MixMax/1.0 (Android)`) with 403 or blank pages.
const playbackChromeUserAgent =
    'Mozilla/5.0 (Linux; Android 14; Mobile) AppleWebKit/537.36 '
    '(KHTML, like Gecko) Chrome/130.0.6723.107 Mobile Safari/537.36';

/// App package marker sent to PHP/embed gateways that check `X-Requested-With`.
const playbackAppPackageMarker = 'com.mixmax';

const _browserOnlyHeaders = {
  'sec-fetch-dest',
  'sec-fetch-mode',
  'sec-fetch-site',
  'sec-fetch-user',
  'upgrade-insecure-requests',
  'sec-ch-ua',
  'sec-ch-ua-mobile',
  'sec-ch-ua-platform',
};

final _iptvPortPath = RegExp(
  r'^https?://[^/]+:\d{2,5}/(live|stream|play|hls|iptv|channel|ch)/',
  caseSensitive: false,
);
final _iptvPortTriple = RegExp(
  r'^https?://[^/]+:\d{2,5}/[^/]+/[^/]+/[^/?#]+$',
  caseSensitive: false,
);
final _iptvHostPath = RegExp(
  r'^https?://[^/]+/(live|stream|play|hls|iptv|channel|ch)/[^/?#]+',
  caseSensitive: false,
);

/// Result of splitting a Kodi/VLC-style `url|Header=Value&Header2=Value2` string.
class ParsedStreamUrl {
  final String url;
  final Map<String, String> inlineHeaders;
  const ParsedStreamUrl(this.url, this.inlineHeaders);
}

/// Parses inline pipe headers (`https://host/live.m3u8|Referer=...&User-Agent=...`).
ParsedStreamUrl parseInlineHeaders(String rawUrl) {
  final trimmed = rawUrl.trim();
  if (!trimmed.contains('|')) {
    return ParsedStreamUrl(trimmed, const {});
  }
  final parts = trimmed.split('|');
  final mainUrl = parts[0].trim();
  final headers = <String, String>{};
  for (var i = 1; i < parts.length; i++) {
    final segment = parts[i].trim();
    if (segment.isEmpty) continue;
    for (final pair in segment.split('&')) {
      final eqIdx = pair.indexOf('=');
      if (eqIdx > 0) {
        final key = _tryDecode(pair.substring(0, eqIdx).trim());
        final value = _tryDecode(pair.substring(eqIdx + 1).trim());
        if (key.isNotEmpty && value.isNotEmpty) {
          headers[canonicalHeaderName(key)] = value;
        }
      }
    }
  }
  return ParsedStreamUrl(mainUrl, headers);
}

String _tryDecode(String raw) {
  try {
    return Uri.decodeComponent(raw);
  } catch (_) {
    return raw;
  }
}

/// Extracts a YouTube video ID from any YouTube URL format:
/// `watch?v=`, `youtu.be/`, `/live/`, `/shorts/`, `/embed/`, `/v/`,
/// including mobile/music/nocookie hosts and URLs with inline pipe headers.
String? extractYouTubeVideoId(String rawUrl) {
  final clean = parseInlineHeaders(rawUrl).url;
  if (clean.isEmpty) return null;
  final uri = Uri.tryParse(clean);
  if (uri == null || !uri.hasScheme) return null;
  final host = uri.host.toLowerCase().replaceFirst(RegExp(r'^(www\.|m\.|music\.)'), '');
  String? candidate;
  if (host == 'youtu.be') {
    candidate = uri.pathSegments.isEmpty ? null : uri.pathSegments.first;
  } else if (host == 'youtube.com' || host == 'youtube-nocookie.com') {
    if (uri.queryParameters['v'] != null && uri.queryParameters['v']!.trim().isNotEmpty) {
      candidate = uri.queryParameters['v'];
    } else {
      final segs = uri.pathSegments;
      for (final marker in const ['live', 'shorts', 'embed', 'v']) {
        final idx = segs.indexOf(marker);
        if (idx >= 0 && idx + 1 < segs.length) {
          candidate = segs[idx + 1];
          break;
        }
      }
    }
  }
  if (candidate == null) return null;
  final id = candidate.trim().split('?').first.split('&').first.split('#').first;
  return id.isEmpty ? null : id;
}

bool isYouTubeUrl(String rawUrl) => extractYouTubeVideoId(rawUrl) != null;

/// Public embed platforms that break if sent custom `X-Requested-With` or forged `Origin`.
bool isPublicEmbedService(String rawUrl) {
  final lower = parseInlineHeaders(rawUrl).url.toLowerCase();
  return lower.contains('youtube.com') ||
      lower.contains('youtu.be') ||
      lower.contains('youtube-nocookie.com') ||
      lower.contains('vimeo.com') ||
      lower.contains('dailymotion.com');
}

/// Direct HLS/DASH/file URLs and plain HTTP streams.
/// Auto-attaching stream-host `Origin`/`Referer` makes many of these servers
/// respond 403. Tokenized CDNs (`tok_<jwt>`) and `.php` gateways still need them.
bool isDirectMediaUrl(String rawUrl) {
  final u = parseInlineHeaders(rawUrl).url;
  if (u.isEmpty) return false;
  if (isPublicEmbedService(u)) return false;
  if (u.toLowerCase().contains('.php')) return false;
  if (CdnTokenHeaders.isTokenizedCdnUrl(u)) return false;
  final uri = Uri.tryParse(u);
  if (uri == null) return false;
  final path = uri.path.toLowerCase();
  if (path.endsWith('.m3u8') ||
      path.endsWith('.m3u') ||
      path.endsWith('.mpd') ||
      path.endsWith('.mp4') ||
      path.endsWith('.m4v') ||
      path.endsWith('.ts') ||
      path.endsWith('.mkv') ||
      path.endsWith('.webm') ||
      path.endsWith('.aac') ||
      path.endsWith('.mp3') ||
      path.endsWith('.m4a') ||
      path.endsWith('.ogg') ||
      path.endsWith('.flac') ||
      path.endsWith('.wav')) {
    return true;
  }
  final lower = u.toLowerCase();
  if (lower.contains('.m3u8') ||
      lower.contains('.mpd') ||
      lower.contains('type=hls') ||
      lower.contains('type=dash') ||
      lower.contains('format=mp4')) {
    return true;
  }
  if (_isLikelyIptvLiveUrl(u)) return true;
  if (uri.scheme == 'http' && !_isDocumentPath(path)) return true;
  return false;
}

/// HTML / PHP / embed pages and non-media HTTPS web pages stay in WebView
/// (mirrors JamboPlus [isGatewayPlaybackUrl]).
bool isGatewayPlaybackUrl(String rawUrl) {
  final u = parseInlineHeaders(rawUrl).url;
  if (u.isEmpty) return false;
  if (isYouTubeUrl(u)) return false;
  if (CdnTokenHeaders.isTokenizedCdnUrl(u) || isDirectMediaUrl(u)) return false;
  final lower = u.toLowerCase();
  if (lower.contains('.php') ||
      lower.contains('.html') ||
      lower.contains('.htm') ||
      lower.contains('/embed/') ||
      lower.contains('/player/')) {
    return true;
  }
  final uri = Uri.tryParse(u);
  return uri != null && uri.scheme == 'https';
}

bool _isDocumentPath(String path) {
  return path.endsWith('.html') ||
      path.endsWith('.htm') ||
      path.endsWith('.asp') ||
      path.endsWith('.aspx') ||
      path.endsWith('.cgi') ||
      path.endsWith('.jsp');
}

bool _isLikelyIptvLiveUrl(String url) {
  final base = url.split('#').first;
  return _iptvPortPath.hasMatch(base) ||
      _iptvPortTriple.hasMatch(base) ||
      _iptvHostPath.hasMatch(base);
}

bool _isGatewayLike(String lowerUrl) =>
    lowerUrl.contains('.php') ||
    lowerUrl.contains('.html') ||
    lowerUrl.contains('.htm') ||
    lowerUrl.contains('/embed/') ||
    lowerUrl.contains('/gateway/') ||
    lowerUrl.contains('/player/') ||
    lowerUrl.contains('/play/');

/// URL-derived baseline headers (mirrors JamboPlus [playbackHttpHeaders]):
/// - Public embed services (YouTube/Vimeo/Dailymotion) -> clean Chrome Mobile UA only.
/// - Direct media -> clean Chrome player headers without auto same-host Origin/Referer.
/// - Tokenized Azam/Nagra CDN (`tok_<jwt>`) -> Referer & Origin decoded from the JWT.
/// - PHP / HTML gateway -> browser navigation headers + stream origin Referer/Origin.
Map<String, String> playbackHttpHeaders(String rawUrl) {
  final u = parseInlineHeaders(rawUrl).url;
  if (u.isEmpty) return const {};
  Uri parsed;
  try {
    parsed = Uri.parse(u);
  } catch (_) {
    return const {};
  }
  if (!parsed.hasScheme || !parsed.hasAuthority) return const {};
  if (parsed.scheme != 'http' && parsed.scheme != 'https') return const {};

  if (isPublicEmbedService(u)) {
    return const {
      'User-Agent': playbackChromeUserAgent,
      'Accept-Language': 'en-US,en;q=0.9,sw;q=0.8',
    };
  }

  if (isDirectMediaUrl(u)) {
    return const {
      'User-Agent': playbackChromeUserAgent,
      'Accept': '*/*',
      'Accept-Language': 'en-US,en;q=0.9,sw;q=0.8',
      'Connection': 'keep-alive',
    };
  }

  final port = (parsed.hasPort && parsed.port != 80 && parsed.port != 443)
      ? ':${parsed.port}'
      : '';
  final cdnOrigin = '${parsed.scheme}://${parsed.host}$port';
  final tokenHeaders = CdnTokenHeaders.refererOriginForUrl(u);
  final referer = tokenHeaders?['referer'] ?? '$cdnOrigin/';
  final origin = tokenHeaders?['origin'] ?? cdnOrigin;

  final headers = <String, String>{
    'Referer': referer,
    'Origin': origin,
    'User-Agent': playbackChromeUserAgent,
    'Connection': 'keep-alive',
    'Accept-Language': 'en-US,en;q=0.9,sw;q=0.8',
    'Accept':
        'text/html,application/xhtml+xml,application/xml;q=0.9,'
        'application/dash+xml,application/vnd.apple.mpegurl;q=0.8,*/*;q=0.7',
  };

  final lower = u.toLowerCase();
  if (_isGatewayLike(lower)) {
    headers['Sec-Fetch-Dest'] = 'document';
    headers['Sec-Fetch-Mode'] = 'navigate';
    headers['Sec-Fetch-Site'] = 'same-origin';
    headers['Sec-Fetch-User'] = '?1';
    headers['Upgrade-Insecure-Requests'] = '1';
    headers['X-Requested-With'] = playbackAppPackageMarker;
  }
  return headers;
}

/// Returns true when [ua] is empty or the old placeholder `MixMax/1.0 (Android)`
/// that CDNs and YouTube reject.
bool isLegacyDefaultUserAgent(String? ua) {
  final t = (ua ?? '').trim().toLowerCase();
  return t.isEmpty || t.startsWith('mixmax/');
}

/// Merges inline URL headers + admin/API headers over URL-derived defaults.
///
/// Rules (aligned with JamboPlus):
/// - Canonicalizes header names and deduplicates case-insensitively.
/// - Explicit per-channel headers from admin or inline `|` syntax ALWAYS win.
/// - Legacy default `MixMax/1.0 (Android)` falls back to [playbackChromeUserAgent]
///   so CDNs & YouTube never reject requests.
/// - Public embed services (YouTube/Vimeo/Dailymotion) never get `X-Requested-With`
///   or browser-only navigation headers injected.
/// - Direct media URLs strip browser-only `Sec-Fetch-*` headers and set `Accept: */*`,
///   while preserving any explicit admin `Referer` / `Origin`.
Map<String, String> mergePlaybackHeaders(
  String rawStreamUrl, {
  Map<String, String>? fromApi,
  String? fallbackUserAgent,
}) {
  final parsed = parseInlineHeaders(rawStreamUrl);
  final streamUrl = parsed.url;
  final merged = <String, String>{};

  void putHeader(String rawName, String rawValue) {
    final name = canonicalHeaderName(rawName.trim());
    final value = rawValue.trim();
    if (name.isEmpty || value.isEmpty) return;
    if (name == 'User-Agent' && isLegacyDefaultUserAgent(value)) return;
    merged.removeWhere((key, _) => key.toLowerCase() == name.toLowerCase());
    merged[name] = value;
  }

  playbackHttpHeaders(streamUrl).forEach(putHeader);

  // Global fallback User-Agent from server settings (only if admin set a real custom UA).
  if (fallbackUserAgent != null && !isLegacyDefaultUserAgent(fallbackUserAgent)) {
    putHeader('User-Agent', fallbackUserAgent);
  }

  // Inline `url|Header=Value` headers.
  parsed.inlineHeaders.forEach(putHeader);

  // Explicit per-channel headers from backend API.
  final explicitApi = <String, String>{};
  if (fromApi != null) {
    fromApi.forEach((key, value) {
      final k = canonicalHeaderName(key.trim());
      final v = value.trim();
      if (k.isNotEmpty && v.isNotEmpty) {
        if (k == 'User-Agent' && isLegacyDefaultUserAgent(v)) return;
        explicitApi[k] = v;
        putHeader(k, v);
      }
    });
  }

  if (isDirectMediaUrl(streamUrl)) {
    merged.removeWhere((key, _) => _browserOnlyHeaders.contains(key.toLowerCase()));
    final host = Uri.tryParse(streamUrl)?.host.toLowerCase() ?? '';
    final hasExplicitOrigin =
        explicitApi.keys.any((k) => k.toLowerCase() == 'origin') ||
        parsed.inlineHeaders.keys.any((k) => k.toLowerCase() == 'origin');
    final hasExplicitReferer =
        explicitApi.keys.any((k) => k.toLowerCase() == 'referer') ||
        parsed.inlineHeaders.keys.any((k) => k.toLowerCase() == 'referer');
    if (host.isNotEmpty) {
      final origin = headerIgnoreCase(merged, 'origin');
      final referer = headerIgnoreCase(merged, 'referer');
      if (!hasExplicitOrigin && origin != null && origin.toLowerCase().contains(host)) {
        merged.removeWhere((key, _) => key.toLowerCase() == 'origin');
      }
      if (!hasExplicitReferer && referer != null && referer.toLowerCase().contains(host)) {
        merged.removeWhere((key, _) => key.toLowerCase() == 'referer');
      }
    }
    if (!explicitApi.keys.any((k) => k.toLowerCase() == 'accept') &&
        !parsed.inlineHeaders.keys.any((k) => k.toLowerCase() == 'accept')) {
      merged['Accept'] = '*/*';
    }
  }

  // Re-apply explicit API headers last so they are never stripped.
  explicitApi.forEach(putHeader);

  // Guarantee a clean browser User-Agent if none was explicitly provided.
  final ua = headerIgnoreCase(merged, 'user-agent');
  if (ua == null || isLegacyDefaultUserAgent(ua)) {
    putHeader('User-Agent', playbackChromeUserAgent);
  }

  return merged;
}

/// Builds fallback headers adding the stream's own `Origin` and `Referer`
/// for instant retry after HTTP 403/404 when none were sent initially.
Map<String, String>? pageRetryHeaders(Map<String, String> current, String streamUrl) {
  if (headerIgnoreCase(current, 'referer') != null) return null;
  final uri = Uri.tryParse(parseInlineHeaders(streamUrl).url);
  if (uri == null || !uri.hasScheme || uri.host.isEmpty) return null;
  final port = (uri.hasPort && uri.port != 80 && uri.port != 443) ? ':${uri.port}' : '';
  final origin = '${uri.scheme}://${uri.host}$port';
  return {
    ...current,
    'Origin': origin,
    'Referer': '$origin/',
  };
}

/// Filters headers for Android WebView `URLRequest` (WebView rejects
/// `User-Agent`, `Origin`, `Host`, `Connection`, etc. in `additionalHttpHeaders`,
/// and public embed services must never receive `X-Requested-With`).
Map<String, String> webViewLoadHeaders(Map<String, String> headers, [String targetUri = '']) {
  const drop = {
    'connection',
    'user-agent',
    'host',
    'content-length',
    'accept-encoding',
    'keep-alive',
    'origin',
  };
  final isPublic = targetUri.isNotEmpty && isPublicEmbedService(targetUri);
  final result = <String, String>{
    for (final e in headers.entries)
      if (!drop.contains(e.key.toLowerCase()) &&
          (!isPublic || e.key.toLowerCase() != 'x-requested-with') &&
          e.value.trim().isNotEmpty)
        e.key: e.value.trim(),
  };
  if (targetUri.isNotEmpty && !isPublic && _isGatewayLike(targetUri.toLowerCase())) {
    result.putIfAbsent('X-Requested-With', () => playbackAppPackageMarker);
  }
  return result;
}

String? headerIgnoreCase(Map<String, String> headers, String name) {
  final target = name.toLowerCase();
  for (final entry in headers.entries) {
    if (entry.key.toLowerCase() == target && entry.value.trim().isNotEmpty) {
      return entry.value.trim();
    }
  }
  return null;
}

String canonicalHeaderName(String name) {
  switch (name.toLowerCase()) {
    case 'referer':
      return 'Referer';
    case 'origin':
      return 'Origin';
    case 'user-agent':
      return 'User-Agent';
    case 'accept':
      return 'Accept';
    case 'accept-language':
      return 'Accept-Language';
    case 'authorization':
      return 'Authorization';
    case 'nv-authorizations':
      return 'nv-authorizations';
    case 'content-type':
      return 'Content-Type';
    case 'connection':
      return 'Connection';
    case 'cookie':
      return 'Cookie';
    case 'x-requested-with':
      return 'X-Requested-With';
    default:
      return name;
  }
}
