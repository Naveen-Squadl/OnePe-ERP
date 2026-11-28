/// Build-time configuration. Override with:
///   flutter run --dart-define=API_URL=https://api.example.com
///   flutter build apk --dart-define=LOCAL_MODE=true   (demo: no server, data kept on the device)
class AppConfig {
  static const apiUrl = String.fromEnvironment('API_URL', defaultValue: 'http://localhost:4000');

  /// Stand-alone demo build: every API call is answered by `LocalBackend` from on-device storage.
  static const localMode = bool.fromEnvironment('LOCAL_MODE', defaultValue: false);
  static const appName = 'OnePe ERP';
  static const version = '1.0.0';
}
