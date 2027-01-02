import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';

import '../models/models.dart';
import '../player/playback_http_headers.dart';

typedef StreamStateCallback = void Function({
  bool? playing,
  bool? buffering,
  double? position,
  double? duration,
});

/// Shared controller for both Android native ExoPlayer (`NativeStreamPlayer`)
/// and InAppWebView (`WebStreamPlayer`), matching JamboPlus.
class WebStreamController {
  static const _native = MethodChannel('mixmax/native_player');

  InAppWebViewController? _web;
  bool useNative = false;

  Future<int?> openNative({
    required String url,
    required Map<String, String> headers,
    required String format,
    required String drm,
    required String clearKey,
    required String licenseUrl,
    String quality = 'Auto',
    String language = 'sw',
    bool liveStream = true,
    int minBufferMs = 15000,
    int maxBufferMs = 30000,
    int bufferForPlaybackMs = 1500,
    int bufferForPlaybackAfterRebufferMs = 2500,
  }) async {
    return _native.invokeMethod<int>('open', {
      'url': url,
      'headers': headers,
      'format': format,
      'drm': drm,
      'clearKey': clearKey,
      'licenseUrl': licenseUrl,
      'quality': quality,
      'language': language,
      'liveStream': liveStream,
      'minBufferMs': minBufferMs,
      'maxBufferMs': maxBufferMs,
      'bufferForPlaybackMs': bufferForPlaybackMs,
      'bufferForPlaybackAfterRebufferMs': bufferForPlaybackAfterRebufferMs,
    });
  }

  Future<void> disposeNative(int textureId) async {
    try {
      await _native.invokeMethod<void>('dispose', {'textureId': textureId});
    } catch (_) {}
  }

  Future<void> play() {
    if (useNative) return _nativeCall('play');
    return _run('window.mixmaxPlayer&&window.mixmaxPlayer.play&&window.mixmaxPlayer.play()');
  }

  Future<void> pause() {
    if (useNative) return _nativeCall('pause');
    return _run('window.mixmaxPlayer&&window.mixmaxPlayer.pause&&window.mixmaxPlayer.pause()');
  }

  Future<void> seek(double seconds) {
    final safe = seconds.isFinite && seconds >= 0 ? seconds : 0.0;
    if (useNative) {
      return _nativeCall('seek', {'seconds': safe});
    }
    return _run('window.mixmaxPlayer&&window.mixmaxPlayer.seek&&window.mixmaxPlayer.seek($safe)');
  }

  Future<void> setQuality(String quality) {
    if (useNative) return _nativeCall('setQuality', {'quality': quality});
    return _run(
      'window.mixmaxPlayer&&window.mixmaxPlayer.setQuality&&window.mixmaxPlayer.setQuality(${jsonEncode(quality)})',
    );
  }

  Future<void> setFit(String mode) {
    final fit = switch (mode) {
      'cover' || 'tanua' => 'cover',
      'fill' => 'fill',
      _ => 'contain',
    };
    return _run('window.mixmaxSetFit&&window.mixmaxSetFit(${jsonEncode(fit)})');
  }

  Future<void> setMuted(bool muted) {
    if (useNative) return _nativeCall('setMuted', {'muted': muted});
    return _run('window.mixmaxPlayer&&window.mixmaxPlayer.setMuted&&window.mixmaxPlayer.setMuted($muted)');
  }

  Future<void> setPlaybackRate(double rate) {
    if (useNative) return _nativeCall('setSpeed', {'rate': rate});
    return _run('window.mixmaxPlayer&&window.mixmaxPlayer.setPlaybackRate&&window.mixmaxPlayer.setPlaybackRate($rate)');
  }

  Future<void> setLanguage(String language) {
    if (useNative) return _nativeCall('setLanguage', {'language': language});
    return _run(
      'window.mixmaxPlayer&&window.mixmaxPlayer.setLanguage&&window.mixmaxPlayer.setLanguage(${jsonEncode(language)})',
    );
  }

  void detachWeb() {
    _web = null;
  }

