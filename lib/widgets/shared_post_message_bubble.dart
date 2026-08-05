import 'package:flutter/material.dart';

import '../models/message_model.dart';
import '../utils/post_navigation.dart';
import 'notification_post_preview.dart';

/// Chat bubble for a structured `shared_post` message.
class SharedPostMessageBubble extends StatelessWidget {
  static const Color primaryPurple = Color(0xFF5548F5);

  final MessageModel message;
  final bool isMine;
  final String timeLabel;

  const SharedPostMessageBubble({
    super.key,
    required this.message,
    required this.isMine,
    required this.timeLabel,
  });

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final postId = message.postId?.trim() ?? '';
    final preview = (message.textPreview ?? '').trim();
    final author = (message.authorName ?? '').trim();
    final mediaType = (message.mediaType ?? '').trim();

    return Align(
      alignment: isMine ? Alignment.centerRight : Alignment.centerLeft,
      child: Column(
        crossAxisAlignment: isMine
            ? CrossAxisAlignment.end
            : CrossAxisAlignment.start,
        children: [
          Material(
            color: Colors.transparent,
            child: InkWell(
              borderRadius: BorderRadius.circular(16),
              onTap: postId.isEmpty
                  ? null
                  : () => openPostById(context, postId),
              child: Ink(
                width: MediaQuery.sizeOf(context).width * 0.72,
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: isMine ? primaryPurple : colorScheme.surface,
                  border: isMine
                      ? null
                      : Border.all(color: colorScheme.outlineVariant),
                  borderRadius: BorderRadius.only(
                    topLeft: const Radius.circular(18),
                    topRight: const Radius.circular(18),
                    bottomLeft: Radius.circular(isMine ? 18 : 4),
                    bottomRight: Radius.circular(isMine ? 4 : 18),
                  ),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Shared post',
                      style: TextStyle(
                        color: isMine
                            ? Colors.white.withValues(alpha: 0.9)
                            : colorScheme.primary,
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 8),
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        if (postId.isNotEmpty)
                          NotificationPostPreview(
                            postId: postId,
                            legacyFileUrl: message.mediaUrl,
                            legacyFileType: mediaType.isNotEmpty
                                ? mediaType
                                : null,
                            legacyPostText: preview.isNotEmpty ? preview : null,
                          ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              if (author.isNotEmpty)
                                Text(
                                  author,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    color: isMine
                                        ? Colors.white
                                        : colorScheme.onSurface,
                                    fontWeight: FontWeight.w700,
                                    fontSize: 14,
                                  ),
                                ),
                              if (preview.isNotEmpty) ...[
                                const SizedBox(height: 4),
                                Text(
                                  preview,
                                  maxLines: 3,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    color: isMine
                                        ? Colors.white.withValues(alpha: 0.92)
                                        : colorScheme.onSurfaceVariant,
                                    fontSize: 13,
                                    height: 1.3,
                                  ),
                                ),
                              ] else if (mediaType.isNotEmpty) ...[
                                const SizedBox(height: 4),
                                Text(
                                  mediaType == 'video'
                                      ? 'Video post'
                                      : 'Image post',
                                  style: TextStyle(
                                    color: isMine
                                        ? Colors.white.withValues(alpha: 0.85)
                                        : colorScheme.onSurfaceVariant,
                                    fontSize: 13,
                                  ),
                                ),
                              ],
                              const SizedBox(height: 6),
                              Text(
                                'Tap to open',
                                style: TextStyle(
                                  color: isMine
                                      ? Colors.white.withValues(alpha: 0.8)
                                      : colorScheme.primary,
                                  fontSize: 12,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.only(bottom: 10, left: 4, right: 4, top: 2),
            child: Text(
              timeLabel,
              style: TextStyle(
                color: colorScheme.onSurfaceVariant,
                fontSize: 11,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
