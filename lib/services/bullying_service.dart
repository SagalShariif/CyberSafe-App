import 'dart:async';
import 'dart:convert';
import 'dart:developer' as developer;

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

class BullyingService {
  /// Public Live / text-AI FastAPI base URL only.
  ///
  /// Intentionally separate from private-call CallBackendConfig so call
  /// routing is not merged into public Live.
  ///
  /// Override at build time if needed:
  /// `--dart-define=PUBLIC_USE_PHYSICAL_ANDROID=false` (emulator)
  static const bool usePhysicalAndroidDevice = bool.fromEnvironment(
    'PUBLIC_USE_PHYSICAL_ANDROID',
    defaultValue: true,
  );

  /// Laptop IPv4 on the phone hotspot. Update if the hotspot IP changes.
  static const String physicalAndroidBaseUrl = 'http://10.215.68.222:8000';

  /// Alias kept for older call sites / comments.
  static const String lanBaseUrl = physicalAndroidBaseUrl;

  static const String webBaseUrl = 'http://127.0.0.1:8000';
  static const String androidEmulatorBaseUrl = 'http://10.0.2.2:8000';
  static const String desktopBaseUrl = 'http://127.0.0.1:8000';

  static bool _loggedPublicBackendTarget = false;

  /// - Flutter Web: 127.0.0.1
  /// - Physical Android ([usePhysicalAndroidDevice]): laptop hotspot IP
  /// - Android emulator: 10.0.2.2
  /// - Other non-web: 127.0.0.1
  ///
  /// Do not use http://0.0.0.0:8000 (not a valid client URL).
  static String get baseUrl {
    final url = _resolveBaseUrl();
    if (!_loggedPublicBackendTarget) {
      _loggedPublicBackendTarget = true;
      debugPrint('Public backend platform=$platformLabel');
      debugPrint('Public backend baseUrl=$url');
    }
    return url;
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

  static String _resolveBaseUrl() {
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

  static const Map<String, dynamic> _aiUnavailableFallback = {
    "is_bullying": false,
    "prediction": "non-bullying",
    "confidence": 0.0,
    "aiUnavailable": true,
  };

  static Future<Map<String, dynamic>> predict(String text) async {
    for (var attempt = 0; attempt < 2; attempt++) {
      try {
        return await _predictOnce(text);
      } catch (error, stackTrace) {
        // TEMP DEBUG: swallowed exception path for text check
        final msg =
            '[BullyingService.predict] attempt=${attempt + 1} '
            'endpoint=/predict baseUrl=$baseUrl '
            'caught exception=$error';
        debugPrint(msg);
        developer.log(
          msg,
          name: 'BullyingService',
          error: error,
          stackTrace: stackTrace,
        );
        if (attempt == 0) {
          await Future.delayed(const Duration(milliseconds: 500));
          continue;
        }
        return Map<String, dynamic>.from(_aiUnavailableFallback);
      }
    }

    return Map<String, dynamic>.from(_aiUnavailableFallback);
  }

  static Future<Map<String, dynamic>> _predictOnce(String text) async {
    const endpoint = '/predict';
    final uri = Uri.parse('$baseUrl$endpoint');
    final body = jsonEncode({"text": text});

    // TEMP DEBUG
    debugPrint(
      '[BullyingService.predict] fullUrl=$uri endpoint=$endpoint body=$body',
    );
    developer.log(
      'POST $uri endpoint=$endpoint body=$body',
      name: 'BullyingService',
    );

    final response = await http
        .post(
          uri,
          headers: {"Content-Type": "application/json"},
          body: body,
        )
        .timeout(const Duration(seconds: 8));

    if (response.statusCode == 200) {
      return jsonDecode(response.body) as Map<String, dynamic>;
    }

    throw Exception("Failed to connect to AI model");
  }

  /// Public Live chat gate (`POST /predict-live-chat`).
  ///
  /// Fail closed: on network/AI failure returns [allowed] = false so the
  /// message is never published.
  static Future<Map<String, dynamic>> predictLiveChat(String text) async {
    for (var attempt = 0; attempt < 2; attempt++) {
      try {
        return await _predictLiveChatOnce(text);
      } catch (error, stackTrace) {
        final msg =
            '[BullyingService.predictLiveChat] attempt=${attempt + 1} '
            'endpoint=/predict-live-chat baseUrl=$baseUrl '
            'caught exception=$error';
        debugPrint(msg);
        developer.log(
          msg,
          name: 'BullyingService',
          error: error,
          stackTrace: stackTrace,
        );
        if (attempt == 0) {
          await Future.delayed(const Duration(milliseconds: 500));
          continue;
        }
        return {
          "prediction": "non-bullying",
          "confidence": 0.0,
          "is_bullying": false,
          "detected_terms": <String>[],
          "allowed": false,
          "aiUnavailable": true,
        };
      }
    }

    return {
      "prediction": "non-bullying",
      "confidence": 0.0,
      "is_bullying": false,
      "detected_terms": <String>[],
      "allowed": false,
      "aiUnavailable": true,
    };
  }

  static Future<Map<String, dynamic>> _predictLiveChatOnce(String text) async {
    const endpoint = '/predict-live-chat';
    final uri = Uri.parse('$baseUrl$endpoint');
    final body = jsonEncode({"text": text});

    debugPrint(
      '[BullyingService.predictLiveChat] fullUrl=$uri body=$body',
    );

    final response = await http
        .post(
          uri,
          headers: {"Content-Type": "application/json"},
          body: body,
        )
        .timeout(const Duration(seconds: 8));

    if (response.statusCode == 200) {
      return jsonDecode(response.body) as Map<String, dynamic>;
    }

    throw Exception(
      "predict-live-chat failed status=${response.statusCode}",
    );
  }

  static const List<String> _fallbackSuggestions = [
    "Aan si xushmad leh u wada hadalno.",
    "Fadlan hadalkaaga si deggan u sheeg.",
    "Waxaan rabaa inaan arrintan si wanaagsan uga hadalno.",
  ];

  /// Fetches contextual Somali rewrite suggestions for potentially harmful text.
  static Future<List<String>> suggestRewrites(String text) async {
    for (var attempt = 0; attempt < 2; attempt++) {
      try {
        final suggestions = await _suggestRewritesOnce(text);
        if (suggestions.isNotEmpty) return suggestions;
      } catch (_) {
        if (attempt == 0) {
          await Future.delayed(const Duration(milliseconds: 500));
          continue;
        }
      }
    }
    return List<String>.from(_fallbackSuggestions);
  }

  static Future<List<String>> _suggestRewritesOnce(String text) async {
    final response = await http
        .post(
          Uri.parse("$baseUrl/suggest"),
          headers: {"Content-Type": "application/json"},
          body: jsonEncode({"text": text}),
        )
        .timeout(const Duration(seconds: 8));

    if (response.statusCode == 200) {
      final data = jsonDecode(response.body) as Map<String, dynamic>;
      final raw = data["suggestions"];
      if (raw is List) {
        return raw.map((e) => e.toString()).where((s) => s.isNotEmpty).toList();
      }
    }

    throw Exception("Failed to fetch rewrite suggestions");
  }
}
