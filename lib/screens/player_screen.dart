import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import 'package:better_player_plus/better_player_plus.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:video_player/video_player.dart' as vp;
import 'package:wakelock_plus/wakelock_plus.dart';

import '../core/api.dart';
import '../core/format.dart';
import '../core/theme.dart';
import '../models/models.dart';
import '../player/playback_http_headers.dart';
import '../state/app_state.dart';
import '../widgets/common.dart';
import '../widgets/web_stream_player.dart';

class PlayerScreen extends StatefulWidget {
  const PlayerScreen({super.key, required this.channel});
  final Channel channel;

  @override
  State<PlayerScreen> createState() => _PlayerScreenState();
}

class _PlayerScreenState extends State<PlayerScreen> with WidgetsBindingObserver {
  /// ExoPlayer engine (quality switching, DRM).
  BetterPlayerController? _c;
  /// Basic engine (Flutter's own player), used when the admin picks it or ExoPlayer fails.
  vp.VideoPlayerController? _v;
  /// 'exo', 'webview', 'basic' or 'youtube': the engine playing right now.
  String _engine = 'exo';
  /// Web player engine (Shaka Player in a WebView).
  WebStreamController? _w;
  /// Engines to try for this stream, best first (PlayerEngines.orderFor), and the one in use.
  List<String> _order = const ['exo'];
  int _orderIdx = 0;

  StreamInfo? _stream;
  PlayerSettings _settings = const PlayerSettings();
  /// Variant the user picked in the player; null = automatic (or the default from Settings).
  BetterPlayerAsmsTrack? _track;
  bool _buffering = false;
  Timer? _qualityTimer;
  Timer? _startTimer;
  /// Bumped on every open, so callbacks from an old player are ignored.
  int _session = 0;

  bool _loading = true;
  String? _error;
  bool _needsSubscription = false;
  bool _youtubeEmbedBlocked = false;
  int _retries = 0;

  bool _locked = false;
  bool _controlsVisible = true;
  bool _fullscreen = false;

  /// Keeps the player itself alive when the layout switches between portrait and full screen,
  /// so rotating doesn't rebuild the video (faster, no black flash).
  final _videoKey = GlobalKey();
  /// contain | fit | fill | cover, one button cycles through them.
  late String _fit = context.read<AppState>().videoFit;
  String? _fitToast;
  Timer? _fitToastTimer;

  Fixture? _match;
  DateTime _matchFetchedAt = DateTime.now();

  Timer? _hideTimer;
  Timer? _matchTimer;
  Timer? _ticker;

