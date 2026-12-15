import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:webview_flutter/webview_flutter.dart';
import 'package:webview_flutter_android/webview_flutter_android.dart';

import '../player/playback_http_headers.dart';

/// In-app WebView playback engine supporting three modes:
/// 1. YouTube (`youTubeId != null`): embeds YouTube directly on `https://www.youtube.com`
///    with Hybrid Composition, Chrome Mobile UA, third-party cookies, and IFrame API bridge.
/// 2. Gateway / HTML embed (`isEmbedPage == true`): loads `.php` / `.html` / `/embed/`
///    pages directly with proper filtered headers and injects video-control hooks.
/// 3. Direct stream (`isHls` / `isDash` / file): runs Shaka Player + mux.js (with ClearKey
///    DRM support and HTML5 `<video>` fallback).
class WebStreamController {
  WebStreamController({
    required this.url,
    required this.isHls,
    required this.isDash,
    required Map<String, String> headers,
    required this.onChanged,
    required this.onStarted,
    required this.onError,
    this.bufferSeconds = 20,
    this.rebufferSeconds = 1,
    this.youTubeId,
    this.isEmbedPage = false,
    this.clearKeys = const {},
  }) : headers = {for (final e in headers.entries) e.key: e.value} {
    _init();
  }

  final String url;
  final bool isHls, isDash;
  final Map<String, String> headers;
  final int bufferSeconds, rebufferSeconds;
  /// Set for YouTube links: hosts YouTube's embedded iframe player.
  final String? youTubeId;
  /// True for remote HTML / PHP / embed pages (not direct media manifests).
  final bool isEmbedPage;
  /// Optional hex `kid -> key` pairs for ClearKey DRM in Shaka Player.
  final Map<String, String> clearKeys;
  final VoidCallback onChanged;
  final VoidCallback onStarted;
  final void Function(String reason) onError;

  late final WebViewController web;
  bool playing = false;
  bool buffering = false;
  Duration position = Duration.zero;
  Duration duration = Duration.zero;
  /// Video width / height once known (else null).
  double? aspect;
  /// Picture qualities in the stream (adaptive streams only): id, width, height, bitrate.
  List<({int id, int w, int h, int b})> tracks = const [];
  bool _started = false;
  bool _closed = false;

  /// Headers a browser won't let XHR/fetch set; handled via page address / User-Agent instead.
  static const _forbidden = {
    'referer', 'origin', 'user-agent', 'host', 'connection', 'cookie', 'content-length', 'accept-encoding',
    'accept-charset', 'keep-alive', 'te', 'trailer', 'transfer-encoding', 'upgrade', 'via', 'date',
  };

  static const _ytOrigin = 'https://www.youtube.com';

  String? _header(String name) => headerIgnoreCase(headers, name);

  static bool _isWeb(String? u) {
    final p = Uri.tryParse(u ?? '');
    return p != null && (p.scheme == 'http' || p.scheme == 'https') && p.host.isNotEmpty;
  }

  /// Where the Shaka page lives: explicit Referer, else Origin, else the stream's own site.
  String get _pageAddress {
    final ref = _header('referer');
    if (_isWeb(ref)) return ref!;
    final origin = _header('origin');
    if (_isWeb(origin)) return '${origin!.replaceAll(RegExp(r'/+$'), '')}/';
    final u = Uri.tryParse(url);
    if (u != null && u.hasScheme && u.host.isNotEmpty) {
      return '${u.scheme}://${u.authority}/';
    }
    return 'https://localhost/';
  }

  /// Whether the Shaka page should send Referer to stream hosts.
  bool get _hasExplicitReferer => _isWeb(_header('referer')) || _isWeb(_header('origin'));

