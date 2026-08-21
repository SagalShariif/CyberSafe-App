import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';

import 'bullying_service.dart';

/// Client for local Somali ASR + audio/video bullying moderation.
///
/// Uses the same platform-aware FastAPI base URL as [BullyingService]
/// (web localhost, Android emulator 10.0.2.2, physical Android LAN).
class MediaModerationService {
  /// Same backend host selection as text AI / Public Live token endpoint.
  static String get mediaBaseUrl => BullyingService.baseUrl;

  static Uri _uri(String path) => Uri.parse('$mediaBaseUrl$path');

  static Future<Map<String, dynamic>> moderateAudio({
    required String filePath,
    String? sessionId,
  }) async {
    return _postMultipart(
      path: '/moderate-audio',
      filePath: filePath,
      fields: {
        if (sessionId != null && sessionId.isNotEmpty) 'session_id': sessionId,
      },
      timeout: const Duration(seconds: 120),
    );
  }

  static Future<Map<String, dynamic>> moderateVideo({
    required String filePath,
    String? sessionId,
  }) async {
    return _postMultipart(
      path: '/moderate-video',
      filePath: filePath,
      fields: {
        if (sessionId != null && sessionId.isNotEmpty) 'session_id': sessionId,
      },
      timeout: const Duration(seconds: 180),
    );
  }

  static Future<Map<String, dynamic>> moderateLiveChunk({
    required String filePath,
    required String sessionId,
    required int chunkIndex,
  }) async {
    return _postMultipart(
      path: '/moderate-live-chunk',
      filePath: filePath,
      fields: {
        'session_id': sessionId,
        'chunk_index': '$chunkIndex',
      },
      timeout: const Duration(seconds: 90),
    );
  }

  static Future<void> resetLiveSession(String sessionId) async {
    final request = http.MultipartRequest('POST', _uri('/live-session/reset'));
    request.fields['session_id'] = sessionId;
    final streamed = await request.send().timeout(const Duration(seconds: 15));
    final response = await http.Response.fromStream(streamed);
    if (response.statusCode != 200) {
      throw Exception('Failed to reset live session (${response.statusCode})');
    }
  }

  static String? censoredDownloadUrl(Map<String, dynamic> result) {
    final path = result['censored_media_url']?.toString();
    if (path == null || path.isEmpty) return null;
    if (path.startsWith('http')) return path;
    return '$mediaBaseUrl$path';
  }

  /// True when /moderate-video matched at least one bad-word term.
  /// Classifier-only bullying (`is_bullying` with empty `detected_terms`) is false.
  static bool hasMatchedBadWords(Map<String, dynamic> result) {
    final terms = result['detected_terms'];
    return terms is List && terms.isNotEmpty;
  }

  /// Downloads the beep-censored media from /censored/... to a temp file.
  static Future<String> downloadCensoredFile(String url) async {
    debugPrint('MediaModerationService: downloading censored file $url');
    final response = await http
        .get(Uri.parse(url))
        .timeout(const Duration(seconds: 60));
    if (response.statusCode != 200) {
      throw Exception(
        'Failed to download censored audio (${response.statusCode})',
      );
    }
    if (response.bodyBytes.isEmpty) {
      throw Exception('Censored audio download was empty');
    }

    final uri = Uri.parse(url);
    final name = uri.pathSegments.isNotEmpty
        ? uri.pathSegments.last
        : 'censored.wav';
    final safeName = name.contains('.') ? name : '$name.wav';
    final dir = await getTemporaryDirectory();
    final path =
        '${dir.path}/censored_send_${DateTime.now().millisecondsSinceEpoch}_$safeName';
    await File(path).writeAsBytes(response.bodyBytes, flush: true);
    debugPrint('MediaModerationService: saved censored file $path');
    return path;
  }

  static Future<Map<String, dynamic>> _postMultipart({
    required String path,
    required String filePath,
    required Map<String, String> fields,
    required Duration timeout,
  }) async {
    final request = http.MultipartRequest('POST', _uri(path));
    request.fields.addAll(fields);
    request.files.add(await http.MultipartFile.fromPath('file', filePath));

    debugPrint(
      'MediaModerationService: POST $path baseUrl=$mediaBaseUrl '
      'file=$filePath fields=$fields',
    );

    final streamed = await request.send().timeout(timeout);
    final response = await http.Response.fromStream(streamed);

    if (response.statusCode != 200) {
      String detail = response.body;
      try {
        final decoded = jsonDecode(response.body);
        if (decoded is Map && decoded['detail'] != null) {
          detail = decoded['detail'].toString();
        }
      } catch (_) {}
      debugPrint(
        'MediaModerationService ERROR $path status=${response.statusCode} detail=$detail',
      );
      throw Exception(detail);
    }

    final data = jsonDecode(response.body) as Map<String, dynamic>;
    debugPrint(
      'MediaModerationService OK $path bullying=${data['is_bullying']} '
      'warning=${data['warning']}',
    );
    return data;
  }
}
