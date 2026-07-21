import 'dart:convert';

import 'package:flutter/material.dart';

import '../services/post_service.dart';
import '../utils/media_helpers.dart';

/// Small post preview for like/comment notification tiles.
/// Loads from `posts/{postId}` with in-memory deduplication; no stream per tile.
class NotificationPostPreview extends StatelessWidget {
  final String postId;
  final String? legacyFileUrl;
  final String? legacyFileType;
  final String? legacyPostText;

  const NotificationPostPreview({
    super.key,
    required this.postId,
    this.legacyFileUrl,
    this.legacyFileType,
    this.legacyPostText,
  });

  static const double _size = 48;

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<Map<String, dynamic>?>(
      future: PostService.fetchPostOnce(postId),
      builder: (context, snapshot) {
        if (snapshot.connectionState == ConnectionState.waiting) {
          return _loadingBox(context);
        }

        final post = snapshot.data;
        if (post != null) {
          return _buildPreviewFromPost(context, post);
        }

        final legacyPreview = _buildLegacyPreview(
          context,
          fileUrl: legacyFileUrl,
          fileType: legacyFileType,
          text: legacyPostText,
        );
        if (legacyPreview != null) {
          return legacyPreview;
        }

        return _unavailableBox(context);
      },
    );
  }

  Widget _buildPreviewFromPost(
    BuildContext context,
    Map<String, dynamic> post,
  ) {
    final resolvedImageUrl = postImageUrl(post);
    final resolvedImageBase64 = postImageBase64(post);
    final resolvedText = post['text']?.toString().trim() ?? '';

    if (resolvedImageUrl != null && resolvedImageUrl.isNotEmpty) {
      return _imagePreview(context, networkUrl: resolvedImageUrl);
    }

    if (resolvedImageBase64 != null) {
      return _imagePreview(context, base64: resolvedImageBase64);
    }

    if (isVideoPost(post)) {
      return _mediaPlaceholder(context, Icons.play_circle_outline);
    }

    if (resolvedText.isNotEmpty) {
      return _textPreview(context, resolvedText);
    }

    return _mediaPlaceholder(context, Icons.article_outlined);
  }

  Widget? _buildLegacyPreview(
    BuildContext context, {
    String? fileUrl,
    String? fileType,
    String? text,
  }) {
    final resolvedFileType = fileType?.trim();
    final resolvedImageUrl =
        resolvedFileType == 'image' ? fileUrl?.trim() : null;
    final resolvedText = text?.trim() ?? '';

    if (resolvedImageUrl != null && resolvedImageUrl.isNotEmpty) {
      return _imagePreview(context, networkUrl: resolvedImageUrl);
    }

    if (resolvedFileType == 'video' &&
        (fileUrl?.trim().isNotEmpty ?? false)) {
      return _mediaPlaceholder(context, Icons.play_circle_outline);
    }

    if (resolvedText.isNotEmpty) {
      return _textPreview(context, resolvedText);
    }

    return null;
  }

  Widget _imagePreview(
    BuildContext context, {
    String? networkUrl,
    String? base64,
  }) {
    return ClipRRect(
      borderRadius: BorderRadius.circular(8),
      child: SizedBox(
        width: _size,
        height: _size,
        child: base64 != null
            ? Image.memory(
                base64Decode(base64),
                fit: BoxFit.cover,
                errorBuilder: (_, __, ___) =>
                    _mediaPlaceholder(context, Icons.image_outlined),
              )
            : Image.network(
                networkUrl!,
                fit: BoxFit.cover,
                errorBuilder: (_, __, ___) =>
                    _mediaPlaceholder(context, Icons.image_outlined),
              ),
      ),
    );
  }

  Widget _loadingBox(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    return Container(
      width: _size,
      height: _size,
      decoration: BoxDecoration(
        color: colorScheme.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(8),
      ),
      child: Center(
        child: SizedBox(
          width: 16,
          height: 16,
          child: CircularProgressIndicator(
            strokeWidth: 2,
            color: colorScheme.primary.withValues(alpha: 0.6),
          ),
        ),
      ),
    );
  }

  Widget _mediaPlaceholder(BuildContext context, IconData icon) {
    final colorScheme = Theme.of(context).colorScheme;
    return Container(
      width: _size,
      height: _size,
      decoration: BoxDecoration(
        color: colorScheme.primaryContainer.withValues(alpha: 0.45),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Icon(icon, color: colorScheme.primary, size: 22),
    );
  }

  Widget _textPreview(BuildContext context, String text) {
    final colorScheme = Theme.of(context).colorScheme;
    final excerpt = text.length <= 60 ? text : '${text.substring(0, 60)}…';
    return Container(
      width: _size,
      height: _size,
      padding: const EdgeInsets.all(6),
      decoration: BoxDecoration(
        color: colorScheme.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: colorScheme.outlineVariant),
      ),
      child: Text(
        excerpt,
        maxLines: 3,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(
          fontSize: 9,
          height: 1.2,
          color: colorScheme.onSurfaceVariant,
        ),
      ),
    );
  }

  Widget _unavailableBox(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    return Container(
      width: _size,
      height: _size,
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(
        color: colorScheme.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: colorScheme.outlineVariant),
      ),
      alignment: Alignment.center,
      child: Text(
        'Post unavailable',
        textAlign: TextAlign.center,
        style: TextStyle(
          fontSize: 8,
          height: 1.15,
          color: colorScheme.onSurfaceVariant,
        ),
      ),
    );
  }
}
