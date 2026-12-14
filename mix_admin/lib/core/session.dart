import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'api.dart';

/// Holds the login state and the server address.
class Session extends ChangeNotifier {
  Session._(this._prefs, this.api);

  final SharedPreferences _prefs;
  final AdminApi api;

  /// Changes on every login so screens rebuild with fresh state.
  int epoch = 0;

  static const _envUrl = String.fromEnvironment('API_URL');
  static const _prodUrl = 'https://mixmax-production-35349966.up.railway.app/api';

  /// Always the Railway API. For a local backend run with
  /// --dart-define=API_URL=http://10.0.2.2:4000/api (emulator) or http://localhost:4000/api.
  static String defaultUrl() => _envUrl.isNotEmpty ? _envUrl : _prodUrl;

  static Future<Session> create() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove('baseUrl'); // legacy override from the removed server-address dialog
    final api = AdminApi(defaultUrl())..token = prefs.getString('token');
    final s = Session._(prefs, api);
    api.onUnauthorized = s.logout;
    return s;
  }

  bool get loggedIn => api.token != null;
  String get baseUrl => api.baseUrl;

  Future<void> login(String password) async {
    final token = await api.login(password);
    api.token = token;
    await _prefs.setString('token', token);
    epoch++;
    notifyListeners();
  }

  void logout() {
    if (api.token == null) return;
    api.token = null;
    _prefs.remove('token');
    notifyListeners();
  }
}
