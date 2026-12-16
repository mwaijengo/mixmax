import 'dart:convert';

import 'package:http/http.dart' as http;

/// A free Tanzanian FM / online radio station.
class RadioStation {
  final String id;
  final String name;
  final String streamUrl;
  final String? logoUrl;
  final String category; // muziki | habari | michezo | dini | burudani
  final String city;
  final String? frequency;
  final String codec;
  final int bitrate;
  final int votes;

  const RadioStation({
    required this.id,
    required this.name,
    required this.streamUrl,
    this.logoUrl,
    this.category = 'burudani',
    this.city = 'Tanzania',
    this.frequency,
    this.codec = 'MP3',
    this.bitrate = 128,
    this.votes = 0,
  });

  String get subtitle {
    final parts = <String>[
      if (frequency != null && frequency!.isNotEmpty) frequency!,
      if (city.isNotEmpty) city,
    ];
    return parts.isEmpty ? 'Tanzania' : parts.join(' · ');
  }

  String get initials {
    final words = name.trim().split(RegExp(r'\s+')).where((w) => w.isNotEmpty).toList();
    if (words.isEmpty) return 'FM';
    if (words.length == 1) {
      return words.first.substring(0, words.first.length.clamp(1, 3)).toUpperCase();
    }
    return '${words[0][0]}${words[1][0]}'.toUpperCase();
  }
}

/// Fetches all verified Tanzanian radio stations (matching radio-tanzania.com)
/// from the public Radio Browser directory with multi-mirror failover and
/// curated top Tanzanian FM stations as instant fallback / priority ordering.
class TanzaniaRadioService {
  TanzaniaRadioService({http.Client? client}) : _client = client ?? http.Client();

  final http.Client _client;

  static const _mirrors = [
    'https://de1.api.radio-browser.info/json/stations/bycountrycodeexact/TZ?hidebroken=true&order=votes&reverse=true&limit=250',
    'https://at1.api.radio-browser.info/json/stations/bycountrycodeexact/TZ?hidebroken=true&order=votes&reverse=true&limit=250',
    'https://nl1.api.radio-browser.info/json/stations/bycountrycodeexact/TZ?hidebroken=true&order=votes&reverse=true&limit=250',
  ];