  Future<void> _init() async {
    web = WebViewController()
      ..setJavaScriptMode(JavaScriptMode.unrestricted)
      ..setBackgroundColor(Colors.black)
      ..addJavaScriptChannel('MX', onMessageReceived: (m) => _onMessage(m.message))
      ..setNavigationDelegate(
        NavigationDelegate(
          onPageFinished: (_) {
            if (_closed) return;
            if (isEmbedPage) {
              _injectEmbedHelpers();
            }
          },
          onWebResourceError: (err) {
            if (_closed) return;
            if (err.isForMainFrame == true && (isEmbedPage || youTubeId != null)) {
              onError('webview ${err.errorCode}: ${err.description}');
            }
          },
          onHttpError: (err) {
            if (_closed) return;
            final code = err.response?.statusCode ?? 0;
            if (isEmbedPage && code >= 400) {
              onError('http $code');
            }
          },
        ),
      );

    // Always use a real Chrome Mobile User-Agent for YouTube so YouTube never serves
    // a broken/blank fallback page. For other streams use merged UA (defaults to Chrome).
    final rawUa = _header('user-agent');
    final ua = (youTubeId != null || isLegacyDefaultUserAgent(rawUa))
        ? playbackChromeUserAgent
        : rawUa!;
    await web.setUserAgent(ua);

    final platform = web.platform;
    if (platform is AndroidWebViewController) {
      await platform.setMediaPlaybackRequiresUserGesture(false); // autoplay with sound
      await platform.setMixedContentMode(MixedContentMode.alwaysAllow); // https page, http stream
      // Third-party cookies are required by YouTube embeds and many authenticated gateways.
      final cookiePlatform = WebViewCookieManager().platform;
      if (cookiePlatform is AndroidWebViewCookieManager) {
        await cookiePlatform.setAcceptThirdPartyCookies(platform, true);
      }
      if (kDebugMode) {
        await AndroidWebViewController.enableDebugging(true);
      }
    }

    if (_closed) return;

    if (youTubeId != null) {
      // Load on https://www.youtube.com so YouTube embed has a trusted first-party origin
      // and never fails with Error 152/153 or blank frames.
      await web.loadHtmlString(_ytHtml(), baseUrl: _ytOrigin);
      return;
    }

    if (isEmbedPage) {
      await web.loadRequest(Uri.parse(url), headers: webViewLoadHeaders(headers));
      return;
    }

    await web.loadHtmlString(_html(), baseUrl: _pageAddress);
  }

  Future<void> _injectEmbedHelpers() async {
    await _js(_embedHelperScript);
    if (!_started && !_closed) {
      _started = true;
      playing = true;
      buffering = false;
      onStarted();
      onChanged();
    }
  }

  String _html() {
    final cfg = jsonEncode({
      'url': url,
      'kind': (isHls || isDash) ? 'adaptive' : 'file',
      'mime': isDash ? 'application/dash+xml' : (isHls ? 'application/x-mpegurl' : null),
      'headers': {
        for (final e in headers.entries)
          if (!_forbidden.contains(e.key.toLowerCase()) && !e.key.toLowerCase().startsWith('sec-'))
            e.key: e.value,
      },
      'clearKeys': clearKeys,
      'goal': bufferSeconds,
      'rebuffer': rebufferSeconds,
    }).replaceAll('</', r'<\/');
    final referrerPolicy = _hasExplicitReferer ? 'unsafe-url' : 'no-referrer';
    return _page
        .replaceFirst('__REFERRER__', referrerPolicy)
        .replaceFirst('__CFG__', cfg);
  }

  String _ytHtml() {
    final id = Uri.encodeComponent(youTubeId!);
    final cfg = jsonEncode({'id': youTubeId, 'origin': _ytOrigin}).replaceAll('</', r'<\/');
    return _ytPage
        .replaceFirst('__YT_ID__', id)
        .replaceFirst('__CFG__', cfg);
  }

  void _onMessage(String raw) {
    if (_closed) return;
    Map<String, dynamic> m;
    try {
      m = jsonDecode(raw) as Map<String, dynamic>;
    } catch (_) {
      return;
    }
    switch (m['e']) {
      case 'playing':
        playing = true;
        buffering = false;
        if (!_started) {
          _started = true;
          onStarted();
        }
      case 'ready':
        // Iframe loaded and player is visible; clear loading spinner so the picture shows immediately.
        buffering = false;
        if (!_started) {
          _started = true;
          onStarted();
        }
      case 'pause':
      case 'ended':
        playing = false;
      case 'waiting':
        buffering = true;
      case 'canplay':
        buffering = false;
      case 'size':
        final w = (m['w'] as num?) ?? 0, h = (m['h'] as num?) ?? 0;
        if (w > 0 && h > 0) aspect = w / h;
      case 'time':
        position = Duration(milliseconds: (((m['t'] as num?) ?? 0) * 1000).round());
        duration = Duration(milliseconds: (((m['d'] as num?) ?? 0) * 1000).round());
      case 'tracks':
        tracks = [
          for (final t in (m['list'] as List? ?? const []))
            if (t is Map)
              (
                id: (t['id'] as num?)?.toInt() ?? -1,
                w: (t['w'] as num?)?.toInt() ?? 0,
                h: (t['h'] as num?)?.toInt() ?? 0,
                b: (t['b'] as num?)?.toInt() ?? 0,
              ),
        ];
      case 'error':
        onError('${m['msg'] ?? 'error'}');
        return;
    }
    onChanged();
  }

