import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import 'package:better_player_plus/better_player_plus.dart';
import 'package:video_player/video_player.dart' as vp;
import 'package:wakelock_plus/wakelock_plus.dart';

import '../core/api.dart';
import '../core/format.dart';
import '../core/theme.dart';
import '../models/models.dart';
import '../state/app_state.dart';
import '../widgets/common.dart';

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
  /// 'exo' or 'basic': the engine playing right now.
  String _engine = 'exo';
  bool _triedOtherEngine = false;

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
  int _retries = 0;

  bool _locked = false;
  bool _controlsVisible = true;
  bool _fullscreen = false;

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
      if (mounted && (_match != null || _v != null)) setState(() {});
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
      _triedOtherEngine = false;
      // DRM only works in ExoPlayer, whatever the admin picked.
      _engine = stream.drm != null ? 'exo' : settings.engine;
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

  Map<String, String> _headers(StreamInfo s) => {'User-Agent': _settings.userAgent, ...s.headers};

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
    });
    // No picture within the admin's start timeout counts as a failure (covers links that hang).
    _startTimer = Timer(Duration(seconds: _settings.startTimeoutSeconds), () {
      if (mounted && session == _session && _loading) _handleStreamError();
    });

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
      fit: BoxFit.contain,
      aspectRatio: 16 / 9,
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

  /// HD/SD variants inside the stream, best first, one per height. Empty on the basic engine.
  List<BetterPlayerAsmsTrack> get _tracks {
    final byHeight = <int, BetterPlayerAsmsTrack>{};
    for (final t in _c?.betterPlayerAsmsTracks ?? const <BetterPlayerAsmsTrack>[]) {
      final h = t.height ?? 0;
      if (h <= 0) continue;
      final cur = byHeight[h];
      if (cur == null || (t.bitrate ?? 0) > (cur.bitrate ?? 0)) byHeight[h] = t;
    }
    return byHeight.values.toList()..sort((a, b) => (b.height ?? 0).compareTo(a.height ?? 0));
  }

  /// Starts on the user's default quality (Settings), or keeps the one they picked in this player.
  /// The variant list can arrive a moment after playback starts, so this retries for a few seconds.
  void _applyQuality() {
    _qualityTimer?.cancel();
    var tries = 0;
    void attempt() {
      final c = _c;
      if (c == null || !mounted) return;
      final tracks = _tracks;
      if (tracks.isEmpty) {
        if (++tries < 20) _qualityTimer = Timer(const Duration(milliseconds: 500), attempt);
        return;
      }
      final pick = _track != null ? _closest(tracks, _track!.height ?? 0) : _forPref(tracks, _state.quality);
      if (pick != null) c.setTrack(pick);
      setState(() {});
    }

    attempt();
  }

  BetterPlayerAsmsTrack? _forPref(List<BetterPlayerAsmsTrack> t, QualityPref q) => switch (q) {
        QualityPref.auto => null,
        QualityPref.high => t.first,
        QualityPref.low => t.last,
        QualityPref.medium => t.firstWhere((x) => (x.height ?? 0) <= _settings.mediumMaxHeight, orElse: () => t.last),
      };

  BetterPlayerAsmsTrack _closest(List<BetterPlayerAsmsTrack> t, int h) =>
      t.reduce((a, b) => ((a.height ?? 0) - h).abs() <= ((b.height ?? 0) - h).abs() ? a : b);

  String _trackLabel(BetterPlayerAsmsTrack t) => '${t.height}p';

  String get _qualityLabel {
    if (_track != null) return _trackLabel(_track!);
    final pref = _state.quality;
    if (pref == QualityPref.auto || _engine == 'basic') return 'Auto';
    final p = _tracks.isEmpty ? null : _forPref(_tracks, pref);
    return p == null ? pref.label : _trackLabel(p);
  }

  /// Reconnects with growing delays (admin: retries / retryDelaySeconds), then tries the
  /// other engine once (admin: fallbackEngine; never for DRM), then shows the admin's message.
  void _handleStreamError() {
    if (!mounted) return;
    _startTimer?.cancel();
    final st = _settings;
    if (_retries < st.retries) {
      _retries++;
      final session = _session;
      Future.delayed(Duration(seconds: _retries * st.retryDelaySeconds), () {
        if (mounted && session == _session) _open();
      });
      setState(() => _loading = true);
      return;
    }
    if (st.fallbackEngine && !_triedOtherEngine && _stream?.drm == null) {
      _triedOtherEngine = true;
      _retries = 0;
      _engine = _engine == 'exo' ? 'basic' : 'exo';
      _open();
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
      if (mounted && _fullscreen && _playing) setState(() => _controlsVisible = false);
    });
  }

  void _toggleControls() {
    if (_locked) return;
    setState(() => _controlsVisible = !_controlsVisible);
    if (_controlsVisible) _scheduleHide();
  }

  // Engine-neutral controls.
  bool get _playing => _v != null ? _v!.value.isPlaying : (_c?.isPlaying() ?? false);
  Duration get _position => _v?.value.position ?? _c?.videoPlayerController?.value.position ?? Duration.zero;
  Duration get _duration => _v?.value.duration ?? _c?.videoPlayerController?.value.duration ?? Duration.zero;
  void _play() => _v != null ? _v!.play() : _c?.play();
  void _pause() => _v != null ? _v!.pause() : _c?.pause();
  Future<void> _seekTo(Duration d) async => _v != null ? await _v!.seekTo(d) : await _c?.seekTo(d);

  void _togglePlay() {
    if (_c == null && _v == null) return;
    _playing ? _pause() : _play();
    setState(() {});
    _scheduleHide();
  }

  Future<void> _seekBy(int seconds) async {
    if (_c == null && _v == null) return;
    var target = _position + Duration(seconds: seconds);
    if (target < Duration.zero) target = Duration.zero;
    final d = _duration;
    if (d > Duration.zero && target > d) target = d;
    await _seekTo(target);
    _scheduleHide();
  }

  Future<void> _setFullscreen(bool on) async {
    setState(() {
      _fullscreen = on;
      _controlsVisible = true;
    });
    if (on) {
      await SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
      await SystemChrome.setPreferredOrientations([DeviceOrientation.landscapeLeft, DeviceOrientation.landscapeRight]);
      _scheduleHide();
    } else {
      await SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
      await SystemChrome.setPreferredOrientations([DeviceOrientation.portraitUp]);
    }
  }

  void _toggleLock() {
    setState(() {
      _locked = !_locked;
      _controlsVisible = !_locked;
    });
    showSnack(context, _locked ? 'Skrini imefungwa' : 'Skrini imefunguliwa');
  }

  void _chooseQuality() {
    final tracks = _tracks;
    if (_c == null && _v == null) return;
    if (tracks.isEmpty) {
      showSnack(context, 'Kituo hiki kina ubora mmoja tu');
      return;
    }
    final autoOn = _track == null && _state.quality == QualityPref.auto;
    void pick(BetterPlayerAsmsTrack? t) {
      Navigator.pop(context);
      setState(() => _track = t);
      _c?.setTrack(t ?? BetterPlayerAsmsTrack.defaultTrack());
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
                !autoOn && current != null && current.height == t.height,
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
    if ((_c != null || _v != null) && d > Duration.zero && d < const Duration(hours: 12)) {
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
        body: _fullscreen ? _buildFullscreen() : _buildPortrait(),
      ),
    );
  }

  Widget _buildPortrait() {
    return SafeArea(
      child: Column(children: [
        _header(),
        AspectRatio(
          aspectRatio: 16 / 9,
          child: GestureDetector(onTap: _toggleControls, child: _videoArea()),
        ),
        Expanded(
          child: IgnorePointer(
            ignoring: _locked,
            child: AnimatedOpacity(
              opacity: _locked ? 0.35 : 1,
              duration: const Duration(milliseconds: 200),
              child: Column(children: [
                _progressBar(),
                const Divider(height: 1, color: MX.border),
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
        AnimatedOpacity(
          opacity: _controlsVisible ? 1 : 0,
          duration: const Duration(milliseconds: 200),
          child: IgnorePointer(
            ignoring: !_controlsVisible,
            child: Container(
              decoration: const BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [Color(0xCC000000), Colors.transparent, Colors.transparent, Color(0xCC000000)],
                  stops: [0, 0.25, 0.65, 1],
                ),
              ),
              child: SafeArea(
                child: Column(children: [
                  _header(),
                  const Spacer(),
                  Row(mainAxisAlignment: MainAxisAlignment.center, children: [
                    _roundIcon(Icons.replay_10, () => _seekBy(-10)),
                    const SizedBox(width: 36),
                    _roundIcon(_playing ? Icons.pause : Icons.play_arrow, _togglePlay, big: true),
                    const SizedBox(width: 36),
                    _roundIcon(Icons.forward_10, () => _seekBy(10)),
                  ]),
                  const Spacer(),
                  _progressBar(),
                ]),
              ),
            ),
          ),
        ),
        if (_locked)
          Positioned(
            top: 16,
            right: 16,
            child: SafeArea(child: _lockButton()),
          ),
      ]),
    );
  }

  Widget _roundIcon(IconData icon, VoidCallback onTap, {bool big = false}) => Material(
        color: Colors.black45,
        shape: const CircleBorder(),
        child: InkWell(
          customBorder: const CircleBorder(),
          onTap: onTap,
          child: Padding(padding: EdgeInsets.all(big ? 14 : 10), child: Icon(icon, size: big ? 46 : 32)),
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
    final c = _c;
    return Container(
      color: Colors.black,
      child: Stack(fit: StackFit.expand, children: [
        if (c != null) Center(child: BetterPlayer(controller: c)),
        if (_v != null && _v!.value.isInitialized)
          Center(child: AspectRatio(aspectRatio: _v!.value.aspectRatio, child: vp.VideoPlayer(_v!))),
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
        ElevatedButton(
          onPressed: () {
            if (_needsSubscription) {
              final state = _state;
              Navigator.of(context).popUntil((r) => r.isFirst);
              state.goToPayments();
            } else {
              _retries = 0;
              _load();
            }
          },
          child: Text(_needsSubscription ? 'Lipia Kifurushi' : 'Jaribu Tena'),
        ),
      ]),
    );
  }

  Widget _progressBar() {
    final p = _progress();
    final playing = _playing;
    final totalMs = p.total.inMilliseconds;
    final value = totalMs > 0 ? (p.pos.inMilliseconds / totalMs).clamp(0.0, 1.0) : 1.0;

    return Container(
      color: const Color(0xFF0E0E10),
      padding: const EdgeInsets.fromLTRB(6, 4, 6, 4),
      child: Row(children: [
        IconButton(iconSize: 28, icon: Icon(playing ? Icons.pause_rounded : Icons.play_arrow_rounded), onPressed: _togglePlay),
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
          iconSize: 24,
          icon: Icon(_fullscreen ? Icons.fullscreen_exit : Icons.fullscreen),
          onPressed: () => _setFullscreen(!_fullscreen),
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
      ]),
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
                Navigator.of(context).pushReplacement(MaterialPageRoute(builder: (_) => PlayerScreen(channel: ch)));
              },
            ),
          ),
        ),
      ),
    ]);
  }
}
