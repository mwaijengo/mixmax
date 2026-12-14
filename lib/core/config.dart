/// Build-time configuration.
///
/// Override when needed:
///   flutter build apk --release --dart-define=API_URL=https://your-host/api
///   flutter run --dart-define=API_URL=http://10.0.2.2:4000/api
class AppConfig {
  static const String apiUrl = String.fromEnvironment(
    'API_URL',
    // Production Railway API (release APKs / real phones).
    defaultValue: 'https://mixmax-production-35349966.up.railway.app/api',
  );

  static const Duration requestTimeout = Duration(seconds: 20);
}
