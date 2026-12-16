import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:mixmax/models/models.dart';
import 'package:mixmax/player/cdn_token_headers.dart';
import 'package:mixmax/player/embed_api_resolver.dart';
import 'package:mixmax/player/gateway_stream_extractor.dart';
import 'package:mixmax/player/playback_http_headers.dart';

void main() {
  group('YouTube & public embed URL parsing', () {
    test('extracts ID from all YouTube URL variants', () {
      expect(extractYouTubeVideoId('https://www.youtube.com/watch?v=dQw4w9WgXcQ'), 'dQw4w9WgXcQ');
      expect(extractYouTubeVideoId('https://youtu.be/dQw4w9WgXcQ?si=abc123'), 'dQw4w9WgXcQ');
      expect(extractYouTubeVideoId('https://www.youtube.com/live/jfKfPfyJRdk?feature=share'), 'jfKfPfyJRdk');
      expect(extractYouTubeVideoId('https://m.youtube.com/shorts/abc123XYZ_0'), 'abc123XYZ_0');
      expect(extractYouTubeVideoId('https://www.youtube-nocookie.com/embed/9bZkp7q19f0'), '9bZkp7q19f0');
      expect(
        extractYouTubeVideoId('https://www.youtube.com/watch?v=dQw4w9WgXcQ|Referer=https://example.com/'),
        'dQw4w9WgXcQ',
      );
      expect(extractYouTubeVideoId('https://cdn.example.com/live/index.m3u8'), isNull);
    });

    test('StreamInfo routes YouTube links exclusively to youtube engine with clean headers', () {
      final stream = StreamInfo(url: 'https://www.youtube.com/live/jfKfPfyJRdk');
      expect(stream.isYouTube, isTrue);
      expect(stream.youTubeId, 'jfKfPfyJRdk');
      expect(stream.isGateway, isFalse);
      expect(
        PlayerEngines.orderFor(stream, const PlayerSettings(), 'auto'),
        const ['youtube'],
      );
      final headers = mergePlaybackHeaders('https://www.youtube.com/embed/jfKfPfyJRdk');
      expect(headers['User-Agent'], playbackChromeUserAgent);
      expect(headers.containsKey('X-Requested-With'), isFalse);
      expect(headers.containsKey('Origin'), isFalse);
    });

    test('public embed services (Vimeo/Dailymotion) route to webview without X-Requested-With', () {
      const vimeo = 'https://vimeo.com/123456789';
      expect(isPublicEmbedService(vimeo), isTrue);
      expect(EmbedApiResolver.isGatewayUrl(vimeo), isFalse);
      final stream = StreamInfo(url: vimeo);
      expect(stream.isGateway, isTrue);
      expect(PlayerEngines.orderFor(stream, const PlayerSettings(), 'auto'), const ['webview']);
      final wvHeaders = webViewLoadHeaders(mergePlaybackHeaders(vimeo), vimeo);
      expect(wvHeaders.containsKey('X-Requested-With'), isFalse);
      expect(wvHeaders.containsKey('User-Agent'), isFalse);
      expect(wvHeaders.containsKey('Origin'), isFalse);
    });
  });

  group('Playback HTTP headers', () {
    test('direct m3u8 gets Chrome UA and player headers without auto stream-host Origin/Referer', () {
      final headers = mergePlaybackHeaders('http://cdn.example/live/index.m3u8');
      expect(headers['User-Agent'], playbackChromeUserAgent);
      expect(headers['Accept'], '*/*');
      expect(headers['Connection'], 'keep-alive');
      expect(headers.containsKey('Origin'), isFalse);
      expect(headers.containsKey('Referer'), isFalse);
    });

    test('replaces legacy MixMax/1.0 fallback or channel User-Agent with Chrome Mobile UA', () {
      final headers = mergePlaybackHeaders(
        'https://cdn.example/live/stream.m3u8',
        fromApi: {'User-Agent': 'MixMax/1.0 (Android)'},
        fallbackUserAgent: 'MixMax/1.0 (Android)',
      );
      expect(headers['User-Agent'], playbackChromeUserAgent);
    });

    test('preserves explicit admin headers and deduplicates case-insensitively', () {
      final headers = mergePlaybackHeaders(
        'https://cdn.example/live/index.m3u8',
        fromApi: {
          'origin': 'https://tv.example',
          'referer': 'https://tv.example/',
          'user-agent': 'CustomTV/2.0',
          'authorization': 'Bearer secret',
        },
      );
      expect(headers['Origin'], 'https://tv.example');
      expect(headers['Referer'], 'https://tv.example/');
      expect(headers['User-Agent'], 'CustomTV/2.0');
      expect(headers['Authorization'], 'Bearer secret');
      expect(headers.keys.where((k) => k.toLowerCase() == 'user-agent').length, 1);
      expect(headers.keys.where((k) => k.toLowerCase() == 'referer').length, 1);
    });

    test('parses inline pipe headers cleanly on StreamInfo', () {
      final stream = StreamInfo(
        url: 'https://cdn.example/live/ch1.m3u8|Referer=https://portal.example/&Origin=https://portal.example',
      );
      expect(stream.url, 'https://cdn.example/live/ch1.m3u8');
      expect(stream.headers['Referer'], 'https://portal.example/');
      expect(stream.headers['Origin'], 'https://portal.example');
      expect(stream.externalFriendly, isFalse);
    });

    test('extracts JSON headers stored inside drm.licenseUrl (JamboPlus compatibility)', () {
      final stream = StreamInfo.fromJson({
        'url': 'https://cdn.example/live/ch1.m3u8',
        'format': 'hls',
        'drm': {
          'type': 'widevine',
          'licenseUrl': '{"ref":"https://portal.example/","orig":"https://portal.example","ua":"CustomUA/1.0"}',
          'keys': [],
        },
        'headers': {},
      });
      expect(stream.headers['Referer'], 'https://portal.example/');
      expect(stream.headers['Origin'], 'https://portal.example');
      expect(stream.headers['User-Agent'], 'CustomUA/1.0');
      expect(stream.drm, isNull);
    });

    test('decodes tokenized Azam/Nagra tok_<jwt> Referer and Origin', () {
      final payload = base64Url
          .encode(utf8.encode(jsonEncode({'url': 'https://azam.example/watch'})))
          .replaceAll('=', '');
      final header = base64Url.encode(utf8.encode('{}')).replaceAll('=', '');
      final url = 'https://cdn.example/tok_$header.$payload.sig/index.m3u8';
      expect(CdnTokenHeaders.isTokenizedCdnUrl(url), isTrue);
      expect(isGatewayPlaybackUrl(url), isFalse);
      final headers = mergePlaybackHeaders(url);
      expect(headers['Origin'], 'https://azam.example');
      expect(headers['Referer'], 'https://azam.example/');
    });

    test('builds pageRetryHeaders when Referer was not initially sent', () {
      final initial = mergePlaybackHeaders('https://cdn.example:8443/live/ch.m3u8');
      final retry = pageRetryHeaders(initial, 'https://cdn.example:8443/live/ch.m3u8');
      expect(retry, isNotNull);
      expect(retry!['Origin'], 'https://cdn.example:8443');
      expect(retry['Referer'], 'https://cdn.example:8443/');
      expect(pageRetryHeaders(retry, 'https://cdn.example:8443/live/ch.m3u8'), isNull);
    });

    test('classifies direct IPTV vs PHP/HTML/HTTPS web pages accurately (matching JamboPlus)', () {
      expect(isDirectMediaUrl('http://10.0.0.8:8080/live/user/pass/1'), isTrue);
      expect(isGatewayPlaybackUrl('http://10.0.0.8:8080/live/user/pass/1'), isFalse);
      expect(isDirectMediaUrl('https://iptv.example/channel/azam1'), isTrue);
      expect(isGatewayPlaybackUrl('https://play.example/player.php?id=1'), isTrue);
      expect(isGatewayPlaybackUrl('https://embed.example/embed/channel1'), isTrue);
      expect(isGatewayPlaybackUrl('https://watch.example/watch/azam1'), isTrue);

      final gw = StreamInfo(url: 'https://play.example/player.php?id=1');
      expect(PlayerEngines.orderFor(gw, const PlayerSettings(), 'auto'), const ['webview']);

      // Explicit format override keeps extension-less HTTPS streams on ExoPlayer.
      final explicitHls = StreamInfo(url: 'https://cdn.example/stream/123', format: 'hls');
      expect(explicitHls.isGateway, isFalse);
      expect(PlayerEngines.orderFor(explicitHls, const PlayerSettings(), 'auto').first, 'exo');
    });
  });

  group('GatewayStreamExtractor', () {
    test('decrypts XOR encrypted stream and ClearKey from gateway HTML', () {
      const key = 'secretKey123';
      String xorEnc(String plain) {
        final bytes = utf8.encode(plain);
        final out = List<int>.generate(bytes.length, (i) => bytes[i] ^ key.codeUnitAt(i % key.length));
        return base64.encode(out);
      }

      final html = '''
        <script>
          const keyPart = "$key";
          const encryptedMpd = "${xorEnc('https://cdn.example/live/ch.mpd')}";
          const encryptedClearKey = "${xorEnc('00112233445566778899aabbccddeeff:ffeeddccbbaa99887766554433221100')}";
        </script>
      ''';
      final extracted = GatewayStreamExtractor.extract(html);
      expect(extracted, isNotNull);
      expect(extracted!.streamUrl, 'https://cdn.example/live/ch.mpd');
      expect(extracted.isHls, isFalse);
      expect(extracted.clearKeyRaw, '00112233445566778899aabbccddeeff:ffeeddccbbaa99887766554433221100');
    });
  });
}