  Future<void> play() => _js('mxPlay()');
  Future<void> pause() => _js('mxPause()');
  Future<void> seekTo(Duration d) => _js('mxSeek(${d.inMilliseconds / 1000})');
  /// A track id from [tracks], or null for automatic.
  Future<void> setQuality(int? id) => _js('mxQuality(${id ?? -1})');

  Future<void> _js(String code) async {
    if (_closed) return;
    try {
      await web.runJavaScript(code);
    } catch (_) {/* page not ready yet */}
  }

  void close() {
    if (_closed) return;
    _js('mxStop()');
    _closed = true;
  }
}

/// Renders [WebStreamController] using Android Hybrid Composition so hardware-composited
/// video surfaces (YouTube iframes, MSE Shaka video, DRM) never render as a blank black screen.
class WebStreamView extends StatelessWidget {
  const WebStreamView({
    super.key,
    required this.controller,
    this.interactive = false,
  });

  final WebStreamController controller;
  final bool interactive;

  @override
  Widget build(BuildContext context) {
    PlatformWebViewWidgetCreationParams params = PlatformWebViewWidgetCreationParams(
      controller: controller.web.platform,
    );
    if (controller.web.platform is AndroidWebViewController) {
      params = AndroidWebViewWidgetCreationParams.fromPlatformWebViewWidgetCreationParams(
        params,
        displayWithHybridComposition: true,
      );
    }
    final view = WebViewWidget.fromPlatformCreationParams(params: params);
    return interactive ? view : IgnorePointer(child: view);
  }
}

const _page = r'''<!DOCTYPE html>
<html><head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width,initial-scale=1,maximum-scale=1,user-scalable=no">
<meta name="referrer" content="__REFERRER__">
<style>html,body{margin:0;width:100%;height:100%;background:#000;overflow:hidden}video{position:fixed;inset:0;width:100%;height:100%;object-fit:fill;background:#000}</style>
<script src="https://cdnjs.cloudflare.com/ajax/libs/mux.js/6.0.1/mux.min.js"></script>
<script src="https://cdn.jsdelivr.net/npm/shaka-player@4.16.12/dist/shaka-player.compiled.js"></script>
</head><body>
<video id="v" autoplay playsinline webkit-playsinline></video>
<script>
const CFG = __CFG__;
const v = document.getElementById('v');
let P = null, last = 0, started = false;
function send(o){ try { MX.postMessage(JSON.stringify(o)); } catch (e) {} }
['playing','pause','waiting','canplay','ended'].forEach(n => v.addEventListener(n, () => {
  if (n === 'playing') started = true;
  send({e:n});
}));
v.addEventListener('timeupdate', () => {
  const now = Date.now();
  if (now - last > 500) { last = now; send({e:'time', t:v.currentTime, d:isFinite(v.duration) ? v.duration : 0}); }
});
v.addEventListener('loadedmetadata', () => send({e:'size', w:v.videoWidth, h:v.videoHeight}));
v.addEventListener('error', () => send({e:'error', msg:'video ' + (v.error && v.error.code)}));
function kick(){
  const p = v.play();
  if (p) p.catch(() => { v.muted = true; v.play().then(() => { setTimeout(() => { try { v.muted = false; } catch (_) {} }, 900); }).catch(() => {}); });
}
async function loadNative(){
  v.removeAttribute('src');
  v.src = CFG.url;
  v.load();
  kick();
}
async function start(){
  try {
    if (CFG.kind === 'file' || !window.shaka) {
      if (CFG.kind !== 'file' && !window.shaka) throw new Error('player script not loaded');
      await loadNative();
    } else {
      shaka.polyfill.installAll();
      if (!shaka.Player.isBrowserSupported()) throw new Error('browser not supported');
      P = new shaka.Player();
      await P.attach(v);
      const shakaCfg = {
        streaming: {
          bufferingGoal: CFG.goal,
          rebufferingGoal: CFG.rebuffer,
          bufferBehind: 20,
          lowLatencyMode: false,
          stallEnabled: true,
          stallThreshold: 0.3,
          gapDetectionThreshold: 0.5,
          retryParameters: { maxAttempts: 6, baseDelay: 300, backoffFactor: 1.3, timeout: 15000 }
        },
        manifest: { retryParameters: { maxAttempts: 6, baseDelay: 400, backoffFactor: 1.4, timeout: 15000 } },
      };
      if (CFG.clearKeys && Object.keys(CFG.clearKeys).length > 0) {
        shakaCfg.drm = { clearKeys: CFG.clearKeys };
      }
      P.configure(shakaCfg);
      P.getNetworkingEngine().registerRequestFilter((type, req) => {
        for (const k in CFG.headers) {
          try { req.headers[k] = CFG.headers[k]; } catch (_) {}
        }
        if (type === shaka.net.NetworkingEngine.RequestType.MANIFEST && !req.headers['Accept']) {
          req.headers['Accept'] = 'application/dash+xml,application/vnd.apple.mpegurl,*/*';
        }
      });
      P.addEventListener('error', ev => {
        const d = ev && ev.detail ? ev.detail : ev;
        if (!started && CFG.kind === 'file') { loadNative().catch(() => {}); return; }
        if (!d || d.severity === 2) send({e:'error', msg:'shaka ' + (d && d.code)});
      });
      await P.load(CFG.url, null, CFG.mime || undefined);
      sendTracks();
      P.addEventListener('trackschanged', sendTracks);
      kick();
    }
  } catch (err) {
    if (CFG.kind !== 'adaptive') {
      try { if (P) { await P.destroy(); P = null; } await loadNative(); return; } catch (_) {}
    }
    send({e:'error', msg:String((err && (err.code || err.message)) || err)});
  }
}
function sendTracks(){
  if (!P) return;
  send({e:'tracks', list: P.getVariantTracks().filter(t => t.videoId != null || t.height)
    .map(t => ({id:t.id, w:t.width || 0, h:t.height || 0, b:t.videoBandwidth || t.bandwidth || 0}))});
}
function mxQuality(id){
  if (!P) return;
  if (id < 0) { P.configure({abr:{enabled:true}}); return; }
  const t = P.getVariantTracks().find(x => x.id === id);
  if (!t) return;
  P.configure({abr:{enabled:false}});
  P.selectVariantTrack(t, false);
}
function mxPlay(){ v.muted = false; kick(); }
function mxPause(){ v.pause(); }
function mxSeek(s){ v.currentTime = s; }
function mxStop(){ try { v.pause(); if (P) P.destroy(); v.removeAttribute('src'); v.load(); } catch (e) {} }
start();
</script>
</body></html>''';