  Future<void> _nativeCall(String method, [Map<String, Object?>? args]) async {
    try {
      await _native.invokeMethod<void>(method, args);
    } catch (_) {}
  }

  Future<void> _run(String source) async {
    try {
      await _web?.evaluateJavascript(source: source);
    } catch (_) {
      // View may be closing or reloading; next state event reconciles UI.
    }
  }
}

/// Plays YouTube embeds, HTML/PHP gateways, and direct HLS/DASH/MP4 streams
/// inside `flutter_inappwebview` identically to JamboPlus:
/// - YouTube → `InAppWebViewInitialData` on `https://www.youtube.com` (baseUrl + historyUrl)
///   with Hybrid Composition, hardware acceleration, DOM storage, third-party cookies,
///   and Chrome Mobile User-Agent so video NEVER renders blank.
/// - Direct media (`.m3u8` / `.mpd` / `.mp4` ...) → Shaka Player 4.16.12 + mux.js
///   with ClearKey support and HTML5 `<video>` fallback.
/// - HTML/PHP/embed pages → loaded directly via `URLRequest` with filtered headers.
class WebStreamPlayer extends StatefulWidget {
  final StreamInfo stream;
  final Map<String, String> headers;
  final String fitMode;
  final String initialQuality;
  final bool forceWebEmbed;
  final WebStreamController controller;
  final StreamStateCallback onState;
  final ValueChanged<List<String>> onQualities;
  final ValueChanged<String> onQualityChanged;
  final ValueChanged<double> onAspectRatio;
  final ValueChanged<String> onError;
  final ValueChanged<bool>? onFullscreenChanged;

  const WebStreamPlayer({
    super.key,
    required this.stream,
    required this.headers,
    required this.controller,
    required this.onState,
    required this.onQualities,
    required this.onQualityChanged,
    required this.onAspectRatio,
    required this.onError,
    this.fitMode = 'contain',
    this.initialQuality = 'Auto',
    this.forceWebEmbed = false,
    this.onFullscreenChanged,
  });

  @override
  State<WebStreamPlayer> createState() => _WebStreamPlayerState();
}

const _youtubeAppOrigin = 'https://com.mixmax';

String _youtubeEmbedHtml(String videoId) {
  final encodedId = Uri.encodeComponent(videoId);
  final encodedOrigin = Uri.encodeComponent(_youtubeAppOrigin);
  return '''<!DOCTYPE html>
<html>
<head>
  <meta charset="utf-8">
  <meta name="referrer" content="strict-origin-when-cross-origin">
  <meta name="viewport" content="width=device-width, initial-scale=1.0, maximum-scale=1.0, user-scalable=no">
  <style>
    * { margin:0; padding:0; box-sizing:border-box; }
    html, body { width:100%; height:100%; background:#000; overflow:hidden; }
    iframe { width:100%; height:100%; border:none; display:block; }
  </style>
</head>
<body>
  <iframe
    id="ytplayer"
    type="text/html"
    width="100%"
    height="100%"
    src="https://www.youtube.com/embed/$encodedId?autoplay=1&playsinline=1&controls=1&rel=0&modestbranding=1&enablejsapi=1&origin=$encodedOrigin"
    referrerpolicy="strict-origin-when-cross-origin"
    frameborder="0"
    allow="accelerometer; autoplay; clipboard-write; encrypted-media; gyroscope; picture-in-picture; fullscreen">
  </iframe>
</body>
</html>''';
}

String _resolveUniversalEmbedUrl(String raw) {
  final trimmed = raw.trim();
  if (trimmed.isEmpty) return trimmed;
  final ytId = extractYouTubeVideoId(trimmed);
  if (ytId != null && ytId.isNotEmpty) {
    return 'https://www.youtube.com/embed/$ytId?autoplay=1&playsinline=1&controls=1&rel=0';
  }
  return trimmed;
}

class _WebStreamPlayerState extends State<WebStreamPlayer> {
  bool get _isMediaStream =>
      !widget.forceWebEmbed &&
      !widget.stream.isYouTube &&
      (widget.stream.isDirectMedia || _looksLikeMediaUrl(widget.stream.url));

