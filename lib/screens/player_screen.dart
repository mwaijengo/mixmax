import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import 'package:video_player/video_player.dart';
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
  VideoPlayerController? _c;
  List<StreamSource> _streams = [];
  StreamSource? _current;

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
    _load();
    _loadMatch();
    _matchTimer = Timer.periodic(const Duration(seconds: 30), (_) => _loadMatch());
    _ticker = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted && _match != null) setState(() {});
    });
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _hideTimer?.cancel();
    _matchTimer?.cancel();
    _ticker?.cancel();
    _c?.removeListener(_onPlayerEvent);
    _c?.dispose();
    WakelockPlus.disable();
    SystemChrome.setPreferredOrientations([DeviceOrientation.portraitUp]);
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState s) {
    if (s == AppLifecycleState.paused) _c?.pause();
    if (s == AppLifecycleState.resumed && _c != null && !_loading) _c!.play();
  }

  // ---------- Data ----------

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
      _needsSubscription = false;
    });
    try {
      _streams = await _state.streamsFor(widget.channel.id);
      final pref = _state.preferredQuality;
      _current = _streams.firstWhere((s) => s.label == pref, orElse: () => _streams.first);
      await _open(_current!);
    } on ApiException catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _needsSubscription = e.needsSubscription;
        _error = e.message;
      });
    }
  }

  Future<void> _open(StreamSource src) async {
    final old = _c;
    old?.removeListener(_onPlayerEvent);
    setState(() {
      _c = null;
      _loading = true;
      _error = null;
    });
    await old?.dispose();

    final c = VideoPlayerController.networkUrl(
      Uri.parse(src.url),
      formatHint: src.url.contains('.m3u8') ? VideoFormat.hls : null,
      httpHeaders: const {'User-Agent': 'MixMax/1.0 (Android)'},
    );
    try {
      await c.initialize();
      if (!mounted) {
        await c.dispose();
        return;
      }
      c.addListener(_onPlayerEvent);
      await c.play();
      setState(() {
        _c = c;
        _loading = false;
        _retries = 0;
      });
      _scheduleHide();
    } catch (e) {
      await c.dispose();
      _handleStreamError();
    }
  }

  void _onPlayerEvent() {
    final c = _c;
    if (c == null) return;
    if (c.value.hasError) {
      c.removeListener(_onPlayerEvent);
      _handleStreamError();
    }
  }

  /// Auto-reconnects with backoff, then falls back to the next quality, then shows an error.
  void _handleStreamError() {
    if (!mounted) return;
    if (_retries < 3) {
      _retries++;
      Future.delayed(Duration(seconds: _retries * 2), () {
        if (mounted && _current != null) _open(_current!);
      });
      setState(() => _loading = true);
      return;
    }
    final idx = _current == null ? -1 : _streams.indexOf(_current!);
    if (idx >= 0 && idx < _streams.length - 1) {
      _retries = 0;
      _current = _streams[idx + 1];
      _open(_current!);
      return;
    }
    setState(() {
      _loading = false;
      _error = 'Kituo hakipatikani kwa sasa. Jaribu tena baadaye.';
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
      if (mounted && _fullscreen && (_c?.value.isPlaying ?? false)) setState(() => _controlsVisible = false);
    });
  }

  void _toggleControls() {
    if (_locked) return;
    setState(() => _controlsVisible = !_controlsVisible);
    if (_controlsVisible) _scheduleHide();
  }

  void _togglePlay() {
    final c = _c;
    if (c == null) return;
    c.value.isPlaying ? c.pause() : c.play();
    setState(() {});
    _scheduleHide();
  }

  Future<void> _seekBy(int seconds) async {
    final c = _c;
    if (c == null) return;
    var target = c.value.position + Duration(seconds: seconds);
    if (target < Duration.zero) target = Duration.zero;
    final d = c.value.duration;
    if (d > Duration.zero && target > d) target = d;
    await c.seekTo(target);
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
    if (_streams.isEmpty) return;
    showModalBottomSheet(
      context: context,
      builder: (ctx) => SafeArea(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          const Padding(
            padding: EdgeInsets.only(bottom: 8),
            child: Text('Ubora wa Picha', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w500)),
          ),
          for (final s in _streams)
            ListTile(
              leading: Icon(s == _current ? Icons.radio_button_checked : Icons.radio_button_off, color: MX.orange),
              title: Text(s.label, style: const TextStyle(fontWeight: FontWeight.w400)),
              onTap: () {
                Navigator.pop(ctx);
                if (s == _current) return;
                _current = s;
                _retries = 0;
                _state.setPreferredQuality(s.label);
                _open(s);
              },
            ),
          const SizedBox(height: 8),
        ]),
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
    final v = _c?.value;
    if (v != null && v.duration > Duration.zero && v.duration < const Duration(hours: 12)) {
      return (pos: v.position, total: v.duration, seekable: true, live: false);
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
                    _roundIcon((_c?.value.isPlaying ?? false) ? Icons.pause : Icons.play_arrow, _togglePlay, big: true),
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
          width: 64,
          height: 64,
          padding: const EdgeInsets.all(6),
          decoration: BoxDecoration(color: MX.surface2, borderRadius: BorderRadius.circular(10)),
          child: Center(child: ChannelLogo(channel: ch, height: 40)),
        ),
        const SizedBox(width: 14),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(ch.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 24, fontWeight: FontWeight.w500)),
            if (ch.isLive)
              Row(children: [
                Container(width: 14, height: 14, decoration: const BoxDecoration(color: MX.live, shape: BoxShape.circle)),
                const SizedBox(width: 8),
                const Text('LIVE', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w400)),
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
        if (c != null && c.value.isInitialized)
          Center(child: AspectRatio(aspectRatio: c.value.aspectRatio, child: VideoPlayer(c))),
        if (_match != null && _match!.isLive) Positioned(left: 10, top: 10, child: _scoreBug(_match!)),
        if (_error != null) _errorOverlay(),
        if (_error == null && (_loading || (c?.value.isBuffering ?? false)))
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
    final c = _c;
    final playing = c?.value.isPlaying ?? false;
    final totalMs = p.total.inMilliseconds;
    final value = totalMs > 0 ? (p.pos.inMilliseconds / totalMs).clamp(0.0, 1.0) : 1.0;

    return Container(
      color: const Color(0xFF0E0E10),
      padding: const EdgeInsets.fromLTRB(8, 6, 8, 6),
      child: Row(children: [
        IconButton(iconSize: 38, icon: Icon(playing ? Icons.pause_rounded : Icons.play_arrow_rounded), onPressed: _togglePlay),
        Expanded(
          child: SliderTheme(
            data: SliderTheme.of(context).copyWith(
              trackHeight: 5,
              activeTrackColor: MX.orange,
              inactiveTrackColor: const Color(0xFF555555),
              thumbColor: Colors.white,
              overlayShape: SliderComponentShape.noOverlay,
              thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 10),
            ),
            child: Slider(
              value: value.toDouble(),
              onChanged: p.seekable
                  ? (v) => c?.seekTo(Duration(milliseconds: (v * totalMs).round()))
                  : (_) {},
            ),
          ),
        ),
        const SizedBox(width: 6),
        Text(
          totalMs > 0 ? '${Fmt.clock(p.pos)} / ${Fmt.clock(p.total)}' : 'LIVE',
          style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w400),
        ),
        IconButton(
          iconSize: 30,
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
              padding: const EdgeInsets.symmetric(vertical: 14),
              child: Column(children: [
                Icon(icon, size: 40),
                const SizedBox(height: 6),
                Text(label, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w400)),
              ]),
            ),
          ),
        );
    Widget sep() => Container(width: 1, height: 60, color: MX.border);
    return Container(
      color: const Color(0xFF0E0E10),
      child: Row(children: [
        item(Icons.replay_10, '-10s', () => _seekBy(-10)),
        sep(),
        item(Icons.forward_10, '+10s', () => _seekBy(10)),
        sep(),
        item(Icons.settings, _current?.label ?? 'Quality', _chooseQuality),
      ]),
    );
  }

  Widget _otherChannels() {
    final others = context.watch<AppState>().channels.where((c) => c.id != widget.channel.id).toList();
    if (others.isEmpty) return const SizedBox.shrink();
    return ListView(padding: const EdgeInsets.only(top: 14), children: [
      const Padding(
        padding: EdgeInsets.symmetric(horizontal: 16),
        child: Text('Vituo Vingine', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w500)),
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
