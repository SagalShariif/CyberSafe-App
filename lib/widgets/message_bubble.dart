import 'package:flutter/material.dart';

import 'blurred_comment_text.dart';

enum MessageDeliveryState { sending, sent, failed }

class MessageBubble extends StatelessWidget {
  static const Color primaryPurple = Color(0xFF5548F5);

  final String text;
  final bool isMine;
  final String timeLabel;
  final bool isBullying;
  final MessageDeliveryState deliveryState;
  final VoidCallback? onRetry;

  const MessageBubble({
    super.key,
    required this.text,
    required this.isMine,
    required this.timeLabel,
    this.isBullying = false,
    this.deliveryState = MessageDeliveryState.sent,
    this.onRetry,
  });

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final failed = deliveryState == MessageDeliveryState.failed;
    final sending = deliveryState == MessageDeliveryState.sending;

    return Align(
      alignment: isMine ? Alignment.centerRight : Alignment.centerLeft,
      child: Column(
        crossAxisAlignment: isMine
            ? CrossAxisAlignment.end
            : CrossAxisAlignment.start,
        children: [
          GestureDetector(
            onTap: failed ? onRetry : null,
            child: Container(
              margin: const EdgeInsets.only(bottom: 4),
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 11),
              constraints: BoxConstraints(
                maxWidth: MediaQuery.sizeOf(context).width * 0.72,
              ),
              decoration: BoxDecoration(
                gradient: failed
                    ? null
                    : isMine
                    ? const LinearGradient(
                        colors: [Color(0xFF5548F5), Color(0xFF6B5FF7)],
                        begin: Alignment.topLeft,
                        end: Alignment.bottomRight,
                      )
                    : null,
                color: failed
                    ? const Color(0xFFFEE2E2)
                    : isMine
                    ? null
                    : colorScheme.surface,
                border: isMine
                    ? null
                    : Border.all(color: colorScheme.outlineVariant),
                borderRadius: BorderRadius.only(
                  topLeft: const Radius.circular(18),
                  topRight: const Radius.circular(18),
                  bottomLeft: Radius.circular(isMine ? 18 : 4),
                  bottomRight: Radius.circular(isMine ? 4 : 18),
                ),
                boxShadow: isMine && !failed
                    ? [
                        BoxShadow(
                          color: primaryPurple.withValues(alpha: 0.22),
                          blurRadius: 8,
                          offset: const Offset(0, 3),
                        ),
                      ]
                    : null,
              ),
              child: DefaultTextStyle(
                style: TextStyle(
                  color: failed
                      ? const Color(0xFF991B1B)
                      : isMine
                      ? Colors.white
                      : colorScheme.onSurface,
                  fontSize: 15,
                  height: 1.35,
                ),
                child: BlurredCommentText(text: text, isBullying: isBullying),
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.only(bottom: 10, left: 4, right: 4),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (timeLabel.isNotEmpty)
                  Text(
                    timeLabel,
                    style: TextStyle(
                      color: colorScheme.onSurfaceVariant,
                      fontSize: 11,
                    ),
                  ),
                if (isMine && sending) ...[
                  const SizedBox(width: 6),
                  const SizedBox(
                    width: 12,
                    height: 12,
                    child: CircularProgressIndicator(
                      strokeWidth: 1.5,
                      color: Color(0xFF94A3B8),
                    ),
                  ),
                ],
                if (isMine && failed) ...[
                  const SizedBox(width: 6),
                  const Icon(
                    Icons.error_outline,
                    size: 14,
                    color: Color(0xFFDC2626),
                  ),
                  if (onRetry != null) ...[
                    const SizedBox(width: 4),
                    Text(
                      'Tap to retry',
                      style: TextStyle(
                        color: Colors.red.shade700,
                        fontSize: 11,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ],
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}
