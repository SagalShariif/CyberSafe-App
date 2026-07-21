import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../config/supabase_config.dart';

class StorageUploadException implements Exception {
  final String message;
  final String? code;

  StorageUploadException(this.message, {this.code});

  @override
  String toString() => code != null ? '[$code] $message' : message;
}

/// Uploads media to Supabase Storage using Firebase Auth UID as the folder name.
///
/// Object paths: `{firebaseUserId}/{timestamp}.{safeExtension}` within each bucket.
/// The original filename is never used in the storage key.
class SupabaseStorageService {
  SupabaseStorageService._();

  static final SupabaseStorageService instance = SupabaseStorageService._();

  static const String profileImagesBucket = 'profile-images';
  static const String postImagesBucket = 'post-images';
  static const String postVideosBucket = 'post-videos';
  static const String chatAudioBucket = 'chat-audio';

  SupabaseClient get _client => Supabase.instance.client;

  void _ensureConfigured() {
    if (!SupabaseConfig.isConfigured) {
      throw StorageUploadException(
        'Supabase is not configured. Set publishableKey in lib/config/supabase_config.dart',
        code: 'not-configured',
      );
    }
  }

  String _requireFirebaseUserId([String? firebaseUserId]) {
    final uid = firebaseUserId ?? FirebaseAuth.instance.currentUser?.uid;
    if (uid == null || uid.isEmpty) {
      throw StorageUploadException(
        'User not logged in',
        code: 'unauthenticated',
      );
    }
    return uid;
  }

  static const Set<String> _validImageExtensions = {
    'jpg',
    'jpeg',
    'png',
    'gif',
    'webp',
  };

  static const Set<String> _validVideoExtensions = {
    'mp4',
    'mov',
    'webm',
    'avi',
    'mkv',
  };

  String _extractExtension(String fileName) {
    final parts = fileName.split('.');
    if (parts.length < 2) return '';
    return parts.last.toLowerCase();
  }

  /// Builds `{firebaseUid}/{timestamp}.{safeExtension}` — never uses the raw filename.
  String _safeStoragePath(
    String firebaseUserId,
    String fileName, {
    required bool isVideo,
  }) {
    final extension = _extractExtension(fileName);
    final isAlphanumeric = RegExp(r'^[a-z0-9]+$').hasMatch(extension);

    String safeExtension;
    if (isAlphanumeric) {
      if (isVideo && _validVideoExtensions.contains(extension)) {
        safeExtension = extension;
      } else if (!isVideo && _validImageExtensions.contains(extension)) {
        safeExtension = extension == 'jpeg' ? 'jpg' : extension;
      } else {
        safeExtension = isVideo ? 'mp4' : 'jpg';
      }
    } else {
      safeExtension = isVideo ? 'mp4' : 'jpg';
    }

    return '$firebaseUserId/${DateTime.now().millisecondsSinceEpoch}.$safeExtension';
  }

  String? _contentTypeForExtension(String extension) {
    switch (extension) {
      case 'png':
        return 'image/png';
      case 'jpg':
      case 'jpeg':
        return 'image/jpeg';
      case 'gif':
        return 'image/gif';
      case 'webp':
        return 'image/webp';
      case 'mp4':
        return 'video/mp4';
      case 'mov':
        return 'video/quicktime';
      case 'webm':
        return 'video/webm';
      case 'avi':
        return 'video/x-msvideo';
      case 'mkv':
        return 'video/x-matroska';
      default:
        return null;
    }
  }

  bool _isVideoBucket(String bucket) => bucket == postVideosBucket;

  bool _isVideoFileType(String? fileType, String fileName) {
    if (fileType == 'video') return true;
    if (fileType == 'image') return false;

    final lower = fileName.toLowerCase();
    return lower.endsWith('.mp4') ||
        lower.endsWith('.mov') ||
        lower.endsWith('.webm') ||
        lower.endsWith('.avi') ||
        lower.endsWith('.mkv');
  }

  /// Parses a Supabase public object URL into bucket + storage path.
  ({String bucket, String path})? parsePublicUrl(String? url) {
    if (url == null || url.isEmpty) return null;

    final uri = Uri.tryParse(url);
    if (uri == null) return null;

    final segments = uri.pathSegments;
    final publicIndex = segments.indexOf('public');
    if (publicIndex < 0 || publicIndex + 2 >= segments.length) return null;

    return (
      bucket: segments[publicIndex + 1],
      path: segments.sublist(publicIndex + 2).join('/'),
    );
  }

