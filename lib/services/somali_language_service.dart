import 'dart:async';
import 'dart:convert';
import 'dart:developer' as developer;

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import 'bullying_service.dart';

/// Centralized Somali-language validation for posts and comments.
/// Calls the FastAPI `/validate-somali` endpoint so Android and Chrome share
/// the same dictionary rules.
class SomaliLanguageService {
  static const Map<String, dynamic> _unavailableFallback = {
    "is_somali": false,
    "unsupported_words": <String>[],
    "normalized_text": "",
    "aiUnavailable": true,
  };

  static Future<Map<String, dynamic>> validate(String text) async {
    for (var attempt = 0; attempt < 2; attempt++) {
      try {
        return await _validateOnce(text);
      } catch (error, stackTrace) {
        // TEMP DEBUG: swallowed exception path for text check
        final msg =
            '[SomaliLanguageService.validate] attempt=${attempt + 1} '
            'endpoint=/validate-somali baseUrl=${BullyingService.baseUrl} '
            'caught exception=$error';
        debugPrint(msg);
        developer.log(
          msg,
          name: 'SomaliLanguageService',
          error: error,
          stackTrace: stackTrace,
        );
        if (attempt == 0) {
          await Future.delayed(const Duration(milliseconds: 500));
          continue;
        }
        return Map<String, dynamic>.from(_unavailableFallback);
      }
    }
    return Map<String, dynamic>.from(_unavailableFallback);
  }

  static Future<Map<String, dynamic>> _validateOnce(String text) async {
    const endpoint = '/validate-somali';
    final uri = Uri.parse('${BullyingService.baseUrl}$endpoint');
    final body = jsonEncode({"text": text});

    // TEMP DEBUG
    debugPrint(
      '[SomaliLanguageService.validate] fullUrl=$uri '
      'endpoint=$endpoint body=$body',
    );
    developer.log(
      'POST $uri endpoint=$endpoint body=$body',
      name: 'SomaliLanguageService',
    );

    final response = await http
        .post(
          uri,
          headers: {"Content-Type": "application/json"},
          body: body,
        )
        .timeout(const Duration(seconds: 8));

    if (response.statusCode == 200) {
      final data = jsonDecode(response.body) as Map<String, dynamic>;
      return {
        "is_somali": data["is_somali"] == true,
        "unsupported_words":
            (data["unsupported_words"] as List?)
                ?.map((e) => e.toString())
                .toList() ??
            <String>[],
        "normalized_text": (data["normalized_text"] ?? "").toString(),
        "aiUnavailable": false,
      };
    }

    developer.log(
      'Somali validate HTTP ${response.statusCode}: ${response.body}',
      name: 'SomaliLanguageService',
    );
    throw Exception(
      "Failed to validate Somali language "
      "(HTTP ${response.statusCode}): ${response.body}",
    );
  }
}