  Widget? _cachedView;
  String? _cachedKey;

  late StreamStateCallback _onState = widget.onState;
  late ValueChanged<List<String>> _onQualities = widget.onQualities;
  late ValueChanged<String> _onQualityChanged = widget.onQualityChanged;
  late ValueChanged<double> _onAspectRatio = widget.onAspectRatio;
  late ValueChanged<String> _onError = widget.onError;
  late ValueChanged<bool>? _onFullscreenChanged = widget.onFullscreenChanged;

  @override
  void initState() {
    super.initState();
    widget.controller.useNative = false;
  }

  @override
  void didUpdateWidget(covariant WebStreamPlayer oldWidget) {
    super.didUpdateWidget(oldWidget);
    _onState = widget.onState;
    _onQualities = widget.onQualities;
    _onQualityChanged = widget.onQualityChanged;
    _onAspectRatio = widget.onAspectRatio;
    _onError = widget.onError;
    _onFullscreenChanged = widget.onFullscreenChanged;
    if (oldWidget.fitMode != widget.fitMode && _isMediaStream) {
      widget.controller.setFit(widget.fitMode);
    }
    if (oldWidget.stream.url.trim() != widget.stream.url.trim() ||
        oldWidget.forceWebEmbed != widget.forceWebEmbed) {
      _cachedView = null;
      _cachedKey = null;
    }
  }

  @override
  void dispose() {
    widget.controller.detachWeb();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final url = widget.stream.url.trim();
    if (url.isEmpty) {
      return const _PlayerMessage(
        icon: Icons.link_off_rounded,
        message: 'Kituo hiki hakina URL ya video.',
      );
    }

    if (!kIsWeb && defaultTargetPlatform == TargetPlatform.linux) {
      return const _PlayerMessage(
        icon: Icons.desktop_windows_rounded,
        message: 'Video player inafanya kazi kwenye Android, iOS na Chrome.',
      );
    }

    final cacheKey = '$url|${widget.forceWebEmbed}';
    if (_cachedView != null && _cachedKey == cacheKey) {
      return _cachedView!;
    }
    _cachedKey = cacheKey;
    _cachedView = RepaintBoundary(child: _buildWebView(url));
    return _cachedView!;
  }

