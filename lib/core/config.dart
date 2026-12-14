/// Build-time configuration.
///
/// Release build:
///   flutter build apk --release --dart-define=API_URL=https://api.yourdomain.co.tz/api
class AppConfig {
  static const String apiUrl = String.fromEnvironment(
    'API_URL',
    // 10.0.2.2 is the host machine from the Android emulator.
    defaultValue: 'http://10.0.2.2:4000/api',
  );

  static const Duration requestTimeout = Duration(seconds: 20);
}
