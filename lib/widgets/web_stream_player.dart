import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:webview_flutter/webview_flutter.dart';
import 'package:webview_flutter_android/webview_flutter_android.dart';

/// "Web player" engine: plays HLS / DASH / MP4 inside a WebView with Shaka Player
/// (MSE, built-in TS transmuxing), and plain files with the HTML5 <video> tag.
///
/// Headers work like the other engines, within what a browser allows:
/// - Referer / Origin: the page is loaded *at* the channel's Referer (or Origin) address, so the
///   browser sends them itself. With neither, the page sits on the stream's own site, which also
///   avoids cross-site (CORS) blocks.
/// - User-Agent: set on the WebView.
/// - Other headers (Authorization, tokens...): added to every manifest and segment request.
class WebStreamController {
  WebStreamController({
    required this.url,
    required this.isHls,
    required this.isDash,
    required Map<String, String> headers,
    required this.onChanged,
    required this.onStarted,
    required this.onError,
    this.bufferSeconds = 15,
    this.rebufferSeconds = 3,
    this.youTubeId,
  }) : headers = {for (final e in headers.entries) e.key: e.value} {
    _init();
  }

  final String url;
  final bool isHls, isDash;
  final Map<String, String> headers;
  final int bufferSeconds, rebufferSeconds;
  /// Set for YouTube links: the page then hosts YouTube's embedded (iframe) player instead.
  final String? youTubeId;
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

  /// Headers a browser won't let a page set; handled through the page address / user agent instead.
  static const _forbidden = {
    'referer', 'origin', 'user-agent', 'host', 'connection', 'cookie', 'content-length', 'accept-encoding',
    'accept-charset', 'keep-alive', 'te', 'trailer', 'transfer-encoding', 'upgrade', 'via', 'date',
  };

  String? _header(String name) {
    for (final e in headers.entries) {
      if (e.key.toLowerCase() == name) return e.value.trim();
    }
    return null;
  }

  static bool _isWeb(String? u) {
    final p = Uri.tryParse(u ?? '');
    return p != null && (p.scheme == 'http' || p.scheme == 'https') && p.host.isNotEmpty;
  }

  /// Where the page pretends to live: the Referer, else the Origin, else the stream's own site.
  String get _pageAddress {
    final ref = _header('referer');
    if (_isWeb(ref)) return ref!;
    final origin = _header('origin');
    if (_isWeb(origin)) return '${origin!.replaceAll(RegExp(r'/+$'), '')}/';
    final u = Uri.parse(url);
    return '${u.scheme}://${u.authority}/';
  }

  Future<void> _init() async {
    web = WebViewController()
      ..setJavaScriptMode(JavaScriptMode.unrestricted)
      ..setBackgroundColor(Colors.black)
      ..addJavaScriptChannel('MX', onMessageReceived: (m) => _onMessage(m.message));
    final ua = _header('user-agent');
    if (ua != null && ua.isNotEmpty) await web.setUserAgent(ua);
    final p = web.platform;
    if (p is AndroidWebViewController) {
      await p.setMediaPlaybackRequiresUserGesture(false); // autoplay with sound
      await p.setMixedContentMode(MixedContentMode.alwaysAllow); // https page, http stream
    }
    if (_closed) return;
    if (youTubeId != null) {
      // YouTube refuses to play (error 152/153) unless the embed has a real web origin / referrer.
      await web.loadHtmlString(_ytHtml(), baseUrl: _ytOrigin);
      return;
    }
    await web.loadHtmlString(_html(), baseUrl: _pageAddress);
  }

  String _html() {
    final cfg = jsonEncode({
      'url': url,
      'kind': (isHls || isDash) ? 'adaptive' : 'file',
      'mime': isDash ? 'application/dash+xml' : (isHls ? 'application/x-mpegurl' : null),
      'headers': {
        for (final e in headers.entries)
          if (!_forbidden.contains(e.key.toLowerCase()) && !e.key.toLowerCase().startsWith('sec-')) e.key: e.value,
      },
      'goal': bufferSeconds,
      'rebuffer': rebufferSeconds,
    }).replaceAll('</', r'<\/');
    return _page.replaceFirst('__CFG__', cfg);
  }

  static const _ytOrigin = 'https://mixmax.app';

