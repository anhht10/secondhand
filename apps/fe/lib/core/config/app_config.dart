import 'package:flutter/foundation.dart';

/// Execution environments supported by ReMarket Flutter.
enum AppEnvironment {
  development,
  production;

  static AppEnvironment fromString(String value) {
    switch (value.trim().toLowerCase()) {
      case 'prod':
      case 'production':
        return AppEnvironment.production;
      default:
        return AppEnvironment.development;
    }
  }
}

/// Centralized application & environment configuration.
///
/// Supports Physical Android Device (via USB cable `adb reverse` or Wi-Fi LAN IP),
/// Android Emulator (`10.0.2.2`), and Web/Desktop (`localhost`).
///
/// Base URL can also be overridden at build/run time using:
/// `flutter run --dart-define=API_BASE_URL=http://192.168.2.119:3000/api/v1`
class AppConfig {
  const AppConfig({
    required this.environment,
    required this.apiBaseUrl,
    required this.enableNetworkLogging,
    this.connectTimeout = const Duration(seconds: 8),
    this.receiveTimeout = const Duration(seconds: 20),
    this.sendTimeout = const Duration(seconds: 15),
    this.aiReceiveTimeout = const Duration(seconds: 35),
  });

  final AppEnvironment environment;
  final String apiBaseUrl;
  final bool enableNetworkLogging;
  final Duration connectTimeout;
  final Duration receiveTimeout;
  final Duration sendTimeout;
  final Duration aiReceiveTimeout;

  /// Runtime-discovered reachable base URL on Android (when auto-probing
  /// switches between LAN IP `192.168.2.119`, USB `localhost`, or Emulator `10.0.2.2`).
  static String? _runtimeActiveBaseUrl;

  String get effectiveApiBaseUrl => _runtimeActiveBaseUrl ?? apiBaseUrl;

  static void setRuntimeActiveBaseUrl(String newBaseUrl) {
    final normalized = _normalizeBaseUrl(newBaseUrl);
    if (normalized.isNotEmpty) {
      _runtimeActiveBaseUrl = normalized;
    }
  }

  bool get isDevelopment => environment == AppEnvironment.development;
  bool get isProduction => environment == AppEnvironment.production;

  /// Compile-time environment name (`development` or `production`).
  static const String _rawEnv = String.fromEnvironment(
    'APP_ENV',
    defaultValue: 'development',
  );

  /// Compile-time override for `API_BASE_URL`.
  static const String _rawApiBaseUrl = String.fromEnvironment(
    'API_BASE_URL',
    defaultValue: '',
  );

  /// Default LAN IPv4 address of the development PC on Wi-Fi (`192.168.2.119`).
  /// Can also be overridden via `--dart-define=LAN_IP=192.168.x.x`.
  static const String defaultLanIp = String.fromEnvironment(
    'LAN_IP',
    defaultValue: '192.168.2.119',
  );

  /// Default Backend Port (`3000`).
  static const int defaultBackendPort = int.fromEnvironment(
    'BACKEND_PORT',
    defaultValue: 3000,
  );

  /// Ordered list of candidate API Base URLs to try when running on Android:
  /// 1. `http://localhost:3000/api/v1` (Physical device plugged in via USB cable with `adb reverse tcp:3000 tcp:3000`)
  /// 2. `http://192.168.2.119:3000/api/v1` (Physical device on the same Wi-Fi LAN)
  /// 3. `http://10.0.2.2:3000/api/v1` (Android Studio AVD Emulator)
  static List<String> get androidCandidateBaseUrls => <String>[
        'http://localhost:$defaultBackendPort/api/v1',
        'http://$defaultLanIp:$defaultBackendPort/api/v1',
        'http://10.0.2.2:$defaultBackendPort/api/v1',
      ];

  /// Resolves the default API Base URL according to the current target platform
  /// when `--dart-define=API_BASE_URL` is not explicitly provided.
  static String resolveDefaultBaseUrl({
    TargetPlatform? platformOverride,
    bool? isWebOverride,
  }) {
    if (_rawApiBaseUrl.trim().isNotEmpty) {
      return _normalizeBaseUrl(_rawApiBaseUrl.trim());
    }
    final isWeb = isWebOverride ?? kIsWeb;
    final platform = platformOverride ?? defaultTargetPlatform;
    if (!isWeb && platform == TargetPlatform.android) {
      return 'http://$defaultLanIp:$defaultBackendPort/api/v1';
    }
    return 'http://localhost:$defaultBackendPort/api/v1';
  }

  static String _normalizeBaseUrl(String url) {
    var trimmed = url.trim();
    while (trimmed.endsWith('/')) {
      trimmed = trimmed.substring(0, trimmed.length - 1);
    }
    return trimmed;
  }

  /// Creates the default [AppConfig] from compile-time `--dart-define` values
  /// and platform conventions.
  factory AppConfig.fromEnvironment({
    String? baseUrlOverride,
    AppEnvironment? environmentOverride,
    bool? enableLoggingOverride,
  }) {
    final env = environmentOverride ?? AppEnvironment.fromString(_rawEnv);
    final resolvedBaseUrl =
        baseUrlOverride != null && baseUrlOverride.trim().isNotEmpty
            ? _normalizeBaseUrl(baseUrlOverride)
            : resolveDefaultBaseUrl();

    return AppConfig(
      environment: env,
      apiBaseUrl: resolvedBaseUrl,
      enableNetworkLogging: enableLoggingOverride ??
          (env == AppEnvironment.development && kDebugMode),
    );
  }

  /// Extracts the HTTP(S) origin (e.g., `http://192.168.2.119:3000` or `http://localhost:3000`)
  /// from [effectiveApiBaseUrl].
  String get serverOrigin {
    final uri = Uri.tryParse(effectiveApiBaseUrl);
    if (uri != null && uri.hasScheme && uri.host.isNotEmpty) {
      final portPart = uri.hasPort ? ':${uri.port}' : '';
      return '${uri.scheme}://${uri.host}$portPart';
    }
    return 'http://localhost:$defaultBackendPort';
  }

  /// Resolves relative `/uploads/...` paths against [serverOrigin] and rewrites
  /// `http://localhost:3000/...` or `http://10.0.2.2:3000/...` image URLs to
  /// match the active [serverOrigin] so local Multer uploads render properly
  /// on physical Android devices as well as emulators.
  String resolveMediaUrl(String? rawUrl) {
    if (rawUrl == null || rawUrl.trim().isEmpty) {
      return '';
    }
    var trimmed = rawUrl.trim();
    if (trimmed.startsWith('/')) {
      return '$serverOrigin$trimmed';
    }
    final parsed = Uri.tryParse(trimmed);
    if (parsed != null &&
        (parsed.host == 'localhost' ||
            parsed.host == '127.0.0.1' ||
            parsed.host == '10.0.2.2')) {
      final originUri = Uri.tryParse(serverOrigin);
      if (originUri != null && originUri.host.isNotEmpty) {
        return parsed
            .replace(
              scheme: originUri.scheme,
              host: originUri.host,
              port: originUri.hasPort ? originUri.port : parsed.port,
            )
            .toString();
      }
    }
    return trimmed;
  }
}
