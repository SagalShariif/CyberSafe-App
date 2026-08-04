import 'dart:async';
import 'dart:convert';
import 'dart:developer' as developer;

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

class BullyingService {
  /// Flip to true when testing on a physical phone (uses [lanBaseUrl]).
  static const bool useLanForMobile = false;

  /// PC LAN IP for physical-device testing. Update if your IP changes.
  static const String lanBaseUrl = 'http://10.201.27.222:8000';

  /// Platform-aware FastAPI base URL:
  /// - Flutter Web (this PC): http://127.0.0.1:8000
  /// - Android emulator: http://10.0.2.2:8000
  /// - Physical phone: [lanBaseUrl] when [useLanForMobile] is true
  /// - Other non-web (desktop): http://127.0.0.1:8000
  ///
  /// Do not use http://0.0.0.0:8000 (not a valid client URL).
  static String get baseUrl {
    if (kIsWeb) {
      return 'http://127.0.0.1:8000';
    }
    if (useLanForMobile) {
      return lanBaseUrl;
    }
    if (defaultTargetPlatform == TargetPlatform.android) {
      return 'http://10.0.2.2:8000';
    }
    return 'http://127.0.0.1:8000';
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
