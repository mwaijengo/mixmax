import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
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
import '../widgets/native_stream_player.dart';
import '../widgets/web_stream_player.dart';

class PlayerScreen extends StatefulWidget {
  const PlayerScreen({super.key, required this.channel});
  final Channel channel;

  @override
  State<PlayerScreen> createState() => _PlayerScreenState();
}

class _PlayerScreenState extends State<PlayerScreen> with WidgetsBindingObserver {
  /// Shared controller for native Android ExoPlayer and InAppWebView player.
  final WebStreamController _streamController = WebStreamController();

  /// Basic engine (Flutter's video_player), used when chosen or as fallback.
  vp.VideoPlayerController? _v;

  /// 'exo', 'webview', 'basic', or 'youtube'.
  String _engine = 'exo';
  List<String> _order = const ['exo'];
  int _orderIdx = 0;

  StreamInfo? _stream;
  PlayerSettings _settings = const PlayerSettings();
  Map<String, String> _resolvedHeaders = const {};

  /// Playback state driven by native ExoPlayer / WebView / video_player.
  bool _playing = false;
  bool _buffering = false;
  Duration _position = Duration.zero;
  Duration _duration = Duration.zero;
  double _aspect = 16 / 9;

  /// Available quality labels (e.g. ['360p', '480p', '720p', 'Auto']) and active selection.
  List<String> _qualities = const [];
  String _selectedQuality = 'Auto';

  Timer? _startTimer;
  Timer? _bufferSafetyTimer;
  int _session = 0;
  int _reloadToken = 0;

  bool _loading = true;
  String? _error;
  bool _needsSubscription = false;
  int _retries = 0;
  int _midStreamRefreshes = 0;
  bool _hasStartedPlaying = false;
  bool _userPaused = false;

  bool _locked = false;
  bool _controlsVisible = true;
  bool _fullscreen = false;

  /// Keeps the active player widget alive across portrait <-> fullscreen layout switches.
  final _videoKey = GlobalKey();
  late String _fit = context.read<AppState>().videoFit;
  String? _fitToast;
  Timer? _fitToastTimer;

  Fixture? _match;
  DateTime _matchFetchedAt = DateTime.now();

  Timer? _hideTimer;
  Timer? _matchTimer;
  Timer? _ticker;

  AppState get _state => context.read<AppState>();

  bool get _useAndroidNative =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android && _engine == 'exo';

  bool get _isInteractiveEmbed =>
      _engine == 'youtube' || (_engine == 'webview' && (_stream?.isGateway ?? false));

