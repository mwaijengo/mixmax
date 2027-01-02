import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../models/models.dart';
import '../player/playback_http_headers.dart';
import 'web_stream_player.dart';

typedef NativeErrorCallback = void Function(String message, {bool needsRefresh});

/// Android Media3 ExoPlayer surface backed by OkHttp + Flutter SurfaceProducer.
/// Sends exact HTTP headers with cookie persistence, bounded RAM buffering,
/// automatic live recovery, and token-refresh signaling on mid-stream 401/403/410.
class NativeStreamPlayer extends StatefulWidget {
  final StreamInfo stream;
  final Map<String, String> headers;
  final PlayerSettings settings;
  final String initialQuality;
  final bool liveStream;
  final WebStreamController controller;
  final StreamStateCallback onState;
  final ValueChanged<List<String>> onQualities;
  final ValueChanged<String> onQualityChanged;
  final ValueChanged<double> onAspectRatio;
  final NativeErrorCallback onError;

  const NativeStreamPlayer({
    super.key,
    required this.stream,
    required this.headers,
    required this.settings,
    required this.initialQuality,
    this.liveStream = true,
    required this.controller,
    required this.onState,
    required this.onQualities,
    required this.onQualityChanged,
    required this.onAspectRatio,
    required this.onError,
  });

  @override
  State<NativeStreamPlayer> createState() => _NativeStreamPlayerState();
}

class _NativeStreamPlayerState extends State<NativeStreamPlayer> {
  static final _events = const EventChannel('mixmax/native_player_events')
      .receiveBroadcastStream()
      .asBroadcastStream();

  StreamSubscription<dynamic>? _subscription;
  int? _textureId;
  var _closed = false;
  late StreamStateCallback _onState = widget.onState;
  late ValueChanged<List<String>> _onQualities = widget.onQualities;
  late ValueChanged<String> _onQualityChanged = widget.onQualityChanged;
  late ValueChanged<double> _onAspectRatio = widget.onAspectRatio;
  late NativeErrorCallback _onError = widget.onError;

  @override
  void initState() {
    super.initState();
    widget.controller.useNative = true;
    _subscription = _events.listen(_onEvent);
    unawaited(_open());
  }

  @override
  void didUpdateWidget(covariant NativeStreamPlayer oldWidget) {
    super.didUpdateWidget(oldWidget);
    _onState = widget.onState;
    _onQualities = widget.onQualities;
    _onQualityChanged = widget.onQualityChanged;
    _onAspectRatio = widget.onAspectRatio;
    _onError = widget.onError;
    widget.controller.useNative = true;
  }

  String _clearKeyString(DrmInfo? drm) {
    if (drm == null || drm.type != 'clearkey' || drm.keys.isEmpty) return '';
    return drm.keys
        .where((k) => k.kid.isNotEmpty && k.key.isNotEmpty)
        .map((k) => '${k.kid}:${k.key}')
        .join(' ');
  }

  Future<void> _open() async {
    final mergedHeaders = mergePlaybackHeaders(
      widget.stream.url,
      fromApi: widget.headers.isEmpty ? null : widget.headers,
      fallbackUserAgent: widget.settings.userAgent,
    );
    final drm = widget.stream.drm;
    final drmType = drm?.type ?? 'none';
    final clearKey = _clearKeyString(drm);
    final licenseUrl = drmType == 'widevine' ? (drm?.licenseUrl ?? '') : '';
    try {
      final id = await widget.controller.openNative(
        url: widget.stream.url,
        headers: mergedHeaders,
        format: widget.stream.format,
        drm: drmType,
        clearKey: clearKey,
        licenseUrl: licenseUrl,
        quality: widget.initialQuality,
        liveStream: widget.liveStream,
        minBufferMs: widget.settings.minBufferMs,
        maxBufferMs: widget.settings.maxBufferMs,
        bufferForPlaybackMs: widget.settings.bufferForPlaybackMs,
        bufferForPlaybackAfterRebufferMs: widget.settings.bufferForPlaybackAfterRebufferMs,
      );
      if (!mounted || _closed) {
        if (id != null && id >= 0) {
          await widget.controller.disposeNative(id);
        }
        return;
      }
      if (id == null || id < 0) {
        _onError('Video haikuweza kuchezwa.');
        return;
      }
      setState(() => _textureId = id);
    } on PlatformException catch (error) {
      if (!mounted || _closed) return;
      _onError(error.message ?? 'Video haikuweza kuchezwa.');
    }
  }

  void _onEvent(dynamic raw) {
    if (_closed || raw is! Map) return;
    final event = Map<String, dynamic>.from(raw);
    final eventTexId = (event['textureId'] as num?)?.toInt();
    // Ignore late events emitted by a previously disposed player/channel.
    if (eventTexId != null && _textureId != null && eventTexId != _textureId) {
      return;
    }
    switch (event['type']) {
      case 'state':
        _onState(
          playing: event['playing'] as bool?,
          buffering: event['buffering'] as bool?,
          position: (event['position'] as num?)?.toDouble(),
          duration: (event['duration'] as num?)?.toDouble(),
        );
      case 'tracks':
        final qualities = (event['qualities'] as List<dynamic>? ?? const [])
            .map((item) => item.toString())
            .toList();
        if (qualities.isNotEmpty) _onQualities(qualities);
        final quality = event['activeQuality'] as String?;
        if (quality != null && quality.isNotEmpty) _onQualityChanged(quality);
      case 'videoSize':
        final width = (event['width'] as num?)?.toDouble() ?? 0;
        final height = (event['height'] as num?)?.toDouble() ?? 0;
        if (width > 0 && height > 0) {
          _onAspectRatio(width / height);
        }
      case 'error':
        _onError(
          event['message']?.toString() ?? 'Video haikuweza kuchezwa.',
          needsRefresh: event['needsRefresh'] == true,
        );
    }
  }

  @override
  void dispose() {
    _closed = true;
    widget.controller.useNative = false;
    final id = _textureId;
    _textureId = null;
    unawaited(_subscription?.cancel());
    if (id != null) {
      unawaited(widget.controller.disposeNative(id));
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final id = _textureId;
    return ColoredBox(
      color: Colors.black,
      child: id == null
          ? const SizedBox.expand()
          : SizedBox.expand(child: Texture(textureId: id)),
    );
  }
}
