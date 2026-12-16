import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../core/tanzania_radio_service.dart';

/// App-wide free Tanzania radio playback & directory controller.
/// Plays through `NativeRadioPlayer` (Media3 ExoPlayer + OkHttp) on Android so
/// audio keeps streaming seamlessly while browsing tabs.
class RadioController extends ChangeNotifier {
  RadioController({TanzaniaRadioService? service}) : _service = service ?? TanzaniaRadioService();

  static const _method = MethodChannel('mixmax/radio_player');
  static final _events = const EventChannel('mixmax/radio_player_events')
      .receiveBroadcastStream()
      .asBroadcastStream();

  final TanzaniaRadioService _service;
  StreamSubscription<dynamic>? _sub;
  SharedPreferences? _prefs;

  List<RadioStation> stations = List<RadioStation>.of(TanzaniaRadioService.curatedStations);
  Set<String> favorites = {};
  bool loadingList = false;
  bool listLoaded = false;

  RadioStation? current;
  bool playing = false;
  bool buffering = false;
  String nowPlayingTitle = '';
  String? error;

  Future<void> init() async {
    _prefs = await SharedPreferences.getInstance();
    favorites = (_prefs?.getStringList('radio_favorites') ?? const []).toSet();
    if (!kIsWeb && defaultTargetPlatform == TargetPlatform.android) {
      _sub ??= _events.listen(_onNativeEvent);
    }
    notifyListeners();
    unawaited(loadStations());
  }

  Future<void> loadStations({bool force = false}) async {
    if (loadingList || (listLoaded && !force)) return;
    loadingList = true;
    notifyListeners();
    try {
      final fetched = await _service.fetchStations();
      if (fetched.isNotEmpty) {
        stations = fetched;
        listLoaded = true;
      }
    } catch (_) {
      // Keep curated fallback list cleanly.
    } finally {
      loadingList = false;
      notifyListeners();
    }
  }

  bool isFavorite(String stationId) => favorites.contains(stationId);

  Future<void> toggleFavorite(String stationId) async {
    if (favorites.contains(stationId)) {
      favorites.remove(stationId);
    } else {
      favorites.add(stationId);
    }
    notifyListeners();
    await _prefs?.setStringList('radio_favorites', favorites.toList());
  }

  Future<void> playStation(RadioStation station) async {
    current = station;
    playing = false;
    buffering = true;
    nowPlayingTitle = '';
    error = null;
    notifyListeners();

    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) {
      buffering = false;
      error = 'Redio inacheza kwenye Android.';
      notifyListeners();
      return;
    }

    try {
      await _method.invokeMethod<void>('playUrl', {
        'url': station.streamUrl,
        'stationId': station.id,
      });
    } on PlatformException catch (e) {
      buffering = false;
      playing = false;
      error = e.message ?? 'Kituo hiki hakipatikani kwa sasa.';
      notifyListeners();
    }
  }

  Future<void> togglePlayPause() async {
    final s = current;
    if (s == null) return;
    if (error != null) {
      await playStation(s);
      return;
    }
    if (playing || buffering) {
      await pause();
    } else {
      try {
        await _method.invokeMethod<void>('play');
      } catch (_) {
        await playStation(s);
      }
    }
  }

  Future<void> pause() async {
    if (current == null && !playing) return;
    playing = false;
    buffering = false;
    notifyListeners();
    try {
      await _method.invokeMethod<void>('pause');
    } catch (_) {}
  }

  Future<void> stop() async {
    current = null;
    playing = false;
    buffering = false;
    nowPlayingTitle = '';
    error = null;
    notifyListeners();
    try {
      await _method.invokeMethod<void>('stop');
    } catch (_) {}
  }

  Future<void> next() async {
    if (stations.isEmpty) return;
    final idx = current == null ? -1 : stations.indexWhere((s) => s.id == current!.id);
    final nextIdx = (idx + 1) % stations.length;
    await playStation(stations[nextIdx]);
  }

  Future<void> previous() async {
    if (stations.isEmpty) return;
    final idx = current == null ? 0 : stations.indexWhere((s) => s.id == current!.id);
    final prevIdx = (idx - 1 + stations.length) % stations.length;
    await playStation(stations[prevIdx]);
  }

  void _onNativeEvent(dynamic raw) {
    if (raw is! Map) return;
    final map = Map<String, dynamic>.from(raw);
    final sid = map['stationId']?.toString();
    if (sid != null && sid.isNotEmpty && current != null && sid != current!.id) {
      return; // Ignore late events from a previously played station.
    }
    switch (map['type']) {
      case 'state':
        final stopped = map['stopped'] == true;
        if (stopped) {
          playing = false;
          buffering = false;
        } else {
          playing = map['playing'] == true;
          buffering = !playing && map['buffering'] == true;
          final title = (map['title'] ?? '').toString().trim();
          if (title.isNotEmpty) nowPlayingTitle = title;
          if (playing) error = null;
        }
        notifyListeners();
      case 'error':
        playing = false;
        buffering = false;
        error = map['message']?.toString() ?? 'Kituo hiki hakipatikani kwa sasa.';
        notifyListeners();
    }
  }

  @override
  void dispose() {
    _sub?.cancel();
    super.dispose();
  }
}
