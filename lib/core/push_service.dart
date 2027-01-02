import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

class PushNotificationEvent {
  final String title;
  final String body;
  final int? channelId;
  final int? notificationId;

  const PushNotificationEvent({
    required this.title,
    required this.body,
    this.channelId,
    this.notificationId,
  });

  factory PushNotificationEvent.fromMap(Map<dynamic, dynamic> map) {
    return PushNotificationEvent(
      title: (map['title'] ?? '').toString().trim(),
      body: (map['body'] ?? '').toString().trim(),
      channelId: int.tryParse((map['channelId'] ?? '').toString()),
      notificationId: int.tryParse((map['notificationId'] ?? '').toString()),
    );
  }
}

/// Bridges native Android Firebase Cloud Messaging (com.mixmax/push) to Flutter.
class PushService {
  static const _channel = MethodChannel('com.mixmax/push');

  String? _token;
  String? get token => _token;

  bool _initialized = false;
  void Function(String token)? onToken;

  final ValueNotifier<PushNotificationEvent?> pendingTap = ValueNotifier(null);
  final ValueNotifier<PushNotificationEvent?> foregroundMessage = ValueNotifier(null);

  Future<String?> init({void Function(String token)? onTokenChanged}) async {
    if (onTokenChanged != null) onToken = onTokenChanged;
    if (kIsWeb || !Platform.isAndroid) return null;

    if (!_initialized) {
      _initialized = true;
      _channel.setMethodCallHandler(_handleNativeCall);
    }

    try {
      final res = await _channel.invokeMethod<dynamic>('init');
      if (res is Map) {
        final tok = res['token']?.toString().trim();
        if (tok != null && tok.isNotEmpty) {
          _token = tok;
          onToken?.call(tok);
        }
        final initial = res['initialPayload'];
        if (initial is Map) {
          pendingTap.value = PushNotificationEvent.fromMap(initial);
        }
      }
    } catch (e) {
      if (kDebugMode) debugPrint('PushService.init: $e');
    }
    return _token;
  }

  Future<String?> refreshToken() async {
    if (kIsWeb || !Platform.isAndroid) return null;
    try {
      final tok = (await _channel.invokeMethod<dynamic>('getToken'))?.toString().trim();
      if (tok != null && tok.isNotEmpty) {
        _token = tok;
        return tok;
      }
    } catch (_) {}
    return _token;
  }

  Future<void> _handleNativeCall(MethodCall call) async {
    switch (call.method) {
      case 'onToken':
        final tok = call.arguments?.toString().trim();
        if (tok != null && tok.isNotEmpty) {
          _token = tok;
          onToken?.call(tok);
        }
      case 'onMessage':
        if (call.arguments is Map) {
          foregroundMessage.value = PushNotificationEvent.fromMap(call.arguments as Map);
        }
      case 'onNotificationTap':
        if (call.arguments is Map) {
          pendingTap.value = PushNotificationEvent.fromMap(call.arguments as Map);
        }
    }
  }

  PushNotificationEvent? takePendingTap() {
    final ev = pendingTap.value;
    pendingTap.value = null;
    return ev;
  }

  PushNotificationEvent? takeForegroundMessage() {
    final ev = foregroundMessage.value;
    foregroundMessage.value = null;
    return ev;
  }
}
