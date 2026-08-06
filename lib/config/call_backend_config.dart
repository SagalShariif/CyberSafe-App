import 'package:flutter/foundation.dart';

/// Private-call FastAPI base URL only.
///
/// Intentionally separate from [BullyingService.baseUrl] / public Live so
/// physical-phone LAN routing does not change `/live/*` behavior.
class CallBackendConfig {
  CallBackendConfig._();

  /// Set true when running on a real Android phone (not emulator).
  ///
  /// Override at build time if needed:
  /// `--dart-define=CALL_USE_PHYSICAL_ANDROID=true`
  static const bool usePhysicalAndroidDevice = bool.fromEnvironment(
    'CALL_USE_PHYSICAL_ANDROID',
    defaultValue: true,
  );

  /// Laptop IPv4 on the phone hotspot. Update if the hotspot IP changes.
  static const String physicalAndroidBaseUrl = 'http://10.215.68.222:8000';

  static const String webBaseUrl = 'http://127.0.0.1:8000';
  static const String androidEmulatorBaseUrl = 'http://10.0.2.2:8000';
  static const String desktopBaseUrl = 'http://127.0.0.1:8000';

  /// - Flutter Web: 127.0.0.1
  /// - Physical Android ([usePhysicalAndroidDevice]): laptop LAN IP
  /// - Android emulator: 10.0.2.2
  /// - Other non-web: 127.0.0.1
  static String get baseUrl {
    if (kIsWeb) {
      return webBaseUrl;
    }
    if (defaultTargetPlatform == TargetPlatform.android) {
      if (usePhysicalAndroidDevice) {
        return physicalAndroidBaseUrl;
      }
      return androidEmulatorBaseUrl;
    }
    return desktopBaseUrl;
  }

  static String get platformLabel {
    if (kIsWeb) return 'web';
    if (defaultTargetPlatform == TargetPlatform.android) {
      return usePhysicalAndroidDevice
          ? 'android-physical'
          : 'android-emulator';
    }
    return defaultTargetPlatform.name;
  }
}