  AppState get _state => context.read<AppState>();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    WakelockPlus.enable();
    _settings = context.read<AppState>().config.player;
    _load();
    _loadMatch();
    _matchTimer = Timer.periodic(const Duration(seconds: 30), (_) => _loadMatch());
    _ticker = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted && (_match != null || _v != null || _w != null)) setState(() {});
    });
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _hideTimer?.cancel();
    _matchTimer?.cancel();
    _ticker?.cancel();
    _qualityTimer?.cancel();
    _startTimer?.cancel();
    _fitToastTimer?.cancel();
    _closePlayers();
    WakelockPlus.disable();
    SystemChrome.setPreferredOrientations([DeviceOrientation.portraitUp]);
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState s) {
    if (s == AppLifecycleState.paused) _pause();
    if (s == AppLifecycleState.resumed && !_loading && _error == null) _play();
  }

  // ---------- Data ----------

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
      _needsSubscription = false;
    });
    try {
      final (stream, settings) = await _state.streamFor(widget.channel.id);
      _stream = stream;
      _settings = settings;
      _track = null;
      _retries = 0;
      // Admin's channel choice > user's Settings choice > admin default > best for the link type.
      _order = PlayerEngines.orderFor(stream, settings, _state.playerEngine);
      _orderIdx = 0;
      _engine = _order.first;
      await _open();
    } on ApiException catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _needsSubscription = e.needsSubscription;
        _error = e.message;
      });
    }
  }

  Map<String, String> _headers(StreamInfo s) => mergePlaybackHeaders(
        s.url,
        fromApi: s.headers.isEmpty ? null : s.headers,
        fallbackUserAgent: _settings.userAgent,
      );

  BetterPlayerDataSource _source(StreamInfo s) {
    final headers = _headers(s);
    BetterPlayerDrmConfiguration? drm;
    final d = s.drm;
    // Without a license link, Widevine channels play with just the headers (no DRM session).
    // ClearKey works only with keys: the player treats any license link as Widevine.
    if (d != null && d.type == 'widevine' && (d.licenseUrl ?? '').isNotEmpty) {
      drm = BetterPlayerDrmConfiguration(drmType: BetterPlayerDrmType.widevine, licenseUrl: d.licenseUrl, headers: headers);
    } else if (d != null && d.type == 'clearkey' && d.keys.isNotEmpty) {
      drm = BetterPlayerDrmConfiguration(
        drmType: BetterPlayerDrmType.clearKey,
        clearKey: BetterPlayerClearKeyUtils.generateKey({for (final k in d.keys) k.kid: k.key}),
      );
    }
    final st = _settings;
    return BetterPlayerDataSource.network(
      s.url,
      liveStream: st.liveStream,
      headers: headers,
      videoFormat: s.isDash ? BetterPlayerVideoFormat.dash : (s.isHls ? BetterPlayerVideoFormat.hls : null),
      drmConfiguration: drm,
      useAsmsTracks: true,
      useAsmsAudioTracks: true,
      useAsmsSubtitles: false,
      cacheConfiguration: const BetterPlayerCacheConfiguration(
        useCache: true,
        maxCacheSize: 150 * 1024 * 1024,
        maxCacheFileSize: 15 * 1024 * 1024,
      ),
      bufferingConfiguration: BetterPlayerBufferingConfiguration(
        minBufferMs: st.minBufferMs,
        maxBufferMs: st.maxBufferMs < st.minBufferMs ? st.minBufferMs : st.maxBufferMs,
        bufferForPlaybackMs: st.bufferForPlaybackMs,
        bufferForPlaybackAfterRebufferMs: st.bufferForPlaybackAfterRebufferMs,
      ),
    );
  }

  void _closePlayers() {
    final c = _c;
    final v = _v;
    _c = null;
    _v = null;
    c?.removeEventsListener(_onPlayerEvent);
    c?.dispose(forceDispose: true);
    v?.removeListener(_onBasicEvent);
    v?.dispose();
    final w = _w;
    _w = null;
    w?.close();
  }

  Future<void> _open() async {
    final src = _stream;
    if (src == null) return;
    final session = ++_session;
    _qualityTimer?.cancel();
    _startTimer?.cancel();
    setState(() {
      _closePlayers();
      _loading = true;
      _buffering = false;
      _error = null;
      _youtubeEmbedBlocked = false;
    });
    // No picture within the admin's start timeout counts as a failure (covers links that hang).
    _startTimer = Timer(Duration(seconds: _settings.startTimeoutSeconds), () {
      if (mounted && session == _session && _loading) _handleStreamError();
    });

    // YouTube links play in YouTube's embedded player; unresolved PHP/HTML gateways load as embed pages;
    // direct HLS/DASH/file streams run in Shaka Player inside the WebView.
    if (_engine == 'webview' || _engine == 'youtube') {
      final clearKeys = <String, String>{
        if (src.drm != null && src.drm!.type == 'clearkey')
          for (final k in src.drm!.keys)
            if (k.kid.isNotEmpty && k.key.isNotEmpty)
              k.kid.replaceAll('-', '').toLowerCase(): k.key.replaceAll('-', '').toLowerCase(),
      };
      late final WebStreamController w;
      w = WebStreamController(
        url: src.url,
        youTubeId: _engine == 'youtube' ? src.youTubeId : null,
        isEmbedPage: _engine == 'webview' && src.isGateway,
        isHls: src.isHls,
        isDash: src.isDash,
        headers: _headers(src),
        clearKeys: clearKeys,
        bufferSeconds: (_settings.minBufferMs / 1000).round().clamp(5, 60),
        rebufferSeconds: (_settings.bufferForPlaybackMs / 1000).ceil().clamp(1, 5),
        onChanged: () {
          if (mounted && session == _session) setState(() => _buffering = w.buffering);
        },
        onStarted: () {
          if (mounted && session == _session) {
            _started();
            _applyQuality();
          }
        },
        onError: (reason) {
          if (!mounted || session != _session) return;
          if (_engine == 'youtube' && (reason.contains(' 101 ') || reason.contains(' 150 '))) {
            _startTimer?.cancel();
            setState(() {
              _closePlayers();
              _loading = false;
              _youtubeEmbedBlocked = true;
              _error = 'Mmiliki wa video hii ya YouTube amezuia kuicheza ndani ya app nyingine.';
            });
            return;
          }
          _handleStreamError();
        },
      );
      setState(() => _w = w);
      return;
    }

    if (_engine == 'basic') {
      final v = vp.VideoPlayerController.networkUrl(
        Uri.parse(src.url),
        formatHint: src.isDash ? vp.VideoFormat.dash : (src.isHls ? vp.VideoFormat.hls : null),
        httpHeaders: _headers(src),
      );
      setState(() => _v = v);
      try {
        await v.initialize();
        if (!mounted || session != _session) return;
        v.addListener(_onBasicEvent);
        await v.play();
        _started();
      } catch (_) {
        if (mounted && session == _session) _handleStreamError();
      }
      return;
    }

    final c = BetterPlayerController(const BetterPlayerConfiguration(
      autoPlay: true,
      // The box around the player is sized for the chosen fit (see _videoLayer), so fill it.
      // expandToFill: false stops BetterPlayer from re-centring the video in its own 16:9 box,
      // which is what left black bars on the sides of a wide screen.
      fit: BoxFit.fill,
      aspectRatio: 16 / 9,
      expandToFill: false,
      handleLifecycle: false, // didChangeAppLifecycleState does this
      autoDispose: false,
      controlsConfiguration: BetterPlayerControlsConfiguration(showControls: false),
    ));
    c.addEventsListener(_onPlayerEvent);
    setState(() => _c = c);
    try {
      await c.setupDataSource(_source(src));
    } catch (_) {
      if (mounted && session == _session) _handleStreamError();
    }
  }

  void _started() {
    _startTimer?.cancel();
    setState(() {
      _loading = false;
      _retries = 0;
    });
    _scheduleHide();
  }

  void _onPlayerEvent(BetterPlayerEvent e) {
    if (!mounted) return;
    switch (e.betterPlayerEventType) {
      case BetterPlayerEventType.initialized:
        _started();
        _applyQuality();
      case BetterPlayerEventType.bufferingStart:
        setState(() => _buffering = true);
      case BetterPlayerEventType.bufferingEnd:
        setState(() => _buffering = false);
      case BetterPlayerEventType.exception:
        _c?.removeEventsListener(_onPlayerEvent);
        _handleStreamError();
      case BetterPlayerEventType.play:
      case BetterPlayerEventType.pause:
      case BetterPlayerEventType.changedTrack:
        setState(() {});
      default:
        break;
    }
  }

  void _onBasicEvent() {
    final v = _v;
    if (v == null || !mounted) return;
    if (v.value.hasError) {
      v.removeListener(_onBasicEvent);
      _handleStreamError();
      return;
    }
    if (v.value.isBuffering != _buffering) setState(() => _buffering = v.value.isBuffering);
  }

  /// HD/SD variants inside the stream, best first, one per height (or per bitrate when the
  /// stream doesn't say the picture size). From ExoPlayer or the web player; empty otherwise.
  List<BetterPlayerAsmsTrack> get _tracks {
    final all = <BetterPlayerAsmsTrack>[
      ...?_c?.betterPlayerAsmsTracks,
      for (final t in _w?.tracks ?? const <({int id, int w, int h, int b})>[])
        BetterPlayerAsmsTrack('${t.id}', t.w, t.h, t.b, 0, '', ''),
    ];
    final byKey = <String, BetterPlayerAsmsTrack>{};
    for (final t in all) {
      final h = t.height ?? 0, b = t.bitrate ?? 0;
      if (h <= 0 && b <= 0) continue; // the "default" placeholder track
      final key = h > 0 ? 'h$h' : 'b$b';
      final cur = byKey[key];
      if (cur == null || b > (cur.bitrate ?? 0)) byKey[key] = t;
    }
    final list = byKey.values.toList()
      ..sort((a, b) {
        final byH = (b.height ?? 0).compareTo(a.height ?? 0);
        return byH != 0 ? byH : (b.bitrate ?? 0).compareTo(a.bitrate ?? 0);
      });
    return list.length < 2 ? const [] : list;
  }

  /// Sends a quality choice (null = automatic) to whichever engine is playing.
  void _setPlayerTrack(BetterPlayerAsmsTrack? t) {
    if (_w != null) {
      _w!.setQuality(t == null ? null : int.tryParse(t.id ?? ''));
    } else if (_c != null) {
      _c!.setTrack(t ?? BetterPlayerAsmsTrack.defaultTrack());
    }
  }

  /// Starts on the user's default quality (Settings), or keeps the one they picked in this player.
  /// The variant list can arrive a moment after playback starts, so this retries for a few seconds.
  void _applyQuality() {
    _qualityTimer?.cancel();
    var tries = 0;
    void attempt() {
      if ((_c == null && _w == null) || !mounted) return;
      final tracks = _tracks;
      if (tracks.isEmpty) {
        if (++tries < 20) _qualityTimer = Timer(const Duration(milliseconds: 500), attempt);
        return;
      }
      final pick = _track != null ? _closest(tracks, _track!) : _forPref(tracks, _state.quality);
      if (pick != null) _setPlayerTrack(pick);
      setState(() {});
    }

    attempt();
  }

  BetterPlayerAsmsTrack? _forPref(List<BetterPlayerAsmsTrack> t, QualityPref q) => switch (q) {
        QualityPref.auto => null,
        QualityPref.high => t.first,
        QualityPref.low => t.last,
        QualityPref.medium => (t.first.height ?? 0) > 0
            ? t.firstWhere((x) => (x.height ?? 0) <= _settings.mediumMaxHeight, orElse: () => t.last)
            : t[t.length ~/ 2],
      };

  BetterPlayerAsmsTrack _closest(List<BetterPlayerAsmsTrack> t, BetterPlayerAsmsTrack want) {
    final byH = (want.height ?? 0) > 0;
    int gap(BetterPlayerAsmsTrack x) =>
        byH ? ((x.height ?? 0) - want.height!).abs() : ((x.bitrate ?? 0) - (want.bitrate ?? 0)).abs();
    return t.reduce((a, b) => gap(a) <= gap(b) ? a : b);
  }

  bool _sameTrack(BetterPlayerAsmsTrack a, BetterPlayerAsmsTrack b) =>
      (a.height ?? 0) > 0 ? a.height == b.height : a.bitrate == b.bitrate;

  String _trackLabel(BetterPlayerAsmsTrack t) =>
      (t.height ?? 0) > 0 ? '${t.height}p' : '${((t.bitrate ?? 0) / 1000).round()} kbps';

  String get _qualityLabel {
    if (_track != null) return _trackLabel(_track!);
    final pref = _state.quality;
    if (pref == QualityPref.auto || _tracks.isEmpty) return 'Auto';
    final p = _tracks.isEmpty ? null : _forPref(_tracks, pref);
    return p == null ? pref.label : _trackLabel(p);
  }

  /// On a failure, switches straight to the next engine in the order (no waiting), so a link one
  /// engine can't play starts quickly in another. When every engine has failed, starts over from
  /// the first one with growing delays (admin: retries / retryDelaySeconds), then shows the
  /// admin's message.
  void _handleStreamError() {
    if (!mounted) return;
    _startTimer?.cancel();
    final st = _settings;
    if (_orderIdx + 1 < _order.length) {
      _orderIdx++;
      _engine = _order[_orderIdx];
      _open();
      return;
    }
    if (_retries < st.retries) {
      _retries++;
      _orderIdx = 0;
      _engine = _order.first;
      final session = _session;
      Future.delayed(Duration(seconds: _retries * st.retryDelaySeconds), () {
        if (mounted && session == _session) _open();
      });
      setState(() {
        _closePlayers();
        _loading = true;
      });
      return;
    }
    setState(() {
      _closePlayers();
      _loading = false;
      _error = st.errorMessage;
    });
  }

  Future<void> _loadMatch() async {
    try {
      final m = await _state.liveMatch(widget.channel.id);
      if (!mounted) return;
      setState(() {
        _match = m;
        _matchFetchedAt = DateTime.now();
      });
    } catch (_) {/* overlay is optional */}
  }

  // ---------- Controls ----------

  void _scheduleHide() {
    _hideTimer?.cancel();
    _hideTimer = Timer(const Duration(seconds: 4), () {
      if (!mounted) return;
      // Keep them up while paused / loading; hide once it is playing (or when locked).
      if (_locked || (_playing && _error == null)) {
        setState(() => _controlsVisible = false);
      } else {
        _scheduleHide();
      }
    });
  }

  void _toggleControls() {
    if (_locked) {
      // Locked: a tap only flashes the unlock button.
      setState(() => _controlsVisible = true);
      _scheduleHide();
      return;
    }
    setState(() => _controlsVisible = !_controlsVisible);
    if (_controlsVisible) _scheduleHide();
  }

  /// Any button press keeps the controls up for another few seconds.
  VoidCallback _keep(VoidCallback f) => () {
        f();
        _scheduleHide();
      };

  /// Everything shown over the video after a tap: top bar, -10 / play / +10, progress bar and
  /// all option buttons. Used in portrait (compact) and full screen.
  Widget _controlsOverlay({required bool full}) {
    final show = _controlsVisible;
    final iconGap = full ? 36.0 : 26.0;
    return Stack(fit: StackFit.expand, children: [
      AnimatedOpacity(
        opacity: show && !_locked ? 1 : 0,
        duration: const Duration(milliseconds: 220),
        child: IgnorePointer(
          ignoring: !show || _locked,
          child: Container(
            decoration: const BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [Color(0xCC000000), Color(0x33000000), Color(0x33000000), Color(0xDD000000)],
                stops: [0, 0.3, 0.6, 1],
              ),
            ),
            child: SafeArea(
              top: full,
              bottom: full,
              left: full,
              right: full,
              child: Column(children: [
                if (full)
                  _header()
                else
                  Padding(
                    padding: const EdgeInsets.fromLTRB(10, 8, 6, 0),
                    child: Row(children: [
                      if (widget.channel.isLive) _liveBadge(),
                      const Spacer(),
                      _chip(Icons.high_quality_rounded, _qualityLabel, _keep(_chooseQuality)),
                      const SizedBox(width: 6),
                      _chip(Icons.smart_display_rounded, _engineLabel(_engine), _keep(_chooseEngine)),
                      const SizedBox(width: 2),
                      _smallIcon(Icons.lock_open_rounded, _toggleLock),
                    ]),
                  ),
                const Spacer(),
                Row(mainAxisAlignment: MainAxisAlignment.center, children: [
                  _roundIcon(Icons.replay_10, _keep(() => _seekBy(-10)), small: !full),
                  SizedBox(width: iconGap),
                  _roundIcon(_playing ? Icons.pause : Icons.play_arrow, _keep(_togglePlay), big: full),
                  SizedBox(width: iconGap),
                  _roundIcon(Icons.forward_10, _keep(() => _seekBy(10)), small: !full),
                ]),
                const Spacer(),
                if (full)
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 12),
                    child: Row(children: [
                      _chip(Icons.high_quality_rounded, _qualityLabel, _keep(_chooseQuality)),
                      const SizedBox(width: 8),
                      _chip(Icons.smart_display_rounded, _engineLabel(_engine), _keep(_chooseEngine)),
                      const SizedBox(width: 8),
                      _chip(_fitIcons[_fit]!, _fitShort[_fit]!, _cycleFit),
                    ]),
                  ),
                _progressBar(overlay: true),
              ]),
            ),
          ),
        ),
      ),
      if (_locked)
        Positioned(
          top: full ? 16 : 8,
          right: full ? 16 : 8,
          child: SafeArea(
            child: AnimatedOpacity(
              opacity: show ? 1 : 0,
              duration: const Duration(milliseconds: 220),
              child: IgnorePointer(ignoring: !show, child: _lockButton()),
            ),
          ),
        ),
    ]);
  }

  Widget _liveBadge() => Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
        decoration: BoxDecoration(color: MX.live, borderRadius: BorderRadius.circular(5)),
        child: const Text('LIVE', style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w800, letterSpacing: 0.5)),
      );

  Widget _chip(IconData icon, String label, VoidCallback onTap) => Material(
        color: const Color(0x66000000),
        shape: StadiumBorder(side: BorderSide(color: Colors.white.withAlpha(50))),
        child: InkWell(
          customBorder: const StadiumBorder(),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              Icon(icon, size: 16),
              const SizedBox(width: 5),
              Text(label, style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600)),
            ]),
          ),
        ),
      );

  Widget _smallIcon(IconData icon, VoidCallback onTap) => IconButton(
        visualDensity: VisualDensity.compact,
        iconSize: 22,
        icon: Icon(icon),
        onPressed: onTap,
      );

  // Engine-neutral controls.
  bool get _hasPlayer => _c != null || _v != null || _w != null;
  bool get _playing => _w != null
      ? _w!.playing
          : (_v != null ? _v!.value.isPlaying : (_c?.isPlaying() ?? false));
  Duration get _position => _w != null
      ? _w!.position
          : (_v?.value.position ?? _c?.videoPlayerController?.value.position ?? Duration.zero);
  Duration get _duration => _w != null
      ? _w!.duration
          : (_v?.value.duration ?? _c?.videoPlayerController?.value.duration ?? Duration.zero);
  void _play() {
    if (_w != null) {
      _w!.play();
    } else if (_v != null) {
      _v!.play();
    } else {
      _c?.play();
    }
  }

  void _pause() {
    if (_w != null) {
      _w!.pause();
    } else if (_v != null) {
      _v!.pause();
    } else {
      _c?.pause();
    }
  }

  Future<void> _seekTo(Duration d) async {
    if (_w != null) return _w!.seekTo(d);
    _v != null ? await _v!.seekTo(d) : await _c?.seekTo(d);
  }

  void _togglePlay() {
    // Nothing playing (failed or never started): the play button starts the channel again.
    if (_error != null || !_hasPlayer) {
      _retries = 0;
      _state.forgetStream(widget.channel.id);
      _load();
      return;
    }
    // Still starting (e.g. the video loaded but didn't autoplay): push it to play.
    if (_loading || !_playing) {
      _play();
      setState(() {});
      _scheduleHide();
      return;
    }
    _pause();
    setState(() {});
    _scheduleHide();
  }

  Future<void> _seekBy(int seconds) async {
    if (!_hasPlayer) return;
    var target = _position + Duration(seconds: seconds);
    if (target < Duration.zero) target = Duration.zero;
    final d = _duration;
    if (d > Duration.zero && target > d) target = d;
    await _seekTo(target);
    _scheduleHide();
  }

  Future<void> _setFullscreen(bool on) async {
    HapticFeedback.selectionClick();
    // Rotate and switch system bars together (not one after the other) for a quicker turn.
    final system = on
        ? Future.wait([
            SystemChrome.setPreferredOrientations([DeviceOrientation.landscapeLeft, DeviceOrientation.landscapeRight]),
            SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky),
          ])
        : Future.wait([
            SystemChrome.setPreferredOrientations([DeviceOrientation.portraitUp]),
            SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge),
          ]);
    setState(() {
      _fullscreen = on;
      _controlsVisible = true;
    });
    await system;
    _scheduleHide();
  }

  // ---------- Picture fit ----------

  static const _fits = ['contain', 'fit', 'fill', 'cover'];
  static const _fitLabels = {
    'contain': 'Kawaida · picha nzima',
    'fit': 'Fit · jaza zaidi',
    'fill': 'Stretch · vuta kujaza skrini',
    'cover': 'Full · jaza skrini (zoom)',
  };
  static const _fitShort = {'contain': 'Kawaida', 'fit': 'Fit', 'fill': 'Stretch', 'cover': 'Full'};
  static const _fitIcons = {
    'contain': Icons.fit_screen_rounded,
    'fit': Icons.aspect_ratio_rounded,
    'fill': Icons.open_in_full_rounded,
    'cover': Icons.zoom_out_map_rounded,
  };

  void _cycleFit() {
    final next = _fits[(_fits.indexOf(_fit) + 1) % _fits.length];
    HapticFeedback.selectionClick();
    _fitToastTimer?.cancel();
    setState(() {
      _fit = next;
      _fitToast = _fitLabels[next];
    });
    _state.setVideoFit(next);
    _fitToastTimer = Timer(const Duration(milliseconds: 1300), () {
      if (mounted) setState(() => _fitToast = null);
    });
    _scheduleHide();
  }

  /// Width / height of the picture itself (16:9 until the player knows).
  double get _videoAspect {
    double? a;
    if (_c != null) {
      final sz = _c!.videoPlayerController?.value.size;
      if (sz != null && sz.width > 0 && sz.height > 0) a = sz.width / sz.height;
    } else if (_v != null && _v!.value.isInitialized) {
      a = _v!.value.aspectRatio;
    } else if (_w != null) {
      a = _w!.aspect;
    }
    return (a == null || !a.isFinite || a < 0.3 || a > 4) ? 16 / 9 : a;
  }

  /// Size of the picture in a W x H area for the current fit:
  /// contain = whole picture, cover = fills (crops edges), fit = halfway between, fill = stretched.
  Size _fitSize(double w, double h) {
    final ar = _videoAspect;
    final contain = (w / h > ar) ? Size(h * ar, h) : Size(w, w / ar);
    final cover = (w / h > ar) ? Size(w, w / ar) : Size(h * ar, h);
    return switch (_fit) {
      'fill' => Size(w, h),
      'cover' => cover,
      'fit' => Size((contain.width + cover.width) / 2, (contain.height + cover.height) / 2),
      _ => contain,
    };
  }

  /// The player, sized and clipped for the chosen fit. Kept under one GlobalKey (see _videoKey).
  Widget _videoLayer() => LayoutBuilder(builder: (context, box) {
        final s = _fitSize(box.maxWidth, box.maxHeight);
        Widget? player;
        if (_c != null) {
          // Tight size below + fit: fill + expandToFill: false = ExoPlayer fills exactly this box.
          player = BetterPlayer(controller: _c!);
        } else if (_w != null) {
          player = WebStreamView(
            key: ValueKey(_w),
            controller: _w!,
            interactive: _engine == 'webview' && (_stream?.isGateway ?? false),
          );
        } else if (_v != null && _v!.value.isInitialized) {
          player = vp.VideoPlayer(_v!);
        }
        if (player == null) return const SizedBox.expand();
        if (_w != null && _fit == 'contain') {
          return Center(
            child: SizedBox(width: s.width, height: s.height, child: player),
          );
        }
        return ClipRect(
          child: OverflowBox(
            minWidth: s.width,
            maxWidth: s.width,
            minHeight: s.height,
            maxHeight: s.height,
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 220),
              curve: Curves.easeOutCubic,
              width: s.width,
              height: s.height,
              child: player,
            ),
          ),
        );
      });

  void _toggleLock() {
    setState(() {
      _locked = !_locked;
      _controlsVisible = !_locked;
    });
    showSnack(context, _locked ? 'Skrini imefungwa' : 'Skrini imefunguliwa');
    _scheduleHide();
  }

  void _chooseQuality() {
    final tracks = _tracks;
    if (!_hasPlayer) return;
    if (tracks.isEmpty) {
      final s = _stream;
      final adaptive = s != null && (s.isHls || s.isDash);
      showSnack(
        context,
        _engine == 'youtube'
            ? 'YouTube huchagua ubora wenyewe kulingana na mtandao wako'
            : _loading
                ? 'Subiri video ianze, kisha chagua ubora'
                : (_engine == 'basic' && adaptive)
                    ? 'Badilisha Player kuwa ExoPlayer au Web ili kuchagua ubora'
                    : 'Kituo hiki kina ubora mmoja tu',
      );
      return;
    }
    final autoOn = _track == null && _state.quality == QualityPref.auto;
    void pick(BetterPlayerAsmsTrack? t) {
      Navigator.pop(context);
      setState(() => _track = t);
      _setPlayerTrack(t);
      showSnack(context, t == null ? 'Ubora: Auto' : 'Ubora: ${_trackLabel(t)}');
    }

    Widget tile(String title, String? sub, bool on, VoidCallback onTap) => ListTile(
          leading: Icon(on ? Icons.radio_button_checked : Icons.radio_button_off, color: MX.orange),
          title: Text(title, style: const TextStyle(fontWeight: FontWeight.w500)),
          subtitle: sub == null ? null : Text(sub, style: const TextStyle(fontSize: 12, color: MX.textDim)),
          onTap: onTap,
        );
    final current = _track ?? (_state.quality == QualityPref.auto ? null : _forPref(tracks, _state.quality));
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      builder: (ctx) => SafeArea(
        child: ConstrainedBox(
          constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(ctx).height * 0.7),
          child: ListView(shrinkWrap: true, children: [
            const Padding(
              padding: EdgeInsets.only(bottom: 4),
              child: Text('Ubora wa Picha', textAlign: TextAlign.center, style: TextStyle(fontSize: 18, fontWeight: FontWeight.w500)),
            ),
            tile('Auto', 'Inabadilika kulingana na mtandao', autoOn, () => pick(null)),
            for (final t in tracks)
              tile(
                _trackLabel(t),
                [if ((t.height ?? 0) >= 720) 'HD', if (t.bitrate != null && t.bitrate! > 0) '${(t.bitrate! / 1e6).toStringAsFixed(1)} Mbps'].join(' · '),
                !autoOn && current != null && _sameTrack(current, t),
                () => pick(t),
              ),
            const Padding(
              padding: EdgeInsets.fromLTRB(16, 4, 16, 12),
              child: Text('Ubora wa kuanzia kila kituo unaubadilisha kwenye Settings.', textAlign: TextAlign.center, style: TextStyle(fontSize: 12, color: MX.textDim)),
            ),
          ]),
        ),
      ),
    );
  }

  // ---------- Progress model ----------

  /// For a live match: match clock (from backend minute + time since fetch) out of 90:00.
  /// For VOD/DVR streams: player position out of duration. Otherwise: pure live.
  ({Duration pos, Duration total, bool seekable, bool live}) _progress() {
    final m = _match;
    if (m != null && m.isLive) {
      final base = int.tryParse((m.minute ?? '').replaceAll(RegExp(r'[^0-9]'), ''));
      Duration clock;
      if (base != null) {
        clock = Duration(minutes: base) + DateTime.now().difference(_matchFetchedAt);
      } else {
        clock = DateTime.now().difference(m.kickoffAt);
      }
      if (clock.isNegative) clock = Duration.zero;
      return (pos: clock, total: const Duration(minutes: 90), seekable: false, live: true);
    }
    final d = _duration;
    if (_hasPlayer && d > Duration.zero && d < const Duration(hours: 12)) {
      return (pos: _position, total: d, seekable: true, live: false);
    }
    return (pos: Duration.zero, total: Duration.zero, seekable: false, live: true);
  }

  // ---------- UI ----------

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: !_locked && !_fullscreen,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) return;
        if (_locked) {
          showSnack(context, 'Fungua skrini kwanza (kitufe cha kufuli)');
        } else if (_fullscreen) {
          _setFullscreen(false);
        }
      },
      child: Scaffold(
        backgroundColor: Colors.black,
        // While the screen is turning, the size can be landscape before _fullscreen catches up
        // (or the other way round). Pick the layout by the real shape so nothing overflows.
        body: (_fullscreen || MediaQuery.sizeOf(context).aspectRatio > 1.2) ? _buildFullscreen() : _buildPortrait(),
      ),
    );
  }

  Widget _buildPortrait() {
    return SafeArea(
      child: Column(children: [
        _header(),
        AspectRatio(
          aspectRatio: 16 / 9,
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: _toggleControls,
            child: Stack(fit: StackFit.expand, children: [
              _videoArea(),
              _controlsOverlay(full: false),
            ]),
          ),
        ),
        Expanded(
          child: IgnorePointer(
            ignoring: _locked,
            child: AnimatedOpacity(
              opacity: _locked ? 0.35 : 1,
              duration: const Duration(milliseconds: 200),
              child: Column(children: [
                _actionRow(),
                const Divider(height: 1, color: MX.border),
                Expanded(child: _otherChannels()),
              ]),
            ),
          ),
        ),
      ]),
    );
  }

  Widget _buildFullscreen() {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: _toggleControls,
      child: Stack(fit: StackFit.expand, children: [
        _videoArea(),
        _controlsOverlay(full: true),
      ]),
    );
  }

  Widget _roundIcon(IconData icon, VoidCallback onTap, {bool big = false, bool small = false}) => Material(
        color: Colors.black45,
        shape: const CircleBorder(),
        child: InkWell(
          customBorder: const CircleBorder(),
          onTap: onTap,
          child: Padding(
            padding: EdgeInsets.all(big ? 14 : (small ? 8 : 10)),
            child: Icon(icon, size: big ? 46 : (small ? 26 : 32)),
          ),
        ),
      );

  Widget _lockButton() => Material(
        color: _locked ? MX.orange : const Color(0x33FFFFFF),
        shape: const CircleBorder(),
        child: InkWell(
          customBorder: const CircleBorder(),
          onTap: _toggleLock,
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Icon(_locked ? Icons.lock : Icons.lock_open_rounded, size: 26),
          ),
        ),
      );

  Widget _header() {
    final ch = widget.channel;
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 8, 14, 10),
      child: Row(children: [
        IconButton(
          icon: const Icon(Icons.arrow_back_ios_new, size: 26),
          onPressed: _locked ? null : () => _fullscreen ? _setFullscreen(false) : Navigator.maybePop(context),
        ),
        Container(
          width: 48,
          height: 48,
          padding: const EdgeInsets.all(5),
          decoration: BoxDecoration(color: MX.surface2, borderRadius: BorderRadius.circular(10)),
          child: Center(child: ChannelLogo(channel: ch, height: 32)),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(ch.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w600)),
            if (ch.isLive)
              Row(children: [
                Container(width: 8, height: 8, decoration: const BoxDecoration(color: MX.live, shape: BoxShape.circle)),
                const SizedBox(width: 6),
                const Text('LIVE', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w500, color: MX.textDim)),
              ]),
          ]),
        ),
        if (!_locked || !_fullscreen) _lockButton(),
      ]),
    );
  }

  Widget _videoArea() {
    return Container(
      color: Colors.black,
      child: Stack(fit: StackFit.expand, children: [
        RepaintBoundary(child: KeyedSubtree(key: _videoKey, child: _videoLayer())),
        // Name of the fit just picked, fades out.
        Positioned(
          top: 14,
          left: 0,
          right: 0,
          child: IgnorePointer(
            child: Center(
              child: AnimatedOpacity(
                opacity: _fitToast == null ? 0 : 1,
                duration: const Duration(milliseconds: 200),
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
                  decoration: BoxDecoration(color: Colors.black.withAlpha(170), borderRadius: BorderRadius.circular(20)),
                  child: Row(mainAxisSize: MainAxisSize.min, children: [
                    Icon(_fitIcons[_fit], size: 16, color: MX.orange),
                    const SizedBox(width: 6),
                    Text(_fitToast ?? '', style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
                  ]),
                ),
              ),
            ),
          ),
        ),
        if (_settings.notice.trim().isNotEmpty && _error == null)
          Positioned(
            left: 8,
            right: 8,
            bottom: 8,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              decoration: BoxDecoration(color: Colors.black.withAlpha(170), borderRadius: BorderRadius.circular(8)),
              child: Text(_settings.notice.trim(), textAlign: TextAlign.center, style: const TextStyle(fontSize: 12.5)),
            ),
          ),
        if (_match != null && _match!.isLive) Positioned(left: 10, top: 10, child: _scoreBug(_match!)),
        if (_error != null) _errorOverlay(),
        if (_error == null && (_loading || _buffering))
          const Center(child: CircularProgressIndicator(color: MX.orange)),
      ]),
    );
  }

  Widget _scoreBug(Fixture m) {
    final p = _progress();
    Widget box(String t, Color bg, {Color fg = Colors.white}) => Container(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
          color: bg,
          child: Text(t, style: TextStyle(color: fg, fontWeight: FontWeight.w500, fontSize: 13)),
        );
    return Row(mainAxisSize: MainAxisSize.min, children: [
      const Icon(Icons.sports_soccer, size: 20, color: Colors.white),
      const SizedBox(width: 4),
      box(m.home.code, const Color(0xFF0B1F6B)),
      box('${m.homeScore ?? 0} - ${m.awayScore ?? 0}', const Color(0xFF111111)),
      box(m.away.code, const Color(0xFF0B1F6B)),
      box(Fmt.clock(p.pos), Colors.white, fg: Colors.black),
    ]);
  }

  Widget _errorOverlay() {
    return Container(
      color: Colors.black87,
      padding: const EdgeInsets.all(20),
      child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
        Icon(_needsSubscription ? Icons.lock_rounded : Icons.error_outline, color: MX.orange, size: 42),
        const SizedBox(height: 10),
        Text(_error!, textAlign: TextAlign.center, style: const TextStyle(fontSize: 15)),
        const SizedBox(height: 14),
        if (_youtubeEmbedBlocked && _stream != null)
          ElevatedButton.icon(
            onPressed: () => launchUrl(Uri.parse(_stream!.url), mode: LaunchMode.externalApplication),
            icon: const Icon(Icons.open_in_new_rounded, size: 18),
            label: const Text('Fungua kwenye YouTube'),
          )
        else
          ElevatedButton(
            onPressed: () {
              if (_needsSubscription) {
                final state = _state;
                Navigator.of(context).popUntil((r) => r.isFirst);
                state.goToPayments();
              } else {
                _retries = 0;
                _state.forgetStream(widget.channel.id); // pick up a link the admin just fixed
                _load();
              }
            },
            child: Text(_needsSubscription ? 'Lipia Kifurushi' : 'Jaribu Tena'),
          ),
      ]),
    );
  }

  Widget _progressBar({bool overlay = false}) {
    final p = _progress();
    final playing = _playing;
    final totalMs = p.total.inMilliseconds;
    final value = totalMs > 0 ? (p.pos.inMilliseconds / totalMs).clamp(0.0, 1.0) : 1.0;

    return Container(
      color: overlay ? Colors.transparent : const Color(0xFF0E0E10),
      padding: EdgeInsets.fromLTRB(6, overlay ? 0 : 4, 6, overlay ? 0 : 4),
      child: Row(children: [
        IconButton(iconSize: 28, icon: Icon(playing ? Icons.pause_rounded : Icons.play_arrow_rounded), onPressed: _keep(_togglePlay)),
        Expanded(
          child: SliderTheme(
            data: SliderTheme.of(context).copyWith(
              trackHeight: 4,
              activeTrackColor: MX.orange,
              inactiveTrackColor: const Color(0xFF555555),
              thumbColor: Colors.white,
              overlayShape: SliderComponentShape.noOverlay,
              thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 7),
            ),
            child: Slider(
              value: value.toDouble(),
              onChanged: p.seekable
                  ? (v) => _seekTo(Duration(milliseconds: (v * totalMs).round()))
                  : (_) {},
            ),
          ),
        ),
        const SizedBox(width: 6),
        Text(
          totalMs > 0 ? '${Fmt.clock(p.pos)} / ${Fmt.clock(p.total)}' : 'LIVE',
          style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w500),
        ),
        IconButton(
          iconSize: 22,
          tooltip: 'Ukubwa wa picha',
          icon: Icon(_fitIcons[_fit]),
          onPressed: _cycleFit,
        ),
        IconButton(
          iconSize: 24,
          icon: Icon(_fullscreen ? Icons.fullscreen_exit : Icons.fullscreen),
          onPressed: () => _setFullscreen(!_fullscreen && MediaQuery.sizeOf(context).aspectRatio <= 1.2),
        ),
      ]),
    );
  }

  Widget _actionRow() {
    Widget item(IconData icon, String label, VoidCallback onTap) => Expanded(
          child: InkWell(
            onTap: onTap,
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 10),
              child: Column(children: [
                Icon(icon, size: 24),
                const SizedBox(height: 4),
                Text(label, style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w500)),
              ]),
            ),
          ),
        );
    Widget sep() => Container(width: 1, height: 42, color: MX.border);
    return Container(
      color: const Color(0xFF0E0E10),
      child: Row(children: [
        item(Icons.replay_10, '-10s', () => _seekBy(-10)),
        sep(),
        item(Icons.forward_10, '+10s', () => _seekBy(10)),
        sep(),
        item(Icons.high_quality_rounded, _qualityLabel, _chooseQuality),
        sep(),
        item(Icons.smart_display_rounded, _engineLabel(_engine), _chooseEngine),
      ]),
    );
  }

  static String _engineLabel(String e) => switch (e) {
        'exo' => 'ExoPlayer',
        'webview' => 'Web Player',
        'basic' => 'Rahisi',
        'youtube' => 'YouTube',
        _ => 'Auto',
      };

  /// Switch engine for this channel right now (Settings keeps the default for all channels).
  void _chooseEngine() {
    final s = _stream;
    if (s == null) return;
    if (s.isYouTube || s.drm != null) {
      showSnack(context, s.isYouTube ? 'Video za YouTube hucheza kwa player ya YouTube tu' : 'Kituo hiki kinacheza kwa ExoPlayer tu');
      return;
    }
    showModalBottomSheet(
      context: context,
      builder: (ctx) => SafeArea(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          const Padding(
            padding: EdgeInsets.only(top: 4, bottom: 2),
            child: Text('Badilisha Player', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600)),
          ),
          const Text('Kama kituo kinakwama, jaribu player nyingine', style: TextStyle(fontSize: 12, color: MX.textDim)),
          const SizedBox(height: 6),
          for (final e in PlayerEngines.all)
            ListTile(
              leading: Icon(_engine == e ? Icons.radio_button_checked : Icons.radio_button_off, color: MX.orange, size: 20),
              title: Text(_engineLabel(e) == 'Rahisi' ? 'Player Rahisi' : _engineLabel(e),
                  style: const TextStyle(fontSize: 14.5, fontWeight: FontWeight.w500)),
              onTap: () {
                Navigator.pop(ctx);
                if (e == _engine) return;
                // Put the picked engine first; keep the others as fallbacks.
                _order = [e, ..._order.where((x) => x != e)];
                _orderIdx = 0;
                _retries = 0;
                _engine = e;
                _open();
              },
            ),
          const SizedBox(height: 8),
        ]),
      ),
    );
  }

  Widget _otherChannels() {
    final others = context.watch<AppState>().channels.where((c) => c.id != widget.channel.id).toList();
    if (others.isEmpty) return const SizedBox.shrink();
    return ListView(padding: const EdgeInsets.only(top: 12), children: [
      const Padding(
        padding: EdgeInsets.symmetric(horizontal: 14),
        child: Text('Vituo Vingine', style: TextStyle(fontSize: 14.5, fontWeight: FontWeight.w600)),
      ),
      const SizedBox(height: 10),
      SizedBox(
        height: 110,
        child: ListView.separated(
          scrollDirection: Axis.horizontal,
          padding: const EdgeInsets.symmetric(horizontal: 16),
          itemCount: others.length,
          separatorBuilder: (_, __) => const SizedBox(width: 10),
          itemBuilder: (_, i) => SizedBox(
            width: 110,
            child: ChannelCard(
              channel: others[i],
              compact: true,
              onTap: () {
                final ch = others[i];
                final state = _state;
                if (!ch.isFree && !state.isSubscribed) {
                  Navigator.of(context).popUntil((r) => r.isFirst);
                  state.goToPayments();
                  return;
                }
                state.prefetchStream(ch.id);
                Navigator.of(context).pushReplacement(MaterialPageRoute(builder: (_) => PlayerScreen(channel: ch)));
              },
            ),
          ),
        ),
      ),
    ]);
  }
}