  /// Parses a Supabase signed object URL into bucket + storage path.
  ({String bucket, String path})? parseSignedUrl(String? url) {
    if (url == null || url.isEmpty) return null;

    final uri = Uri.tryParse(url);
    if (uri == null) return null;

    final segments = uri.pathSegments;
    final objectIndex = segments.indexOf('object');
    if (objectIndex < 0 || objectIndex + 2 >= segments.length) return null;

    final accessType = segments[objectIndex + 1];
    if (accessType != 'sign' && accessType != 'authenticated') return null;

    return (
      bucket: segments[objectIndex + 2],
      path: segments.sublist(objectIndex + 3).join('/'),
    );
  }

  /// Resolves bucket + path from a public URL, signed URL, or raw storage path.
  ({String bucket, String path})? resolveStorageLocation(
    String? urlOrPath, {
    String defaultBucket = chatAudioBucket,
  }) {
    if (urlOrPath == null || urlOrPath.isEmpty) return null;

    final publicParsed = parsePublicUrl(urlOrPath);
    if (publicParsed != null) return publicParsed;

    final signedParsed = parseSignedUrl(urlOrPath);
    if (signedParsed != null) return signedParsed;

    if (urlOrPath.startsWith('http://') || urlOrPath.startsWith('https://')) {
      return null;
    }

    return (bucket: defaultBucket, path: urlOrPath);
  }

  String voiceMessageStoragePath({
    required String conversationId,
    required String messageId,
  }) {
    return 'private-messages/$conversationId/$messageId.m4a';
  }

  Future<String> createSignedUrl({
    required String bucket,
    required String path,
    int expiresInSeconds = 60 * 60 * 24 * 7,
  }) async {
    _ensureConfigured();

    try {
      return await _client.storage
          .from(bucket)
          .createSignedUrl(path, expiresInSeconds);
    } on StorageException catch (e) {
      throw StorageUploadException(e.message, code: e.statusCode?.toString());
    }
  }

  Future<String> getVoicePlaybackUrl({
    String? audioUrl,
    String? audioStoragePath,
  }) async {
    if (audioStoragePath != null && audioStoragePath.isNotEmpty) {
      return createSignedUrl(bucket: chatAudioBucket, path: audioStoragePath);
    }

    if (audioUrl != null && audioUrl.isNotEmpty) {
      final resolved = resolveStorageLocation(audioUrl);
      if (resolved != null) {
        return createSignedUrl(bucket: resolved.bucket, path: resolved.path);
      }
      return audioUrl;
    }

    throw StorageUploadException(
      'Voice message has no playable audio reference.',
      code: 'missing-audio',
    );
  }

  Future<({String signedUrl, String storagePath})> uploadVoiceMessage({
    required String conversationId,
    required String messageId,
    required Uint8List bytes,
    String? firebaseUserId,
  }) async {
    _ensureConfigured();

    if (bytes.isEmpty) {
      throw StorageUploadException(
        'Recording file is empty.',
        code: 'invalid-argument',
      );
    }

    final uid = _requireFirebaseUserId(firebaseUserId);
    final path = voiceMessageStoragePath(
      conversationId: conversationId,
      messageId: messageId,
    );

    debugPrint(
      'supabase voice upload: bucket=$chatAudioBucket path=$path '
      'bytes=${bytes.length} user=$uid',
    );

    try {
      await _client.storage
          .from(chatAudioBucket)
          .uploadBinary(
            path,
            bytes,
            fileOptions: const FileOptions(
              contentType: 'audio/mp4',
              upsert: false,
            ),
          );

      final signedUrl = await createSignedUrl(
        bucket: chatAudioBucket,
        path: path,
      );

      debugPrint('supabase voice upload: signedUrl=$signedUrl');
      return (signedUrl: signedUrl, storagePath: path);
    } on StorageException catch (e) {
      debugPrint(
        'supabase voice upload StorageException: status=${e.statusCode} '
        'message=${e.message}',
      );
      throw StorageUploadException(e.message, code: e.statusCode?.toString());
    } catch (e, stackTrace) {
      debugPrint('supabase voice upload error: $e');
      debugPrint('supabase voice upload stack: $stackTrace');
      throw StorageUploadException(e.toString(), code: 'upload-failed');
    }
  }