  /// Priority curated Tanzanian FM stations (used to enrich frequency/city/ordering
  /// and guarantee playback even if a Radio Browser mirror is temporarily unreachable).
  static const List<RadioStation> curatedStations = [
    RadioStation(
      id: 'tz-clouds-fm',
      name: 'Clouds FM',
      streamUrl: 'http://eu6.fastcast4u.com:5306/;',
      logoUrl: 'https://cloudsmedia.co.tz/build/assets/clouds_icon-4199f5a8.png',
      category: 'muziki',
      city: 'Dar es Salaam',
      frequency: '88.5 FM',
      votes: 9999,
    ),
    RadioStation(
      id: 'tz-east-africa-radio',
      name: 'East Africa Radio',
      streamUrl: 'https://eatv.radioca.st/stream',
      category: 'muziki',
      city: 'Dar es Salaam',
      frequency: '88.1 FM',
      bitrate: 64,
      votes: 9990,
    ),
    RadioStation(
      id: 'tz-radio-one',
      name: 'Radio One Stereo',
      streamUrl: 'https://radioonetanzania.radioca.st/stream',
      category: 'habari',
      city: 'Dar es Salaam',
      frequency: '89.7 FM',
      bitrate: 192,
      votes: 9980,
    ),
    RadioStation(
      id: 'tz-efm',
      name: 'E-FM Radio',
      streamUrl: 'https://efmradio-atunwadigital.streamguys1.com/efmradio',
      category: 'michezo',
      city: 'Dar es Salaam',
      frequency: '93.7 FM',
      votes: 9970,
    ),
    RadioStation(
      id: 'tz-tbc-taifa',
      name: 'TBC Taifa',
      streamUrl: 'https://a4.asurahosting.com:8210/radio.mp3',
      category: 'habari',
      city: 'Dar es Salaam',
      frequency: '94.6 FM',
      votes: 9960,
    ),
    RadioStation(
      id: 'tz-capital-radio',
      name: 'Capital Radio',
      streamUrl: 'https://capitalradio.radioca.st/stream',
      category: 'habari',
      city: 'Dar es Salaam',
      frequency: '101.3 FM',
      bitrate: 64,
      votes: 9950,
    ),
    RadioStation(
      id: 'tz-kiss-fm',
      name: 'Kiss FM Tanzania',
      streamUrl: 'https://s3.radio.co/sbe50ddddb/listen',
      category: 'muziki',
      city: 'Mwanza / Dar',
      frequency: '89.0 FM',
      votes: 9940,
    ),
    RadioStation(
      id: 'tz-times-fm',
      name: 'Times FM',
      streamUrl: 'https://stream.zeno.fm/3aorzyvpaymuv',
      category: 'muziki',
      city: 'Dar es Salaam',
      frequency: '100.5 FM',
      votes: 9930,
    ),
    RadioStation(
      id: 'tz-crown-fm',
      name: 'Crown FM',
      streamUrl: 'https://radio.crownmedia.co.tz:8443/crown',
      logoUrl: 'https://crownmedia.co.tz/wp-content/uploads/2024/04/CROWN-FM.jpg',
      category: 'muziki',
      city: 'Dar es Salaam',
      frequency: '92.1 FM',
      votes: 9920,
    ),
    RadioStation(
      id: 'tz-radio-maria',
      name: 'Radio Maria Tanzania',
      streamUrl: 'http://dreamsiteradiocp2.com:8034/stream',
      category: 'dini',
      city: 'Dar es Salaam',
      frequency: '89.1 FM',
      codec: 'AAC+',
      bitrate: 32,
      votes: 9910,
    ),
    RadioStation(
      id: 'tz-tff-radio',
      name: 'TFF Radio',
      streamUrl: 'https://edge.mixlr.com/channel/ofrkn',
      category: 'michezo',
      city: 'Dar es Salaam',
      frequency: 'Online',
      votes: 9900,
    ),
    RadioStation(
      id: 'tz-wapo-radio',
      name: 'WAPO Radio',
      streamUrl: 'https://cast3.my-control-panel.com/proxy/john1236/stream',
      category: 'dini',
      city: 'Dar es Salaam',
      frequency: '98.1 FM',
      votes: 9890,
    ),
    RadioStation(
      id: 'tz-jambo-fm',
      name: 'Jambo FM',
      streamUrl: 'https://cast3.asurahosting.com/proxy/jambocom/stream',
      category: 'burudani',
      city: 'Shinyanga',
      frequency: '93.1 FM',
      codec: 'AAC+',
      votes: 9880,
    ),
    RadioStation(
      id: 'tz-ebony-fm',
      name: 'Ebony FM',
      streamUrl: 'https://stream.zeno.fm/zedt9fv1w0hvv',
      category: 'muziki',
      city: 'Iringa / Mbeya',
      frequency: '88.2 FM',
      votes: 9870,
    ),
    RadioStation(
      id: 'tz-radio-uhai',
      name: 'Radio Uhai',
      streamUrl: 'https://s2.citrus3.com:8050/stream',
      logoUrl: 'https://www.radiouhai.co.tz/favicon/apple-touch-icon.png',
      category: 'dini',
      city: 'Tabora',
      frequency: '94.1 FM',
      codec: 'AAC',
      votes: 9860,
    ),
    RadioStation(
      id: 'tz-sibuka-fm',
      name: 'Sibuka FM',
      streamUrl: 'https://cast1.my-control-panel.com/proxy/sibukafm/sibuka',
      category: 'burudani',
      city: 'Dar es Salaam',
      frequency: '94.5 FM',
      votes: 9850,
    ),
    RadioStation(
      id: 'tz-radio-kwizera',
      name: 'Radio Kwizera',
      streamUrl: 'https://uk4-vn.mixstream.net/:8052/;listen.mp3',
      category: 'habari',
      city: 'Ngara / Kigoma',
      frequency: '97.9 FM',
      votes: 9840,
    ),
    RadioStation(
      id: 'tz-nuru-fm',
      name: 'Nuru FM',
      streamUrl: 'https://radiotadio.co.tz/nuru-fm-stream',
      category: 'burudani',
      city: 'Iringa',
      frequency: '93.5 FM',
      votes: 9830,
    ),
  ];