  Widget _buildWebView(String url) {
    final resolvedUrl = _resolveUniversalEmbedUrl(url);
    final headers = widget.headers.isNotEmpty
        ? widget.headers
        : mergePlaybackHeaders(resolvedUrl);
    final rawUa = headerIgnoreCase(headers, 'user-agent');
    final userAgent = (rawUa == null || isLegacyDefaultUserAgent(rawUa))
        ? playbackChromeUserAgent
        : rawUa;

    final settings = InAppWebViewSettings(
      javaScriptEnabled: true,
      mediaPlaybackRequiresUserGesture: false,
      allowsInlineMediaPlayback: true,
      transparentBackground: false,
      disableContextMenu: true,
      supportZoom: false,
      useHybridComposition: true,
      allowsBackForwardNavigationGestures: false,
      iframeAllow:
          'accelerometer; autoplay; clipboard-write; encrypted-media; gyroscope; picture-in-picture; fullscreen',
      iframeAllowFullscreen: true,
      allowsLinkPreview: false,
      isInspectable: kDebugMode,
      mixedContentMode: MixedContentMode.MIXED_CONTENT_ALWAYS_ALLOW,
      allowContentAccess: true,
      allowFileAccess: true,
      domStorageEnabled: true,
      databaseEnabled: true,
      thirdPartyCookiesEnabled: true,
      hardwareAcceleration: true,
      preferredContentMode: UserPreferredContentMode.MOBILE,
      cacheEnabled: true,
      userAgent: userAgent,
      useShouldInterceptRequest: false,
    );

    final ytVideoId = extractYouTubeVideoId(url);
    final isYouTube = ytVideoId != null;

    final webView = InAppWebView(
      key: ValueKey('${_isMediaStream ? 'media' : isYouTube ? 'youtube' : 'embed'}|$url'),
      initialUrlRequest: (kIsWeb || (!_isMediaStream && !isYouTube))
          ? URLRequest(
              url: WebUri(resolvedUrl),
              headers: kIsWeb ? null : webViewLoadHeaders(headers, resolvedUrl),
            )
          : null,
      initialData: (!kIsWeb && isYouTube)
          ? InAppWebViewInitialData(
              data: _youtubeEmbedHtml(ytVideoId),
              baseUrl: WebUri('$_youtubeAppOrigin/'),
              historyUrl: WebUri('$_youtubeAppOrigin/'),
              mimeType: 'text/html',
              encoding: 'utf-8',
            )
          : (!kIsWeb && _isMediaStream)
              ? InAppWebViewInitialData(
                  data: _shakaHtml(widget.stream, headers),
                  baseUrl: WebUri(_documentBase(url, headers)),
                  historyUrl: WebUri(_documentBase(url, headers)),
                  mimeType: 'text/html',
                  encoding: 'utf-8',
                )
              : null,
      initialSettings: settings,
      onWebViewCreated: (controller) {
        widget.controller._web = controller;
        _bindHandlers(controller);
      },
      onEnterFullscreen: (controller) async {
        _onFullscreenChanged?.call(true);
        await SystemChrome.setPreferredOrientations(const [
          DeviceOrientation.landscapeLeft,
          DeviceOrientation.landscapeRight,
        ]);
        await SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
      },
      onExitFullscreen: (controller) async {
        _onFullscreenChanged?.call(false);
        await SystemChrome.setPreferredOrientations(const [
          DeviceOrientation.portraitUp,
        ]);
        await SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
      },
      onLoadStart: (_, _) {
        _onState(playing: false, buffering: true);
      },
      onLoadStop: (controller, loadedUrl) async {
        // Matches JamboPlus: immediately mark ready once the document finishes loading
        // so YouTube and HTML embeds are never stuck behind a spinner or killed by timeout.
        if (!_isMediaStream) {
          _onState(playing: true, buffering: false);
        }
      },
      onReceivedError: (_, request, error) {
        final isMain = request.isForMainFrame ?? true;
        if (isMain && !_isMediaStream) {
          _onError(error.description);
        }
      },
      onReceivedHttpError: (_, request, response) {
        final isMain = request.isForMainFrame ?? true;
        if (!isMain) return;
        final code = response.statusCode ?? 0;
        if (code == 403 && !isYouTube) {
          _onError('Seva ya stream imezuia ufikiaji (403).');
          return;
        }
        if (_isMediaStream && code >= 400) {
          _onError('HTTP $code — stream haipatikani.');
        }
      },
      onRenderProcessGone: (_, detail) {
        _onError('WebView renderer imezima, inajaribu tena...');
      },
      onConsoleMessage: (_, msg) {
        if (kDebugMode && msg.messageLevel == ConsoleMessageLevel.ERROR) {
          final text = msg.message;
          if (text.contains('grecaptcha') || text.contains('requestStorageAccess')) return;
          debugPrint('WebPlayer: $text');
        }
      },
    );

    return ColoredBox(color: Colors.black, child: webView);
  }

