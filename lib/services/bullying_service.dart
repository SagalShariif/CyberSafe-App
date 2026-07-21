import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

class BullyingService {
  // Windows Desktop
  static const String baseUrl = "https://cybersafe-model.onrender.com";
  // Android Emulator
  // static const String baseUrl = "http://10.0.2.2:8000";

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
      } catch (_) {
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
    final response = await http
        .post(
          Uri.parse("$baseUrl/predict"),
          headers: {
            "Content-Type": "application/json",
          },
          body: jsonEncode({
            "text": text,
          }),
        )
        .timeout(const Duration(seconds: 8));

    if (response.statusCode == 200) {
      return jsonDecode(response.body) as Map<String, dynamic>;
    }

    throw Exception("Failed to connect to AI model");
  }
}