  bool get _useWebView => _engine == 'youtube' || _engine == 'webview';

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    WakelockPlus.enable();
    _settings = context.read<AppState>().config.player;
    _selectedQuality = _initialQualityForPref(_state.quality);
    _load();
    _loadMatch();
    _matchTimer = Timer.periodic(const Duration(seconds: 30), (_) => _loadMatch());
    _ticker = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted && (_match != null || _v != null)) setState(() {});
    });
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _hideTimer?.cancel();
    _matchTimer?.cancel();
    _ticker?.cancel();
    _startTimer?.cancel();
    _bufferSafetyTimer?.cancel();
    _fitToastTimer?.cancel();
    _closeBasicPlayer();
    WakelockPlus.disable();
    SystemChrome.setPreferredOrientations([DeviceOrientation.portraitUp]);
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState s) {
    if (s == AppLifecycleState.paused) _pause();
    if (s == AppLifecycleState.resumed && !_loading && _error == null && !_userPaused) _play();
  }

  String _initialQualityForPref(QualityPref pref) => switch (pref) {
        QualityPref.auto => 'Auto',
        QualityPref.high => 'High',
        QualityPref.medium => '${_settings.mediumMaxHeight}p',
        QualityPref.low => '360p',
      };

  // ---------- Data ----------

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
      _needsSubscription = false;
    });
    try {
      final (stream, settings) = await _state.streamFor(widget.channel.id);
      if (!mounted) return;
      _stream = stream;
      _settings = settings;
      _resolvedHeaders = mergePlaybackHeaders(
        stream.url,
        fromApi: stream.headers.isEmpty ? null : stream.headers,
        fallbackUserAgent: settings.userAgent,
      );
      _selectedQuality = _initialQualityForPref(_state.quality);
      _qualities = const [];
      _retries = 0;
      _midStreamRefreshes = 0;
      _hasStartedPlaying = false;
      _userPaused = false;
      _order = PlayerEngines.orderFor(stream, settings, _state.playerEngine);
      // On non-Android platforms where our Kotlin native player does not run,
      // skip straight to webview/basic if exo was chosen.
      if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) {
        final nonAndroid = _order.where((e) => e != 'exo').toList();
        if (nonAndroid.isNotEmpty) _order = nonAndroid;
      }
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

  void _closeBasicPlayer() {
    final v = _v;
    _v = null;
    v?.removeListener(_onBasicEvent);
    v?.dispose();
  }

  Future<void> _open() async {
    final src = _stream;
    if (src == null) return;
    final session = ++_session;
    _startTimer?.cancel();
    _bufferSafetyTimer?.cancel();
    _closeBasicPlayer();

    setState(() {
      _loading = true;
      _playing = false;
      _buffering = true;
      _hasStartedPlaying = false;
      _userPaused = false;
      _position = Duration.zero;
      _duration = Duration.zero;
      _aspect = 16 / 9;
      _qualities = const [];
      _error = null;
      _reloadToken++;
    });

    // For YouTube and HTML embeds (matching JamboPlus), never kill the WebView with a
    // hard start timeout — clear the loading spinner shortly after the iframe mounts.
    if (_isInteractiveEmbed) {
      _bufferSafetyTimer = Timer(const Duration(milliseconds: 1400), () {
        if (mounted && session == _session && _error == null) {
          setState(() {
            _loading = false;
            _buffering = false;
            _playing = true;
          });
        }
      });
      return;
    }

    // For direct streams (native ExoPlayer / Shaka / basic), switch engine if it hangs.
    _startTimer = Timer(Duration(seconds: _settings.startTimeoutSeconds), () {
      if (mounted && session == _session && _loading) _handleStreamError();
    });

    if (_engine == 'basic' || (!_useAndroidNative && !_useWebView)) {
      final v = vp.VideoPlayerController.networkUrl(
        Uri.parse(src.url),
        formatHint: src.isDash ? vp.VideoFormat.dash : (src.isHls ? vp.VideoFormat.hls : null),
        httpHeaders: _resolvedHeaders,
      );
      setState(() => _v = v);
      try {
        await v.initialize();
        if (!mounted || session != _session) {
          v.dispose();
          return;
        }
        v.addListener(_onBasicEvent);
        await v.play();
        if (mounted && session == _session) {
          setState(() {
            _playing = true;
            _buffering = false;
            _aspect = v.value.aspectRatio > 0 ? v.value.aspectRatio : 16 / 9;
          });
          _started();
        }
      } catch (_) {
        if (mounted && session == _session) _handleStreamError();
      }
      return;
    }

    // NativeStreamPlayer / WebStreamPlayer mounts directly from build() via _reloadToken.
  }

  void _started() {
    _startTimer?.cancel();
    _bufferSafetyTimer?.cancel();
    if (!mounted) return;
    setState(() {
      _loading = false;
      _buffering = false;
      _hasStartedPlaying = true;
      _retries = 0;
      _midStreamRefreshes = 0;
    });
    _scheduleHide();
  }

  void _onPlaybackState(
    int session, {
    bool? playing,
    bool? buffering,
    double? position,
    double? duration,
  }) {
    if (!mounted || session != _session) return;
    final advancedWhileActive = playing != false && buffering != true && position != null && position > 0;
    final isNowPlaying = playing == true || advancedWhileActive;
    if (isNowPlaying && (_loading || !_hasStartedPlaying)) {
      _started();
    }
    setState(() {
      if (isNowPlaying) {
        _playing = true;
        _buffering = false;
        _loading = false;
      } else {
        if (playing != null) _playing = playing;
        if (buffering != null) _buffering = buffering;
      }
      if (position != null && position.isFinite && position >= 0) {
        _position = Duration(milliseconds: (position * 1000).round());
      }
      if (duration != null && duration.isFinite && duration >= 0) {
        _duration = Duration(milliseconds: (duration * 1000).round());
      }
    });
  }

  void _onQualities(int session, List<String> items) {
    if (!mounted || session != _session || items.isEmpty) return;
    final heights = <int>{};
    for (final q in items) {
      if (q.toLowerCase() == 'auto') continue;
      final n = int.tryParse(q.replaceAll(RegExp(r'[^0-9]'), ''));
      if (n != null && n > 0) heights.add(n);
    }
    final sorted = heights.toList()..sort((a, b) => b.compareTo(a));
    final normalized = <String>['Auto', ...sorted.map((h) => '${h}p')];
    if (!listEquals(normalized, _qualities)) {
      setState(() => _qualities = normalized);
    }
  }

  void _onQualityChanged(int session, String value) {
    if (!mounted || session != _session || value.isEmpty) return;
    if (value != _selectedQuality) {
      setState(() => _selectedQuality = value);
    }
  }

  void _onAspectRatio(int session, double aspect) {
    if (!mounted || session != _session) return;
    if (aspect.isFinite && aspect >= 0.3 && aspect <= 4.0 && (aspect - _aspect).abs() > 0.01) {
      setState(() => _aspect = aspect);
    }
  }

  void _onEngineError(int session, String message, {bool needsRefresh = false}) {
    if (!mounted || session != _session) return;
    if (kDebugMode) debugPrint('MixMax Player ($_engine) error (refresh=$needsRefresh): $message');
    if (_engine == 'youtube') {
      _startTimer?.cancel();
      _bufferSafetyTimer?.cancel();
      setState(() {
        _loading = false;
        _buffering = false;
        _playing = false;
        _error = message.isNotEmpty ? message : _settings.errorMessage;
      });
      return;
    }
    _handleStreamError(needsRefresh: needsRefresh);
  }

  void _onBasicEvent() {
    final v = _v;
    if (v == null || !mounted) return;
    if (v.value.hasError) {
      v.removeListener(_onBasicEvent);
      _handleStreamError(needsRefresh: _hasStartedPlaying);
      return;
    }
    final isLive = _settings.liveStream || widget.channel.isLive;
    if (isLive && _hasStartedPlaying && v.value.isCompleted && !_userPaused) {
      v.removeListener(_onBasicEvent);
      _handleStreamError(needsRefresh: true);
      return;
    }
    final changed = v.value.isBuffering != _buffering || v.value.isPlaying != _playing;
    if (changed) {
      setState(() {
        _buffering = v.value.isBuffering;
        _playing = v.value.isPlaying;
      });
    }
  }

  /// Refreshes the stream URL/token from the backend without losing the currently working engine.
  Future<void> _refreshAndReopenSameEngine(int expectedSession) async {
    try {
      _state.forgetStream(widget.channel.id);
      final (stream, settings) = await _state.streamFor(widget.channel.id);
      if (!mounted || expectedSession != _session) return;
      _stream = stream;
      _settings = settings;
      _resolvedHeaders = mergePlaybackHeaders(
        stream.url,
        fromApi: stream.headers.isEmpty ? null : stream.headers,
        fallbackUserAgent: settings.userAgent,
      );
      await _open();
    } on ApiException catch (e) {
      if (!mounted || expectedSession != _session) return;
      if (e.needsSubscription) {
        setState(() {
          _loading = false;
          _playing = false;
          _buffering = false;
          _needsSubscription = true;
          _error = e.message;
        });
        return;
      }
      // Backend temporarily unreachable — retry opening the last known stream cleanly.
      await _open();
    } catch (_) {
      if (mounted && expectedSession == _session) {
        await _open();
      }
    }
  }

  /// On failure:
  /// - If playback already succeeded on this engine (or a mid-stream token expired),
  ///   first refresh the stream URL/token from the server and reconnect on the SAME engine.
  /// - Otherwise switch immediately to the next engine in `_order`, then retry rounds with
  ///   fresh stream URLs before showing an error.
  void _handleStreamError({bool needsRefresh = false}) {
    if (!mounted) return;
    _startTimer?.cancel();
    _bufferSafetyTimer?.cancel();
    final st = _settings;

    // Mid-stream failure or expired token: refresh stream URL and stay on the working engine first.
    final maxMidRefreshes = (st.retries + 2).clamp(2, 6);
    if ((_hasStartedPlaying || needsRefresh) && _midStreamRefreshes < maxMidRefreshes) {
      _midStreamRefreshes++;
      final session = ++_session;
      _closeBasicPlayer();
      setState(() {
        _loading = true;
        _playing = false;
        _buffering = true;
      });
      final delayMs = (_midStreamRefreshes * 1000).clamp(800, 3500);
      Future.delayed(Duration(milliseconds: delayMs), () {
        if (mounted && session == _session) {
          _refreshAndReopenSameEngine(session);
        }
      });
      return;
    }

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
      final session = ++_session;
      _closeBasicPlayer();
      setState(() {
        _loading = true;
        _playing = false;
        _buffering = true;
      });
      Future.delayed(Duration(seconds: _retries * st.retryDelaySeconds), () {
        if (mounted && session == _session) {
          _refreshAndReopenSameEngine(session);
        }
      });
      return;
    }
    _session++;
    _closeBasicPlayer();
    setState(() {
      _loading = false;
      _playing = false;
      _buffering = false;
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
      if (_locked || (_playing && _error == null)) {
        setState(() => _controlsVisible = false);
      } else {
        _scheduleHide();
      }
    });
  }

  void _toggleControls() {
    if (_locked) {
      setState(() => _controlsVisible = true);
      _scheduleHide();
      return;
    }
    setState(() => _controlsVisible = !_controlsVisible);
    if (_controlsVisible) _scheduleHide();
  }

  VoidCallback _keep(VoidCallback f) => () {
        f();
        _scheduleHide();
      };

  // Engine-neutral controls.
  bool get _hasPlayer => _stream != null && _error == null;

  Duration get _currentPosition => _v != null ? _v!.value.position : _position;
  Duration get _currentDuration => _v != null ? _v!.value.duration : _duration;

  void _play() {
    if (_v != null) {
      _v!.play();
    } else if (!_isInteractiveEmbed) {
      unawaited(_streamController.play());
    }
  }

  void _pause() {
    if (_v != null) {
      _v!.pause();
    } else if (!_isInteractiveEmbed) {
      unawaited(_streamController.pause());
    }
  }

  Future<void> _seekTo(Duration d) async {
    if (_v != null) {
      await _v!.seekTo(d);
    } else if (!_isInteractiveEmbed) {
      await _streamController.seek(d.inMilliseconds / 1000.0);
    }
  }

  void _togglePlay() {
    if (_error != null || !_hasPlayer) {
      _retries = 0;
      _state.forgetStream(widget.channel.id);
      _load();
      return;
    }
    if (_loading || !_playing) {
      _userPaused = false;
      _play();
      setState(() => _playing = true);
      _scheduleHide();
      return;
    }
    _userPaused = true;
    _pause();
    setState(() => _playing = false);
    _scheduleHide();
  }

  Future<void> _seekBy(int seconds) async {
    if (!_hasPlayer || _isInteractiveEmbed) return;
    var target = _currentPosition + Duration(seconds: seconds);
    if (target < Duration.zero) target = Duration.zero;
    final d = _currentDuration;
    if (d > Duration.zero && target > d) target = d;
    setState(() => _position = target);
    await _seekTo(target);
    _scheduleHide();
  }

  Future<void> _setFullscreen(bool on) async {
    HapticFeedback.selectionClick();
    final system = on
        ? Future.wait([
            SystemChrome.setPreferredOrientations([
              DeviceOrientation.landscapeLeft,
              DeviceOrientation.landscapeRight,
            ]),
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
    if (_useWebView && !_isInteractiveEmbed) {
      unawaited(_streamController.setFit(next));
    }
    _fitToastTimer = Timer(const Duration(milliseconds: 1300), () {
      if (mounted) setState(() => _fitToast = null);
    });
    _scheduleHide();
  }

  double get _videoAspect => (_aspect.isFinite && _aspect >= 0.3 && _aspect <= 4.0) ? _aspect : 16 / 9;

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

  /// Renders the active playback engine.
  /// - `WebStreamPlayer` (YouTube / HTML embed / Shaka) NEVER uses ClipRect/OverflowBox/
  ///   AnimatedContainer so Android Hybrid Composition surfaces never go blank!
  /// - `NativeStreamPlayer` & `VideoPlayer` use Flutter GPU Textures, so fit-sizing works seamlessly.
  Widget _videoLayer() {
    final src = _stream;
    if (src == null || _error != null) return const SizedBox.expand();
    final session = _session;

    if (_useWebView) {
      return SizedBox.expand(
        child: WebStreamPlayer(
          key: ValueKey('web|${widget.channel.id}|${src.url}|$_engine|$_reloadToken'),
          stream: src,
          headers: _resolvedHeaders,
          fitMode: _fit,
          initialQuality: _selectedQuality,
          forceWebEmbed: _engine == 'webview' && src.isGateway,
          controller: _streamController,
          onState: ({playing, buffering, position, duration}) => _onPlaybackState(
            session,
            playing: playing,
            buffering: buffering,
            position: position,
            duration: duration,
          ),
          onQualities: (items) => _onQualities(session, items),
          onQualityChanged: (q) => _onQualityChanged(session, q),
          onAspectRatio: (a) => _onAspectRatio(session, a),
          onError: (msg) => _onEngineError(session, msg),
          onFullscreenChanged: (isFull) {
            if (mounted && _fullscreen != isFull) {
              setState(() => _fullscreen = isFull);
            }
          },
        ),
      );
    }

    return LayoutBuilder(builder: (context, box) {
      final s = _fitSize(box.maxWidth, box.maxHeight);
      Widget? player;
      if (_useAndroidNative) {
        player = NativeStreamPlayer(
          key: ValueKey('native|${widget.channel.id}|${src.url}|$_reloadToken'),
          stream: src,
          headers: _resolvedHeaders,
          settings: _settings,
          initialQuality: _selectedQuality,
          liveStream: _settings.liveStream || widget.channel.isLive,
          controller: _streamController,
          onState: ({playing, buffering, position, duration}) => _onPlaybackState(
            session,
            playing: playing,
            buffering: buffering,
            position: position,
            duration: duration,
          ),
          onQualities: (items) => _onQualities(session, items),
          onQualityChanged: (q) => _onQualityChanged(session, q),
          onAspectRatio: (a) => _onAspectRatio(session, a),
          onError: (msg, {needsRefresh = false}) => _onEngineError(session, msg, needsRefresh: needsRefresh),
        );
      } else if (_v != null && _v!.value.isInitialized) {
        player = vp.VideoPlayer(_v!);
      }
      if (player == null) return const SizedBox.expand();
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
  }

  void _toggleLock() {
    setState(() {
      _locked = !_locked;
      _controlsVisible = !_locked;
    });
    showSnack(context, _locked ? 'Skrini imefungwa' : 'Skrini imefunguliwa');
    _scheduleHide();
  }

  String get _qualityLabel => _selectedQuality == 'High' ? 'HD' : _selectedQuality;

  void _chooseQuality() {
    if (!_hasPlayer) return;
    if (_engine == 'youtube') {
      showSnack(context, 'Tumia kitufe cha mipangilio ndani ya YouTube kubadilisha ubora');
      return;
    }
    if (_qualities.length < 2) {
      final s = _stream;
      final adaptive = s != null && (s.isHls || s.isDash);
      showSnack(
        context,
        _loading
            ? 'Subiri video ianze, kisha chagua ubora'
            : (_engine == 'basic' && adaptive)
                ? 'Badilisha Player kuwa ExoPlayer au Web ili kuchagua ubora'
                : 'Kituo hiki kina ubora mmoja tu',
      );
      return;
    }
    void pick(String q) {
      Navigator.pop(context);
      setState(() => _selectedQuality = q);
      unawaited(_streamController.setQuality(q));
      showSnack(context, 'Ubora: $q');
    }

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      builder: (ctx) => SafeArea(
        child: ConstrainedBox(
          constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(ctx).height * 0.7),
          child: ListView(shrinkWrap: true, children: [
            const Padding(
              padding: EdgeInsets.only(bottom: 4),
              child: Text(
                'Ubora wa Picha',
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 18, fontWeight: FontWeight.w500),
              ),
            ),
            for (final q in _qualities)
              ListTile(
                leading: Icon(
                  _selectedQuality.toLowerCase() == q.toLowerCase()
                      ? Icons.radio_button_checked
                      : Icons.radio_button_off,
                  color: MX.orange,
                ),
                title: Text(q, style: const TextStyle(fontWeight: FontWeight.w500)),
                subtitle: q == 'Auto'
                    ? const Text('Inabadilika kulingana na mtandao', style: TextStyle(fontSize: 12, color: MX.textDim))
                    : null,
                onTap: () => pick(q),
              ),
            const Padding(
              padding: EdgeInsets.fromLTRB(16, 4, 16, 12),
              child: Text(
                'Ubora wa kuanzia kila kituo unaubadilisha kwenye Settings.',
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 12, color: MX.textDim),
              ),
            ),
          ]),
        ),
      ),
    );
  }

  // ---------- Progress model ----------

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
    final d = _currentDuration;
    if (_hasPlayer && d > Duration.zero && d < const Duration(hours: 12)) {
      return (pos: _currentPosition, total: d, seekable: true, live: false);
    }
    return (pos: Duration.zero, total: Duration.zero, seekable: false, live: true);
  }

  // ---------- UI ----------

  @override
  Widget build(BuildContext context) {
    final isLandscape = _fullscreen || MediaQuery.sizeOf(context).aspectRatio > 1.2;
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
        body: isLandscape ? _buildFullscreen() : _buildPortrait(),
      ),
    );
  }

  Widget _buildPortrait() {
    return SafeArea(
      child: Column(children: [
        _header(),
        AspectRatio(
          aspectRatio: 16 / 9,
          child: _isInteractiveEmbed
              ? _videoArea()
              : GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: _error != null ? null : _toggleControls,
                  child: Stack(fit: StackFit.expand, children: [
                    _videoArea(),
                    if (_error == null) _controlsOverlay(full: false),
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
    if (_isInteractiveEmbed) {
      // Matches JamboPlus embed mode: never block taps on YouTube/embed controls,
      // only float a compact top bar (back / rotate / reload).
      return Stack(fit: StackFit.expand, children: [
        _videoArea(),
        SafeArea(
          child: Align(
            alignment: Alignment.topCenter,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              child: Row(children: [
                _roundIcon(Icons.arrow_back_ios_new, () => _setFullscreen(false), small: true),
                const Spacer(),
                _roundIcon(Icons.refresh_rounded, () => _open(), small: true),
                const SizedBox(width: 8),
                _roundIcon(Icons.fullscreen_exit, () => _setFullscreen(false), small: true),
              ]),
            ),
          ),
        ),
      ]);
    }
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: _error != null ? null : _toggleControls,
      child: Stack(fit: StackFit.expand, children: [
        _videoArea(),
        if (_error == null) _controlsOverlay(full: true),
      ]),
    );
  }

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
        if (_isInteractiveEmbed)
          IconButton(
            tooltip: 'Onyesha upya',
            icon: const Icon(Icons.refresh_rounded, size: 24),
            onPressed: () => _open(),
          ),
        if (!_isInteractiveEmbed && (!_locked || !_fullscreen)) _lockButton(),
      ]),
    );
  }

  Widget _videoArea() {
    return Container(
      color: Colors.black,
      child: Stack(fit: StackFit.expand, children: [
        KeyedSubtree(key: _videoKey, child: _videoLayer()),
        if (!_isInteractiveEmbed)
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
        if (_settings.notice.trim().isNotEmpty && _error == null && !_isInteractiveEmbed)
          Positioned(
            left: 8,
            right: 8,
            bottom: 8,
            child: IgnorePointer(
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                decoration: BoxDecoration(color: Colors.black.withAlpha(170), borderRadius: BorderRadius.circular(8)),
                child: Text(_settings.notice.trim(), textAlign: TextAlign.center, style: const TextStyle(fontSize: 12.5)),
              ),
            ),
          ),
        if (_match != null && _match!.isLive)
          Positioned(left: 10, top: 10, child: IgnorePointer(child: _scoreBug(_match!))),
        if (_error != null) _errorOverlay(),
        if (_error == null && (_loading || (_buffering && !_playing)))
          const IgnorePointer(
            child: Center(child: CircularProgressIndicator(color: MX.orange)),
          ),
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
    final isYouTube = _stream?.isYouTube ?? false;
    return Container(
      color: Colors.black87,
      padding: const EdgeInsets.all(20),
      child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
        Icon(_needsSubscription ? Icons.lock_rounded : Icons.error_outline, color: MX.orange, size: 42),
        const SizedBox(height: 10),
        Text(_error!, textAlign: TextAlign.center, style: const TextStyle(fontSize: 15)),
        const SizedBox(height: 14),
        Wrap(
          spacing: 10,
          runSpacing: 8,
          alignment: WrapAlignment.center,
          children: [
            ElevatedButton(
              onPressed: () {
                if (_needsSubscription) {
                  final state = _state;
                  Navigator.of(context).popUntil((r) => r.isFirst);
                  state.goToPayments();
                } else {
                  _retries = 0;
                  _state.forgetStream(widget.channel.id);
                  _load();
                }
              },
              child: Text(_needsSubscription ? 'Lipia Kifurushi' : 'Jaribu Tena'),
            ),
            if (isYouTube && _stream != null)
              OutlinedButton.icon(
                onPressed: () => launchUrl(Uri.parse(_stream!.url), mode: LaunchMode.externalApplication),
                icon: const Icon(Icons.open_in_new_rounded, size: 18),
                label: const Text('Fungua YouTube'),
              ),
          ],
        ),
      ]),
    );
  }

  Widget _progressBar({bool overlay = false}) {
    final p = _progress();
    final totalMs = p.total.inMilliseconds;
    final value = totalMs > 0 ? (p.pos.inMilliseconds / totalMs).clamp(0.0, 1.0) : 1.0;

    return Container(
      color: overlay ? Colors.transparent : const Color(0xFF0E0E10),
      padding: EdgeInsets.fromLTRB(6, overlay ? 0 : 4, 6, overlay ? 0 : 4),
      child: Row(children: [
        IconButton(
          iconSize: 28,
          icon: Icon(_playing ? Icons.pause_rounded : Icons.play_arrow_rounded),
          onPressed: _keep(_togglePlay),
        ),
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
    if (_isInteractiveEmbed) {
      return Container(
        color: const Color(0xFF0E0E10),
        child: Row(children: [
          item(Icons.refresh_rounded, 'Onyesha Upya', () => _open()),
          sep(),
          item(Icons.fullscreen_rounded, 'Skrini Nzima', () => _setFullscreen(true)),
          sep(),
          item(Icons.smart_display_rounded, _engineLabel(_engine), _chooseEngine),
        ]),
      );
    }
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

  void _chooseEngine() {
    final s = _stream;
    if (s == null) return;
    if (s.isYouTube || s.drm != null) {
      showSnack(
        context,
        s.isYouTube
            ? 'Video za YouTube hucheza kwa player ya YouTube tu'
            : 'Kituo hiki kinacheza kwa ExoPlayer tu',
      );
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
              title: Text(
                _engineLabel(e) == 'Rahisi' ? 'Player Rahisi' : _engineLabel(e),
                style: const TextStyle(fontSize: 14.5, fontWeight: FontWeight.w500),
              ),
              onTap: () {
                Navigator.pop(ctx);
                if (e == _engine) return;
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
          separatorBuilder: (_, _) => const SizedBox(width: 10),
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