  void _bindHandlers(InAppWebViewController controller) {
    controller.addJavaScriptHandler(
      handlerName: 'playerState',
      callback: (args) {
        if (args.isEmpty || args.first is! Map) return null;
        final data = Map<String, dynamic>.from(args.first as Map);
        final isPlaying = data['playing'] as bool? ?? false;
        final isBuffering = isPlaying ? false : (data['buffering'] as bool? ?? false);
        _onState(
          playing: isPlaying,
          buffering: isBuffering,
          position: (data['position'] as num?)?.toDouble(),
          duration: (data['duration'] as num?)?.toDouble(),
        );
        return null;
      },
    );
    controller.addJavaScriptHandler(
      handlerName: 'playerTracks',
      callback: (args) {
        if (args.isEmpty || args.first is! Map) return null;
        final data = Map<String, dynamic>.from(args.first as Map);
        final qualities = (data['qualities'] as List<dynamic>? ?? const [])
            .map((e) => e.toString())
            .toList();
        if (qualities.isNotEmpty) _onQualities(qualities);
        final quality = data['activeQuality'] as String?;
        if (quality != null && quality.isNotEmpty) _onQualityChanged(quality);
        return null;
      },
    );
    controller.addJavaScriptHandler(
      handlerName: 'playerSize',
      callback: (args) {
        if (args.isEmpty || args.first is! Map) return null;
        final data = Map<String, dynamic>.from(args.first as Map);
        final w = (data['width'] as num?)?.toDouble() ?? 0;
        final h = (data['height'] as num?)?.toDouble() ?? 0;
        if (w > 0 && h > 0) _onAspectRatio(w / h);
        return null;
      },
    );
    controller.addJavaScriptHandler(
      handlerName: 'playerError',
      callback: (args) {
        _onError(args.isEmpty ? 'Video haikuweza kuchezwa.' : args.first.toString());
        return null;
      },
    );
  }

