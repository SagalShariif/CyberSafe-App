import 'package:flutter/foundation.dart';

/// Private-call FastAPI base URL only.
///
/// Intentionally separate from [BullyingService.baseUrl] / public Live.
class CallBackendConfig {
  CallBackendConfig._();

  static const String _runpodBaseUrl =
      'https://8f9qu0waymaz7t-8000.proxy.runpod.net';

  /// Same RunPod HTTPS host for physical Android, emulator, web, and desktop.
  static String get baseUrl => _runpodBaseUrl;

  static String get platformLabel {
    if (kIsWeb) return 'web';
    return defaultTargetPlatform.name;
  }
}
