import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;

import 'config.dart';

class ApiException implements Exception {
  final int status;
  final String code;
  final String message;
  ApiException(this.status, this.code, this.message);

  bool get needsSubscription => status == 402;
  bool get isNetwork => status == 0;

  @override
  String toString() => message;
}

class Api {
  Api({http.Client? client}) : _client = client ?? http.Client();

  final http.Client _client;
  String? token;

  Uri _uri(String path, [Map<String, String>? query]) {
    final base = AppConfig.apiUrl.endsWith('/') ? AppConfig.apiUrl.substring(0, AppConfig.apiUrl.length - 1) : AppConfig.apiUrl;
    return Uri.parse('$base$path').replace(queryParameters: (query == null || query.isEmpty) ? null : query);
  }

  Map<String, String> get _headers => {
        'Content-Type': 'application/json',
        'Accept': 'application/json',
        if (token != null) 'Authorization': 'Bearer $token',
      };

  Future<dynamic> get(String path, {Map<String, String>? query}) =>
      _send(() => _client.get(_uri(path, query), headers: _headers));

  Future<dynamic> post(String path, [Object? body]) =>
      _send(() => _client.post(_uri(path), headers: _headers, body: jsonEncode(body ?? {})));

  Future<dynamic> patch(String path, [Object? body]) =>
      _send(() => _client.patch(_uri(path), headers: _headers, body: jsonEncode(body ?? {})));

  Future<dynamic> _send(Future<http.Response> Function() fn) async {
    http.Response res;
    try {
      res = await fn().timeout(AppConfig.requestTimeout);
    } on SocketException {
      throw ApiException(0, 'network', 'Hakuna mtandao. Angalia intaneti yako.');
    } on TimeoutException {
      throw ApiException(0, 'timeout', 'Muunganisho umechukua muda mrefu. Jaribu tena.');
    } on http.ClientException {
      throw ApiException(0, 'network', 'Imeshindikana kuunganisha na seva.');
    }

    dynamic body;
    try {
      body = res.body.isEmpty ? null : jsonDecode(utf8.decode(res.bodyBytes));
    } catch (_) {
      body = null;
    }

    if (res.statusCode >= 200 && res.statusCode < 300) return body;

    final map = body is Map ? body : const {};
    final code = (map['error'] ?? 'error').toString();
    final msg = (map['message'] ?? map['error'] ?? 'Hitilafu imetokea (${res.statusCode})').toString();
    throw ApiException(res.statusCode, code, msg);
  }
}
