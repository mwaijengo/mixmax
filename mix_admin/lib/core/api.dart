import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

class ApiError implements Exception {
  ApiError(this.status, this.message);
  final int status;
  final String message;
  @override
  String toString() => message;
}

/// Thin client for the MixMax backend's /api/admin routes.
class AdminApi {
  AdminApi(this.baseUrl);

  String baseUrl;
  String? token;
  VoidCallback? onUnauthorized;
  final http.Client _client = http.Client();

  Uri _uri(String path) {
    final b = baseUrl.endsWith('/') ? baseUrl.substring(0, baseUrl.length - 1) : baseUrl;
    return Uri.parse('$b/admin$path');
  }

  Future<dynamic> _send(String method, String path, {Object? body, bool auth = true}) async {
    final req = http.Request(method, _uri(path));
    req.headers['Content-Type'] = 'application/json';
    req.headers['Accept'] = 'application/json';
    if (auth && token != null) req.headers['Authorization'] = 'Bearer $token';
    if (body != null) req.body = jsonEncode(body);

    http.Response res;
    try {
      res = await http.Response.fromStream(await _client.send(req).timeout(const Duration(seconds: 25)));
    } on TimeoutException {
      throw ApiError(0, 'The server took too long to respond. Is the backend running on port 4000?');
    } catch (_) {
      throw ApiError(0, 'Cannot reach $baseUrl. Start the backend (cd backend && npm run dev), then try again.');
    }

    dynamic data;
    try {
      data = res.body.isEmpty ? null : jsonDecode(utf8.decode(res.bodyBytes));
    } catch (_) {
      data = null;
    }

    if (res.statusCode >= 200 && res.statusCode < 300) return data;
    if (res.statusCode == 401 && auth) onUnauthorized?.call();
    final map = data is Map ? data : const {};
    throw ApiError(res.statusCode, (map['message'] ?? map['error'] ?? 'Error ${res.statusCode}').toString());
  }

  Future<String> login(String password) async {
    final r = await _send('POST', '/login', body: {'password': password}, auth: false);
    return (r as Map)['token'] as String;
  }

  Future<dynamic> get(String path) => _send('GET', path);
  Future<dynamic> post(String path, [Object? body]) => _send('POST', path, body: body ?? {});
  Future<dynamic> patch(String path, Object body) => _send('PATCH', path, body: body);
  Future<dynamic> put(String path, Object body) => _send('PUT', path, body: body);
  Future<dynamic> delete(String path) => _send('DELETE', path);

  Future<List<Map<String, dynamic>>> list(String path) async {
    final r = await get(path);
    final items = r is Map ? (r['items'] ?? const []) : r;
    return (items as List).map((e) => Map<String, dynamic>.from(e as Map)).toList();
  }
}