  String _shakaHtml(StreamInfo stream, Map<String, String> headers) {
    final rawStreamUrl = stream.url.trim();
    final sourceJson = jsonEncode(rawStreamUrl);
    const forbiddenXhr = {
      'referer',
      'origin',
      'user-agent',
      'host',
      'connection',
      'cookie',
      'content-length',
      'accept-encoding',
      'keep-alive',
    };
    final xhrHeaders = <String, String>{
      for (final e in headers.entries)
        if (!forbiddenXhr.contains(e.key.toLowerCase()) &&
            !e.key.toLowerCase().startsWith('sec-') &&
            e.value.trim().isNotEmpty)
          e.key: e.value.trim(),
    };
    final headersJson = jsonEncode(xhrHeaders);
    final clearKeys = <String, String>{};
    if (stream.drm != null && stream.drm!.type == 'clearkey') {
      for (final pair in stream.drm!.keys) {
        final kid = pair.kid.trim().replaceAll('-', '').toLowerCase();
        final key = pair.key.trim().replaceAll('-', '').toLowerCase();
        if (kid.isNotEmpty && key.isNotEmpty) {
          clearKeys[kid] = key;
        }
      }
    }
    final clearKeysJson = jsonEncode(clearKeys);
    final hasExplicitReferer =
        headerIgnoreCase(headers, 'referer') != null || headerIgnoreCase(headers, 'origin') != null;
    final referrerMeta = hasExplicitReferer ? 'unsafe-url' : 'no-referrer';
    final initialFit = switch (widget.fitMode) {
      'cover' => 'cover',
      'fill' => 'fill',
      _ => 'contain',
    };
    final initialQualityJson = jsonEncode(widget.initialQuality);

    return '''
<!doctype html>
<html>
<head>
  <meta charset="utf-8">
  <meta name="referrer" content="$referrerMeta">
  <meta name="viewport" content="width=device-width,initial-scale=1,maximum-scale=1,user-scalable=no">
  <style>
    html,body{margin:0;width:100%;height:100%;overflow:hidden;background:#000}
    video{position:fixed;inset:0;width:100vw;height:100vh;object-fit:$initialFit;object-position:center;background:#000;pointer-events:none}
  </style>
  <script src="https://cdnjs.cloudflare.com/ajax/libs/mux.js/6.0.1/mux.min.js"></script>
  <script src="https://cdn.jsdelivr.net/npm/shaka-player@4.16.12/dist/shaka-player.compiled.js"></script>
</head>
<body>
  <video id="video" autoplay playsinline webkit-playsinline muted poster=""></video>
  <script>
    const video = document.getElementById('video');
    let player = null;
    let lastStateAt = 0;
    let started = false;
    let initializing = false;
    let recoveries = 0;
    let recovering = false;
    let preferredLang = 'sw';
    let preferredQuality = $initialQualityJson;
    let isBuffering = true;
    const requestHeaders = $headersJson;

    function call(name, payload) {
      try {
        if (window.flutter_inappwebview) {
          window.flutter_inappwebview.callHandler(name, payload);
        }
      } catch (_) {}
    }
    window.mixmaxSetFit = function (fit) {
      video.style.objectFit = fit || 'contain';
    };
    function errorText(error) {
      if (!error) return 'Video haikuweza kuchezwa.';
      if (error.detail) error = error.detail;
      return error.message || ('Shaka error ' + (error.code || 'unknown'));
    }
    function emitState(force) {
      const now = Date.now();
      if (!force && now - lastStateAt < 700) return;
      lastStateAt = now;
      call('playerState', {
        playing: !video.paused && !video.ended,
        buffering: isBuffering,
        position: Number.isFinite(video.currentTime) ? video.currentTime : 0,
        duration: Number.isFinite(video.duration) ? video.duration : 0
      });
    }
    function trackHeight(track) {
      if (track && track.height) return track.height;
      const bw = track && track.bandwidth ? track.bandwidth : 0;
      if (bw <= 0) return 0;
      if (bw < 900000) return 360;
      if (bw < 1800000) return 480;
      if (bw < 3500000) return 720;
      return 1080;
    }
    function pickClosestTrack(tracks, targetHeight) {
      if (!tracks.length) return null;
      let exact = tracks.find(t => trackHeight(t) === targetHeight);
      if (exact) return exact;
      return tracks.slice().sort((a, b) =>
        Math.abs(trackHeight(a) - targetHeight) - Math.abs(trackHeight(b) - targetHeight)
      )[0];
    }
    function emitTracks() {
      if (!player) return;
      const tracks = player.getVariantTracks() || [];
      const heights = [...new Set(tracks.map(t => trackHeight(t)).filter(Boolean))].sort((a,b) => a-b);
      const qualities = heights.length ? [...heights.map(h => h + 'p'), 'Auto'] : ['Auto'];
      const active = tracks.find(t => t.active);
      const abr = player.getConfiguration().abr.enabled;
      const activeHeight = active ? trackHeight(active) + 'p' : preferredQuality;
      call('playerTracks', {
        qualities,
        activeQuality: abr ? 'Auto' : activeHeight
      });
    }
    async function unmutePlay() {
      try {
        video.muted = false;
        await video.play();
      } catch (_) {
        try { video.muted = true; await video.play(); } catch (__) {}
      }
    }
    function applyQuality(value) {
      if (!player) return false;
      preferredQuality = value || 'Auto';
      if (preferredQuality === 'Auto') {
        player.configure({
          abr: {
            enabled: true,
            restrictions: { maxHeight: Infinity, maxBandwidth: Infinity }
          }
        });
        return true;
      }
      if (preferredQuality === 'High') {
        const tracks = player.getVariantTracks() || [];
        if (!tracks.length) return false;
        const best = tracks.slice().sort((a,b) => trackHeight(b) - trackHeight(a))[0];
        player.configure({ abr: { enabled: false } });
        try { player.selectVariantTrack(best, false); } catch (_) {}
        return true;
      }
      const target = parseInt(preferredQuality, 10) || 480;
      player.configure({
        abr: { enabled: false, restrictions: { maxHeight: target } }
      });
      const tracks = player.getVariantTracks() || [];
      const chosen = pickClosestTrack(tracks, target);
      if (!chosen) return false;
      try { player.selectVariantTrack(chosen, false); } catch (_) { return false; }
      preferredQuality = trackHeight(chosen) + 'p';
      return true;
    }

    window.mixmaxPlayer = {
      play: () => unmutePlay(),
      pause: () => video.pause(),
      seek: value => {
        if (Number.isFinite(value) && Number.isFinite(video.duration)) video.currentTime = value;
      },
      setMuted: muted => { video.muted = !!muted; },
      setPlaybackRate: rate => { if (Number.isFinite(rate)) video.playbackRate = rate; },
      setQuality: value => {
        applyQuality(value);
        setTimeout(emitTracks, 150);
      },
      setLanguage: value => {
        preferredLang = (value === 'en') ? 'en' : 'sw';
        if (player) { try { player.selectAudioLanguage(preferredLang); } catch (_) {} }
      }
    };

    video.addEventListener('loadedmetadata', () => {
      if (video.videoWidth > 0 && video.videoHeight > 0) {
        call('playerSize', { width: video.videoWidth, height: video.videoHeight });
      }
    });
    video.addEventListener('waiting', () => { isBuffering = true; emitState(true); });
    video.addEventListener('playing', () => { isBuffering = false; recoveries = 0; emitState(true); });
    video.addEventListener('canplay', () => { isBuffering = false; emitState(true); });
    video.addEventListener('ended', () => {
      if (started && (!Number.isFinite(video.duration) || video.duration === Infinity)) {
        recoverLive('ended');
      } else {
        emitState(true);
      }
    });
    ['play','pause','seeking','seeked','timeupdate','durationchange']
      .forEach(name => video.addEventListener(name, () => emitState(name !== 'timeupdate')));

    function recoverLive(reason) {
      if (!player || recovering) return false;
      if (recoveries >= 4) return false;
      recoveries++;
      recovering = true;
      isBuffering = true;
      emitState(true);
      const delay = Math.min(recoveries * 1000, 3000);
      setTimeout(async () => {
        try {
          if (!player) return;
          await player.load($sourceJson);
          applyQuality(preferredQuality);
          await unmutePlay();
          isBuffering = false;
          emitState(true);
        } catch (err) {
          if (recoveries >= 4) {
            call('playerError', errorText(err));
          } else {
            recovering = false;
            recoverLive('retry');
            return;
          }
        }
        recovering = false;
      }, delay);
      return true;
    }

    function isAdaptiveUrl(url) {
      var u = String(url || '').toLowerCase().split('?')[0].split('#')[0];
      return u.endsWith('.m3u8') || u.endsWith('.m3u') || u.endsWith('.mpd') || u.indexOf('m3u8') !== -1;
    }

    async function loadNative() {
      video.removeAttribute('src');
      video.src = $sourceJson;
      video.load();
      await unmutePlay();
      isBuffering = false;
      emitState(true);
      started = true;
    }

    async function init() {
      if (started || initializing) return;
      initializing = true;
      try {
        if (typeof shaka === 'undefined') throw new Error('Shaka haikupakiwa');
        shaka.polyfill.installAll();
        if (!shaka.Player.isBrowserSupported()) throw new Error('Kifaa hiki hakitumii Shaka Player.');
        player = new shaka.Player();
        await player.attach(video);
        player.getNetworkingEngine().registerRequestFilter(function(type, request) {
          Object.keys(requestHeaders || {}).forEach(function(key) {
            var value = requestHeaders[key];
            if (value == null || value === '') return;
            try { request.headers[key] = String(value); } catch (e) {}
          });
          if (type === shaka.net.NetworkingEngine.RequestType.MANIFEST && !request.headers['Accept']) {
            request.headers['Accept'] = 'application/dash+xml,application/vnd.apple.mpegurl,*/*';
          }
        });
        player.addEventListener('error', event => {
          var detail = event && event.detail ? event.detail : event;
          var fatal = !detail || detail.severity === 2;
          if (!started && !isAdaptiveUrl($sourceJson)) {
            loadNative().catch(() => call('playerError', errorText(event)));
            return;
          }
          if (fatal) {
            if (started && recoverLive('shaka_error')) return;
            call('playerError', errorText(event));
          }
        });
        player.addEventListener('trackschanged', emitTracks);
        player.addEventListener('variantchanged', emitTracks);
        player.addEventListener('adaptation', emitTracks);
        player.addEventListener('buffering', event => {
          isBuffering = !!event.buffering;
          call('playerState', {
            playing: !video.paused,
            buffering: isBuffering,
            position: video.currentTime || 0,
            duration: Number.isFinite(video.duration) ? video.duration : 0
          });
        });
        player.configure({
          abr: { enabled: true },
          preferredAudioLanguage: 'sw',
          streaming: {
            bufferingGoal: 20,
            rebufferingGoal: 2,
            bufferBehind: 15,
            ignoreTextStreamFailures: true,
            stallEnabled: true,
            stallThreshold: 1.0,
            gapDetectionThreshold: 0.5,
            retryParameters: { maxAttempts: 8, baseDelay: 400, backoffFactor: 1.4, fuzzFactor: 0.5, timeout: 15000 }
          },
          manifest: {
            retryParameters: { maxAttempts: 8, baseDelay: 400, backoffFactor: 1.5, fuzzFactor: 0.5, timeout: 15000 }
          },
          drm: { clearKeys: $clearKeysJson }
        });
        await player.load($sourceJson);
        started = true;
        isBuffering = false;
        applyQuality(preferredQuality);
        emitTracks();
        emitState(true);
        await unmutePlay();
      } catch (error) {
        initializing = false;
        if (isAdaptiveUrl($sourceJson)) {
          call('playerError', errorText(error));
          return;
        }
        try {
          if (player) { try { await player.destroy(); } catch (_) {} player = null; }
          await loadNative();
        } catch (_) {
          call('playerError', errorText(error));
        }
      }
    }
    document.addEventListener('flutterInAppWebViewPlatformReady', init, {once:true});
    setTimeout(() => { if (!started && !initializing) init(); }, 400);
  </script>
</body>
</html>
''';
  }
}

