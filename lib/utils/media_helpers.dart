import 'dart:convert';

import 'package:flutter/material.dart';

/// Resolves profile avatar from Supabase URL (new) or base64 (legacy).
ImageProvider? profileImageProvider({
  String? profileImageUrl,
  String? profileImageBase64,
}) {
  final url = profileImageUrl?.trim() ?? '';
  if (url.isNotEmpty) {
    return NetworkImage(url);
  }

  final base64 = profileImageBase64?.trim() ?? '';
  if (base64.isNotEmpty) {
    return MemoryImage(base64Decode(base64));
  }

  return null;
}

String userInitials(String displayName) {
  final parts = displayName
      .trim()
      .split(RegExp(r'\s+'))
      .where((part) => part.isNotEmpty)
      .toList();
  if (parts.isEmpty) return '?';
  if (parts.length == 1) return parts.first[0].toUpperCase();
  return '${parts.first[0]}${parts[1][0]}'.toUpperCase();
}

/// Builds cover banner child: URL, legacy base64, or null for gradient fallback.
Widget? coverImageChild({
  String? coverImageUrl,
  String? coverImageBase64,
  BoxFit fit = BoxFit.cover,
}) {
  final url = coverImageUrl?.trim() ?? '';
  if (url.isNotEmpty) {
    return Image.network(url, fit: fit);
  }

  final base64 = coverImageBase64?.trim() ?? '';
  if (base64.isNotEmpty) {
    return Image.memory(base64Decode(base64), fit: fit);
  }

  return null;
}

bool hasCoverImage({String? coverImageUrl, String? coverImageBase64}) {
  return (coverImageUrl?.trim().isNotEmpty ?? false) ||
      (coverImageBase64?.trim().isNotEmpty ?? false);
}

/// True when [url] is a complete Supabase public HTTPS URL (not a bare filename).
bool isValidRemoteVideoUrl(String? url) {
  final trimmed = url?.trim() ?? '';
  if (trimmed.isEmpty) return false;

  // Reject bare local filenames such as "1025.mp4".
  if (!trimmed.contains('://')) {
    return false;
  }

  final uri = Uri.tryParse(trimmed);
  if (uri == null || uri.scheme != 'https' || !uri.hasAuthority) {
    return false;
  }

  return trimmed.contains('/storage/v1/object/public/');
}

/// Resolves video URL from post fields (`mediaUrl`, `videoUrl`, or legacy `fileUrl`).
String? postVideoUrl(Map<String, dynamic> post) {
  for (final key in ['mediaUrl', 'videoUrl', 'fileUrl']) {
    final value = post[key]?.toString().trim() ?? '';
    if (value.isNotEmpty && isValidRemoteVideoUrl(value)) {
      return value;
    }
  }
  return null;
}

/// Resolves media type from post fields (`mediaType` or legacy `fileType`).
String? postMediaType(Map<String, dynamic> post) {
  return (post['mediaType'] ?? post['fileType'])?.toString();
}

bool isVideoPost(Map<String, dynamic> post) {
  return postMediaType(post) == 'video' && postVideoUrl(post) != null;
}

/// Legacy inline image bytes stored on the post document.
String? postImageBase64(Map<String, dynamic> post) {
  final base64 = post['fileBase64']?.toString().trim() ?? '';
  return base64.isNotEmpty ? base64 : null;
}

/// Resolves image URL from post fields (`fileUrl`, `mediaUrl`, or `imageUrl`).
String? postImageUrl(Map<String, dynamic> post) {
  if (postMediaType(post) != 'image') return null;

  for (final key in ['fileUrl', 'mediaUrl', 'imageUrl']) {
    final value = post[key]?.toString().trim() ?? '';
    if (value.isEmpty) continue;
    if (isValidRemoteVideoUrl(value)) continue;
    return value;
  }

  return null;
}

bool isImagePost(Map<String, dynamic> post) {
  return postMediaType(post) == 'image' &&
      (postImageUrl(post) != null || postImageBase64(post) != null);
}