  Future<void> deleteVoiceMessage({
    String? audioUrl,
    String? audioStoragePath,
  }) async {
    if (!SupabaseConfig.isConfigured) return;

    final resolved = resolveStorageLocation(
      audioStoragePath ?? audioUrl,
      defaultBucket: chatAudioBucket,
    );
    if (resolved == null) return;

    try {
      await _client.storage.from(resolved.bucket).remove([resolved.path]);
      debugPrint(
        'supabase voice delete: bucket=${resolved.bucket} path=${resolved.path}',
      );
    } catch (e) {
      debugPrint('supabase voice delete failed: $e');
    }
  }

  Future<String> uploadBytes({
    required String bucket,
    required Uint8List bytes,
    required String fileName,
    String? firebaseUserId,
    void Function(double progress)? onProgress,
  }) async {
    _ensureConfigured();

    if (bytes.isEmpty) {
      throw StorageUploadException(
        'Selected file is empty or unreadable.',
        code: 'invalid-argument',
      );
    }

    final uid = _requireFirebaseUserId(firebaseUserId);
    final isVideo = _isVideoBucket(bucket);
    final path = _safeStoragePath(uid, fileName, isVideo: isVideo);
    final safeExtension = path.split('.').last;
    final contentType =
        _contentTypeForExtension(safeExtension) ??
        (isVideo ? 'video/mp4' : 'image/jpeg');

    onProgress?.call(0.0);
    debugPrint(
      'supabase upload: bucket=$bucket path=$path bytes=${bytes.length}',
    );

    try {
      await _client.storage
          .from(bucket)
          .uploadBinary(
            path,
            bytes,
            fileOptions: FileOptions(contentType: contentType, upsert: false),
          );

      onProgress?.call(1.0);

      final publicUrl = _client.storage.from(bucket).getPublicUrl(path);
      debugPrint('supabase upload: publicUrl=$publicUrl');
      return publicUrl;
    } on StorageException catch (e) {
      debugPrint(
        'supabase upload StorageException: status=${e.statusCode} message=${e.message}',
      );
      throw StorageUploadException(e.message, code: e.statusCode?.toString());
    } catch (e, stackTrace) {
      debugPrint('supabase upload error: $e');
      debugPrint('supabase upload stack: $stackTrace');
      throw StorageUploadException(e.toString(), code: 'upload-failed');
    }
  }

  Future<String> uploadPostMedia({
    required Uint8List bytes,
    required String fileName,
    String? fileType,
    String? firebaseUserId,
    void Function(double progress)? onProgress,
  }) {
    final bucket = _isVideoFileType(fileType, fileName)
        ? postVideosBucket
        : postImagesBucket;

    return uploadBytes(
      bucket: bucket,
      bytes: bytes,
      fileName: fileName,
      firebaseUserId: firebaseUserId,
      onProgress: onProgress,
    );
  }

  Future<String> uploadProfileImage({
    required Uint8List bytes,
    required String fileName,
    String? firebaseUserId,
    void Function(double progress)? onProgress,
  }) {
    return uploadBytes(
      bucket: profileImagesBucket,
      bytes: bytes,
      fileName: fileName,
      firebaseUserId: firebaseUserId,
      onProgress: onProgress,
    );
  }

  /// Cover photos use the profile-images bucket (same path layout).
  Future<String> uploadCoverImage({
    required Uint8List bytes,
    required String fileName,
    String? firebaseUserId,
    void Function(double progress)? onProgress,
  }) {
    return uploadBytes(
      bucket: profileImagesBucket,
      bytes: bytes,
      fileName: fileName,
      firebaseUserId: firebaseUserId,
      onProgress: onProgress,
    );
  }

  Future<void> deleteByPublicUrl(String? publicUrl) async {
    if (!SupabaseConfig.isConfigured) return;

    final parsed = parsePublicUrl(publicUrl);
    if (parsed == null) return;

    try {
      await _client.storage.from(parsed.bucket).remove([parsed.path]);
      debugPrint(
        'supabase delete: bucket=${parsed.bucket} path=${parsed.path}',
      );
    } catch (e) {
      debugPrint('supabase delete failed for $publicUrl: $e');
    }
  }
}
