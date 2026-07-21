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
