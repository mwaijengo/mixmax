import 'dart:convert';

/// Decrypted stream payload from PHP / HTML gateway pages.
class GatewayExtracted {
  const GatewayExtracted({
    required this.streamUrl,
    this.isHls = false,
    this.licenseUrl = '',
    this.authToken = '',
    this.clearKeyRaw = '',
  });

  final String streamUrl;
  final bool isHls;
  final String licenseUrl;
  final String authToken;
  final String clearKeyRaw;
}

/// Extracts direct HLS/DASH URLs and DRM keys from PHP/HTML gateway responses.
class GatewayStreamExtractor {
  static const _streamFields = [
    'encryptedMpd',
    'encryptedStream',
    'encryptedUrl',
    'encryptedHls',
    'encryptedDash',
    'encryptedManifest',
  ];
  static const _licenseFields = [
    'encryptedLicense',
    'encryptedLicence',
    'encryptedDrm',
    'encryptedWidevine',
    'encryptedLicenseUrl',
  ];
  static const _tokenFields = [
    'encryptedToken',
    'encryptedAuth',
    'encryptedAuthToken',
  ];
  static const _keyFields = ['keyPart', 'key', 'xorKey', 'decryptKey'];
  static const _clearKeyFields = [
    'encryptedClearKey',
    'encryptedClearKeys',
    'encryptedKeys',
  ];

  static GatewayExtracted? extract(String html) {
    if (html.isEmpty) return null;
    final blocked = html.trim().toLowerCase() == 'blocked' ||
        (html.length < 200 && html.toLowerCase().contains('blocked'));
    if (blocked) return null;

    final v2Match = RegExp(r'''window\.__PLAYER_CONFIG__\s*=\s*["']([^"']+)["']''').firstMatch(html);
    if (v2Match != null) {
      final configPayload = v2Match.group(1);
      if (configPayload != null && configPayload.isNotEmpty) {
        const v2Key = 'C9aK2t8wS5m1vTvN3uR7hD4tV8s6c2b1x0y9z8w7v6u5t4s3r2q1';
        final decryptedJson = _xorDecrypt(configPayload, v2Key);
        if (decryptedJson.isNotEmpty) {
          try {
            final json = jsonDecode(decryptedJson);
            if (json is Map) {
              final keyPart = json['keyPart'] as String? ?? '';
              final payloadEnc = json['payload'] as String? ?? '';
              final keysEnc = json['keys'] as String? ?? '';
              final streamUrl = (payloadEnc.isNotEmpty && keyPart.isNotEmpty)
                  ? _xorDecrypt(payloadEnc, keyPart)
                  : '';
              final clearKeyRaw = (keysEnc.isNotEmpty && keyPart.isNotEmpty)
                  ? _xorDecrypt(keysEnc, keyPart)
                  : '';
              if (streamUrl.isNotEmpty) {
                return GatewayExtracted(
                  streamUrl: streamUrl,
                  isHls: streamUrl.toLowerCase().contains('.m3u8'),
                  clearKeyRaw: clearKeyRaw,
                );
              }
            }
          } catch (_) {}
        }
      }
    }

    final fields = _parseFields(html, requireStream: true);
    if (fields != null) {
      return GatewayExtracted(
        streamUrl: fields.streamUrl,
        isHls: fields.streamUrl.toLowerCase().contains('.m3u8'),
        licenseUrl: fields.licenseUrl,
        authToken: fields.authToken,
        clearKeyRaw: fields.clearKeyRaw,
      );
    }

    return null;
  }

  static _ParsedFields? _parseFields(String html, {required bool requireStream}) {
    final keyPart = _pickQuoted(html, _keyFields);
    if (keyPart == null || keyPart.isEmpty) return null;

    var streamUrl = '';
    for (final name in _streamFields) {
      final enc = _pickQuoted(html, [name]);
      if (enc != null && enc.isNotEmpty) {
        streamUrl = _xorDecrypt(enc, keyPart);
        if (streamUrl.isNotEmpty) break;
      }
    }
    if (requireStream && (streamUrl.isEmpty || !streamUrl.toLowerCase().startsWith('http'))) {
      return null;
    }

    var licenseUrl = '';
    for (final name in _licenseFields) {
      final enc = _pickQuoted(html, [name]);
      if (enc != null && enc.isNotEmpty) {
        licenseUrl = _xorDecrypt(enc, keyPart);
        if (licenseUrl.isNotEmpty) break;
      }
    }

    var authToken = '';
    for (final name in _tokenFields) {
      final enc = _pickQuoted(html, [name]);
      if (enc != null && enc.isNotEmpty) {
        authToken = _xorDecrypt(enc, keyPart);
        if (authToken.isNotEmpty) break;
      }
    }

    var clearKeyRaw = '';
    for (final name in _clearKeyFields) {
      final enc = _pickQuoted(html, [name]);
      if (enc != null && enc.isNotEmpty) {
        clearKeyRaw = _xorDecrypt(enc, keyPart);
        if (clearKeyRaw.isNotEmpty) break;
      }
    }

    return _ParsedFields(
      streamUrl: streamUrl,
      licenseUrl: licenseUrl,
      authToken: authToken,
      clearKeyRaw: clearKeyRaw,
    );
  }

  static String? _pickQuoted(String html, List<String> names) {
    for (final name in names) {
      final escaped = RegExp.escape(name);
      final patterns = [
        RegExp('$escaped[\\s=:]+"([^"]+)"', caseSensitive: false),
        RegExp("$escaped[\\s=:]+'([^']+)'", caseSensitive: false),
        RegExp('["\']$escaped["\']\\s*:\\s*"([^"]+)"', caseSensitive: false),
        RegExp('["\']$escaped["\']\\s*:\\s*\'([^\']+)\'', caseSensitive: false),
        RegExp('$escaped\\s*=\\s*`([^`]+)`', caseSensitive: false),
      ];
      for (final re in patterns) {
        final v = re.firstMatch(html)?.group(1)?.trim();
        if (v != null && v.isNotEmpty) return v;
      }
    }
    return null;
  }

  static String _xorDecrypt(String enc, String key) {
    if (enc.isEmpty || key.isEmpty) return '';
    try {
      final raw = base64.decode(enc);
      final out = List<int>.generate(raw.length, (i) => raw[i] ^ key.codeUnitAt(i % key.length));
      return utf8.decode(out, allowMalformed: true).trim();
    } catch (_) {
      return '';
    }
  }
}

class _ParsedFields {
  const _ParsedFields({
    this.streamUrl = '',
    this.licenseUrl = '',
    this.authToken = '',
    this.clearKeyRaw = '',
  });

  final String streamUrl;
  final String licenseUrl;
  final String authToken;
  final String clearKeyRaw;
}