/// YouTube's embedded player loaded on https://www.youtube.com so origin/referrer match
/// YouTube's embed requirements. Renders the iframe immediately for instant startup and
/// binds YT.Player + postMessage commands so MixMax controls work smoothly.
const _ytPage = r'''<!DOCTYPE html>
<html><head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width,initial-scale=1,maximum-scale=1,user-scalable=no">
<meta name="referrer" content="strict-origin-when-cross-origin">
<style>
*{margin:0;padding:0;box-sizing:border-box}
html,body{width:100%;height:100%;background:#000;overflow:hidden}
iframe{position:fixed;inset:0;width:100%;height:100%;border:0;display:block;background:#000}
</style>
</head><body>
<iframe
  id="ytplayer"
  type="text/html"
  width="100%"
  height="100%"
  src="https://www.youtube.com/embed/__YT_ID__?autoplay=1&playsinline=1&controls=0&rel=0&modestbranding=1&iv_load_policy=3&fs=0&disablekb=1&enablejsapi=1&origin=https%3A%2F%2Fwww.youtube.com"
  frameborder="0"
  referrerpolicy="strict-origin-when-cross-origin"
  allow="accelerometer; autoplay; clipboard-write; encrypted-media; gyroscope; picture-in-picture; web-share; fullscreen"
  allowfullscreen>
</iframe>
<script>
const CFG = __CFG__;
const frame = document.getElementById('ytplayer');
let P = null, started = false, errored = false, timeTimer = null;
function send(o){ try { MX.postMessage(JSON.stringify(o)); } catch (e) {} }
const errs = {2:'bad video id', 5:'html5 error', 100:'video not found', 101:'embedding not allowed', 150:'embedding not allowed', 152:'embed config', 153:'embed referrer'};

function ytCmd(func, args){
  try {
    frame.contentWindow.postMessage(JSON.stringify({event:'command', func:func, args:args || []}), '*');
  } catch (_) {}
}

function nudge(){
  if (started || errored) return;
  try {
    if (P && P.mute) { P.mute(); P.playVideo(); }
    else { ytCmd('mute'); ytCmd('playVideo'); }
    setTimeout(() => {
      try {
        if (started && P && P.unMute) P.unMute();
        else if (started) ytCmd('unMute');
      } catch (_) {}
    }, 1000);
  } catch (_) {}
}

frame.addEventListener('load', () => {
  send({e:'size', w:16, h:9});
  setTimeout(() => {
    if (!started && !errored) {
      if (P && P.playVideo) { try { P.playVideo(); } catch (_) {} }
      else { ytCmd('playVideo'); }
      setTimeout(nudge, 900);
    }
  }, 500);
  // Safety: never keep the app stuck behind a loading spinner if the iframe already rendered.
  setTimeout(() => {
    if (!started && !errored) send({e:'ready'});
  }, 2800);
});

window.onYouTubeIframeAPIReady = function(){
  try {
    P = new YT.Player('ytplayer', {
      events: {
        onReady: () => {
          send({e:'size', w:16, h:9});
          try { P.playVideo(); } catch (_) {}
          setTimeout(nudge, 1200);
        },
        onStateChange: ev => {
          const s = ev.data;
          if (s === 1) { started = true; send({e:'playing'}); }
          else if (s === 2) send({e:'pause'});
          else if (s === 0) send({e:'ended'});
          else if (s === 3) send({e:'waiting'});
        },
        onError: ev => {
          errored = true;
          send({e:'error', msg:'youtube ' + ev.data + ' ' + (errs[ev.data] || '')});
        },
      },
    });
    if (!timeTimer) {
      timeTimer = setInterval(() => {
        if (!P || !P.getCurrentTime) return;
        try { send({e:'time', t:P.getCurrentTime() || 0, d:P.getDuration() || 0}); } catch (_) {}
      }, 500);
    }
  } catch (_) {}
};

function mxPlay(){
  if (P && P.playVideo) { try { P.unMute(); P.playVideo(); } catch (_) {} }
  else { ytCmd('unMute'); ytCmd('playVideo'); }
}
function mxPause(){
  if (P && P.pauseVideo) { try { P.pauseVideo(); } catch (_) {} }
  else { ytCmd('pauseVideo'); }
}
function mxSeek(s){
  if (P && P.seekTo) { try { P.seekTo(s, true); } catch (_) {} }
  else { ytCmd('seekTo', [s, true]); }
}
function mxStop(){
  try { if (timeTimer) clearInterval(timeTimer); if (P && P.stopVideo) P.stopVideo(); frame.src = 'about:blank'; } catch (_) {}
}

const tag = document.createElement('script');
tag.src = 'https://www.youtube.com/iframe_api';
document.head.appendChild(tag);
</script>
</body></html>''';