  String _ytHtml() {
    final cfg = jsonEncode({'id': youTubeId, 'origin': _ytOrigin}).replaceAll('</', r'<\/');
    return _ytPage.replaceFirst('__CFG__', cfg);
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
              (id: (t['id'] as num?)?.toInt() ?? -1, w: (t['w'] as num?)?.toInt() ?? 0, h: (t['h'] as num?)?.toInt() ?? 0, b: (t['b'] as num?)?.toInt() ?? 0),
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

class WebStreamView extends StatelessWidget {
  const WebStreamView({super.key, required this.controller});
  final WebStreamController controller;

  @override
  Widget build(BuildContext context) => IgnorePointer(child: WebViewWidget(controller: controller.web));
}

const _page = r'''<!DOCTYPE html>
<html><head>
<meta name="viewport" content="width=device-width,initial-scale=1">
<meta name="referrer" content="unsafe-url">
<style>html,body{margin:0;height:100%;background:#000;overflow:hidden}video{width:100%;height:100%;object-fit:fill;background:#000}</style>
<script src="https://cdn.jsdelivr.net/npm/shaka-player@4/dist/shaka-player.compiled.js"></script>
</head><body>
<video id="v" autoplay playsinline></video>
<script>
const CFG = __CFG__;
const v = document.getElementById('v');
let P = null, last = 0;
function send(o){ try { MX.postMessage(JSON.stringify(o)); } catch (e) {} }
['playing','pause','waiting','canplay','ended'].forEach(n => v.addEventListener(n, () => send({e:n})));
v.addEventListener('timeupdate', () => {
  const now = Date.now();
  if (now - last > 500) { last = now; send({e:'time', t:v.currentTime, d:isFinite(v.duration) ? v.duration : 0}); }
});
v.addEventListener('loadedmetadata', () => send({e:'size', w:v.videoWidth, h:v.videoHeight}));
v.addEventListener('error', () => send({e:'error', msg:'video ' + (v.error && v.error.code)}));
function kick(){
  const p = v.play();
  if (p) p.catch(() => { v.muted = true; v.play().catch(() => {}); });
}
async function start(){
  try {
    if (CFG.kind === 'file' || !window.shaka) {
      if (CFG.kind !== 'file' && !window.shaka) throw new Error('player script not loaded');
      v.src = CFG.url;
    } else {
      shaka.polyfill.installAll();
      if (!shaka.Player.isBrowserSupported()) throw new Error('browser not supported');
      P = new shaka.Player();
      await P.attach(v);
      P.configure({
        streaming: { bufferingGoal: CFG.goal, rebufferingGoal: CFG.rebuffer, lowLatencyMode: false,
                     retryParameters: { maxAttempts: 3, baseDelay: 500 } },
        manifest: { retryParameters: { maxAttempts: 3, baseDelay: 500 } },
      });
      P.getNetworkingEngine().registerRequestFilter((type, req) => {
        for (const k in CFG.headers) req.headers[k] = CFG.headers[k];
      });
      P.addEventListener('error', ev => send({e:'error', msg:'shaka ' + (ev.detail && ev.detail.code)}));
      await P.load(CFG.url, null, CFG.mime || undefined);
      sendTracks();
      P.addEventListener('trackschanged', sendTracks);
    }
    kick();
  } catch (err) {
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
  P.selectVariantTrack(t, true);
}
function mxPlay(){ v.muted = false; kick(); }
function mxPause(){ v.pause(); }
function mxSeek(s){ v.currentTime = s; }
function mxStop(){ try { v.pause(); if (P) P.destroy(); v.removeAttribute('src'); v.load(); } catch (e) {} }
start();
</script>
</body></html>''';

/// YouTube's iframe player with its own buttons hidden: the app's controls drive it.
const _ytPage = r'''<!DOCTYPE html>
<html><head>
<meta name="viewport" content="width=device-width,initial-scale=1">
<meta name="referrer" content="strict-origin-when-cross-origin">
<style>html,body{margin:0;height:100%;background:#000;overflow:hidden}
#p,iframe{position:absolute;inset:0;width:100%;height:100%;border:0;pointer-events:none}</style>
</head><body>
<div id="p"></div>
<script>
const CFG = __CFG__;
let P = null, started = false;
function send(o){ try { MX.postMessage(JSON.stringify(o)); } catch (e) {} }
const errs = {2:'bad video id', 5:'html5 error', 100:'video not found', 101:'embedding not allowed', 150:'embedding not allowed', 152:'embed config', 153:'embed referrer'};
function onYouTubeIframeAPIReady(){
  P = new YT.Player('p', {
    videoId: CFG.id,
    width: '100%', height: '100%',
    playerVars: { autoplay: 1, controls: 0, playsinline: 1, rel: 0, fs: 0, iv_load_policy: 3, disablekb: 1,
                  modestbranding: 1, enablejsapi: 1, origin: CFG.origin, widget_referrer: CFG.origin },
    events: {
      onReady: () => { send({e:'size', w:16, h:9}); P.playVideo(); setTimeout(nudge, 1500); },
      onStateChange: ev => {
        const s = ev.data;
        if (s === 1) { started = true; send({e:'playing'}); }
        else if (s === 2) send({e:'pause'});
        else if (s === 0) send({e:'ended'});
        else if (s === 3) send({e:'waiting'});
      },
      onError: ev => send({e:'error', msg:'youtube ' + ev.data + ' ' + (errs[ev.data] || '')}),
    },
  });
  setInterval(() => {
    if (!P || !P.getCurrentTime) return;
    send({e:'time', t:P.getCurrentTime() || 0, d:P.getDuration() || 0});
  }, 500);
}
// Some WebViews block autoplay with sound: start muted, then unmute.
function nudge(){
  if (started || !P) return;
  try { P.mute(); P.playVideo(); setTimeout(() => { try { if (started) P.unMute(); } catch (e) {} }, 1200); } catch (e) {}
}
function mxPlay(){ if (P) { P.playVideo(); try { P.unMute(); } catch (e) {} } }
function mxPause(){ if (P) P.pauseVideo(); }
function mxSeek(s){ if (P) P.seekTo(s, true); }
function mxStop(){ try { if (P) P.stopVideo(); } catch (e) {} }
const tag = document.createElement('script');
tag.src = 'https://www.youtube.com/iframe_api';
tag.onerror = () => send({e:'error', msg:'youtube script not loaded'});
document.head.appendChild(tag);
</script>
</body></html>''';