  static String _norm(String s) => s.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]'), '');

  static bool _isValidLogoUrl(String? raw) {
    final u = (raw ?? '').trim().toLowerCase();
    if (u.isEmpty || (!u.startsWith('http://') && !u.startsWith('https://'))) return false;
    if (u.endsWith('.m3u') || u.endsWith('.m3u8') || u.endsWith('.pls') || u.endsWith('.mp3') || u.endsWith('.aac')) {
      return false;
    }
    return true;
  }

  static String _inferCategory(String name, String tags) {
    final hay = '${name.toLowerCase()} ${tags.toLowerCase()}';
    if (hay.contains('sport') || hay.contains('soccer') || hay.contains('tff') || hay.contains('michezo') || hay.contains('e-fm') || hay.contains('efm')) {
      return 'michezo';
    }
    if (hay.contains('christian') ||
        hay.contains('catholic') ||
        hay.contains('gospel') ||
        hay.contains('islamic') ||
        hay.contains('quran') ||
        hay.contains('maria') ||
        hay.contains('mungu') ||
        hay.contains('injili') ||
        hay.contains('wapo') ||
        hay.contains('uhai') ||
        hay.contains('heaven') ||
        hay.contains('mbingu') ||
        hay.contains('shammah') ||
        hay.contains('bethel') ||
        hay.contains('glorious') ||
        hay.contains('safina') ||
        hay.contains('religion')) {
      return 'dini';
    }
    if (hay.contains('news') || hay.contains('habari') || hay.contains('taifa') || hay.contains('capital') || hay.contains('radio one') || hay.contains('kwizera') || hay.contains('talk')) {
      return 'habari';
    }
    if (hay.contains('music') ||
        hay.contains('pop') ||
        hay.contains('bongo') ||
        hay.contains('hits') ||
        hay.contains('clouds') ||
        hay.contains('kiss') ||
        hay.contains('times') ||
        hay.contains('crown') ||
        hay.contains('east africa') ||
        hay.contains('ebony') ||
        hay.contains('afro') ||
        hay.contains('taarab') ||
        hay.contains('tamu')) {
      return 'muziki';
    }
    return 'burudani';
  }

  Future<List<RadioStation>> fetchStations() async {
    List<dynamic>? rawList;
    for (final mirror in _mirrors) {
      try {
        final res = await _client
            .get(Uri.parse(mirror), headers: const {'User-Agent': 'MixMax/1.0', 'Accept': 'application/json'})
            .timeout(const Duration(seconds: 10));
        if (res.statusCode >= 200 && res.statusCode < 300) {
          final decoded = jsonDecode(utf8.decode(res.bodyBytes));
          if (decoded is List && decoded.isNotEmpty) {
            rawList = decoded;
            break;
          }
        }
      } catch (_) {
        continue;
      }
    }

    if (rawList == null) {
      return List<RadioStation>.of(curatedStations);
    }

    final curatedByName = <String, RadioStation>{
      for (final s in curatedStations) _norm(s.name): s,
    };
    final curatedByUrl = <String, RadioStation>{
      for (final s in curatedStations) s.streamUrl.trim().toLowerCase(): s,
    };

    final merged = <RadioStation>[];
    final seenUrls = <String>{};
    final seenNames = <String>{};

    // Keep curated popular Tanzanian FM stations first, enriched with any fresher logo/bitrate from live API.
    final apiByUrl = <String, Map>{};
    final apiByName = <String, Map>{};
    for (final item in rawList) {
      if (item is! Map) continue;
      final url = (item['url_resolved'] ?? item['url'] ?? '').toString().trim();
      final name = (item['name'] ?? '').toString().trim();
      if (url.isEmpty || name.isEmpty) continue;
      apiByUrl[url.toLowerCase()] = item;
      apiByName[_norm(name)] = item;
    }

    for (final c in curatedStations) {
      final apiMatch = apiByUrl[c.streamUrl.toLowerCase()] ?? apiByName[_norm(c.name)];
      final apiLogo = apiMatch?['favicon']?.toString().trim();
      final logo = _isValidLogoUrl(c.logoUrl)
          ? c.logoUrl
          : (_isValidLogoUrl(apiLogo) ? apiLogo : null);
      final apiUrl = (apiMatch?['url_resolved'] ?? '').toString().trim();
      final streamUrl = (apiUrl.startsWith('http://') || apiUrl.startsWith('https://')) ? apiUrl : c.streamUrl;
      merged.add(RadioStation(
        id: c.id,
        name: c.name,
        streamUrl: streamUrl,
        logoUrl: logo,
        category: c.category,
        city: c.city,
        frequency: c.frequency,
        codec: (apiMatch?['codec']?.toString().trim().isNotEmpty == true) ? apiMatch!['codec'].toString().trim() : c.codec,
        bitrate: (apiMatch?['bitrate'] as num?)?.toInt() ?? c.bitrate,
        votes: c.votes,
      ));
      seenUrls.add(streamUrl.toLowerCase());
      seenUrls.add(c.streamUrl.toLowerCase());
      seenNames.add(_norm(c.name));
    }

    for (final item in rawList) {
      if (item is! Map) continue;
      final name = (item['name'] ?? '').toString().trim();
      final url = (item['url_resolved'] ?? item['url'] ?? '').toString().trim();
      if (name.isEmpty || url.isEmpty) continue;
      if (!url.startsWith('http://') && !url.startsWith('https://')) continue;
      // Skip stations explicitly marked broken
      if (item['lastcheckok'] == 0) continue;

      final urlKey = url.toLowerCase();
      final nameKey = _norm(name);
      if (seenUrls.contains(urlKey) || seenNames.contains(nameKey)) continue;
      if (curatedByUrl.containsKey(urlKey) || curatedByName.containsKey(nameKey)) continue;

      seenUrls.add(urlKey);
      seenNames.add(nameKey);

      final tags = (item['tags'] ?? '').toString();
      final state = (item['state'] ?? '').toString().trim();
      final favicon = item['favicon']?.toString().trim();
      final codec = (item['codec'] ?? 'MP3').toString().trim();
      final bitrate = (item['bitrate'] as num?)?.toInt() ?? 0;
      final votes = (item['votes'] as num?)?.toInt() ?? 0;
      final uuid = (item['stationuuid'] ?? urlKey).toString();

      merged.add(RadioStation(
        id: uuid,
        name: name,
        streamUrl: url,
        logoUrl: _isValidLogoUrl(favicon) ? favicon : null,
        category: _inferCategory(name, tags),
        city: state.isNotEmpty ? state : 'Tanzania',
        codec: codec.isEmpty || codec.toUpperCase() == 'UNKNOWN' ? 'LIVE' : codec.toUpperCase(),
        bitrate: bitrate,
        votes: votes,
      ));
    }

    return merged;
  }
}