/// Injected into remote HTML / PHP embed pages so embedded `<video>` / `<iframe>` fills
/// the viewport and responds to MixMax's play/pause/seek controls.
const _embedHelperScript = r'''(function(){
  if (window.__mxEmbedReady) return;
  window.__mxEmbedReady = true;
  function send(o){ try { MX.postMessage(JSON.stringify(o)); } catch (_) {} }
  var css = document.createElement('style');
  css.textContent = 'html,body{margin:0!important;padding:0!important;width:100%!important;height:100%!important;overflow:hidden!important;background:#000!important}' +
    'video,iframe,.video-js,#player,.player{position:fixed!important;inset:0!important;width:100%!important;height:100%!important;max-width:none!important;max-height:none!important;border:0!important;background:#000!important}' +
    'video{object-fit:contain!important}';
  document.documentElement.appendChild(css);
  function vid(){ return document.querySelector('video'); }
  window.mxPlay = function(){ var v = vid(); if (v) { try { v.muted = false; v.play(); } catch (_) {} } };
  window.mxPause = function(){ var v = vid(); if (v) { try { v.pause(); } catch (_) {} } };
  window.mxSeek = function(s){ var v = vid(); if (v && isFinite(s)) { try { v.currentTime = s; } catch (_) {} } };
  window.mxStop = function(){ var v = vid(); if (v) { try { v.pause(); } catch (_) {} } };
  var v = vid();
  if (v) {
    ['playing','pause','waiting','canplay','ended'].forEach(function(n){
      v.addEventListener(n, function(){ send({e:n}); });
    });
    v.addEventListener('loadedmetadata', function(){ send({e:'size', w:v.videoWidth, h:v.videoHeight}); });
    try { v.muted = false; var p = v.play(); if (p && p.catch) p.catch(function(){ v.muted = true; v.play().catch(function(){}); }); } catch (_) {}
  }
})();''';