bool _looksLikeMediaUrl(String raw) {
  final url = raw.trim().toLowerCase();
  if (url.isEmpty) return false;
  if (url.contains('player.php') ||
      url.contains('/embed/') ||
      url.contains('embed.php') ||
      (url.contains('/player/') && url.contains('.php'))) {
    return false;
  }
  final uri = Uri.tryParse(raw.trim());
  final path = (uri?.path ?? url).toLowerCase();
  if (path.endsWith('.m3u8') ||
      path.endsWith('.mpd') ||
      path.endsWith('.mp4') ||
      path.endsWith('.webm') ||
      path.endsWith('.mkv') ||
      path.endsWith('.ts') ||
      path.endsWith('.m4v')) {
    return true;
  }
  if (url.contains('m3u8') ||
      url.contains('mpd') ||
      url.contains('format=mp4') ||
      url.contains('type=hls') ||
      url.contains('type=dash')) {
    return true;
  }
  return false;
}

String _pageOrigin(String raw) {
  final uri = Uri.tryParse(raw.trim());
  if (uri == null || !uri.hasScheme || uri.host.isEmpty) {
    return 'https://localhost/';
  }
  final port = (uri.hasPort && uri.port != 80 && uri.port != 443) ? ':${uri.port}' : '';
  return '${uri.scheme}://${uri.host}$port/';
}

String _documentBase(String url, Map<String, String> headers) {
  final ref = headerIgnoreCase(headers, 'referer');
  if (ref != null) {
    final parsed = Uri.tryParse(ref);
    if (parsed != null && parsed.hasScheme && parsed.host.isNotEmpty) {
      return ref;
    }
  }
  final origin = headerIgnoreCase(headers, 'origin');
  if (origin != null) {
    final parsed = Uri.tryParse(origin);
    if (parsed != null && parsed.hasScheme && parsed.host.isNotEmpty) {
      return origin.endsWith('/') ? origin : '$origin/';
    }
  }
  return _pageOrigin(url);
}

class _PlayerMessage extends StatelessWidget {
  final IconData icon;
  final String message;

  const _PlayerMessage({required this.icon, required this.message});

  @override
  Widget build(BuildContext context) {
    return ColoredBox(
      color: Colors.black,
      child: Center(
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, color: Colors.white54, size: 44),
              const SizedBox(height: 12),
              Text(
                message,
                textAlign: TextAlign.center,
                style: const TextStyle(color: Colors.white70, fontSize: 14),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
