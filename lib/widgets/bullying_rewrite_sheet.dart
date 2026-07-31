import 'package:flutter/material.dart';

/// Result of the harmful-message warning dialog.
enum BullyingRewriteChoice { cancel, sendAnyway, editMessage }

class BullyingRewriteResult {
  const BullyingRewriteResult({required this.choice});

  final BullyingRewriteChoice choice;
}

/// Warning dialog for blocked bullying text posts (no "Post Anyway").
/// Returns `true` for Edit Post, `false` for Cancel. Never publishes.
Future<bool?> showTextPostBullyingWarning(BuildContext context) {
  return showDialog<bool>(
    context: context,
    builder: (dialogContext) {
      return AlertDialog(
        content: const Text(
          'Qoraalkan waxaa laga helay hadal cagajugleyn ama aflagaado ah. '
          'Fadlan wax ka beddel ka hor intaadan daabicin.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('Edit Post'),
          ),
        ],
      );
    },
  );
}

/// Warning when text contains non-Somali words (strict language gate).
/// Returns `true` for Edit Text, `false` for Cancel. Never publishes.
Future<bool?> showSomaliLanguageWarning(BuildContext context) {
  return showDialog<bool>(
    context: context,
    builder: (dialogContext) {
      return AlertDialog(
        content: const Text(
          'Fadlan ka saar erayada afafka kale ku qoran',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('Edit Text'),
          ),
        ],
      );
    },
  );
}

/// Compact warning dialog shown when potentially harmful text is detected.
Future<BullyingRewriteResult?> showBullyingRewriteSheet({
  required BuildContext context,
  required String originalText,
  String title = 'Potentially harmful message',
  String explanation = 'This message may contain offensive language.',
}) {
  return showDialog<BullyingRewriteResult>(
    context: context,
    builder: (dialogContext) {
      final theme = Theme.of(dialogContext);
      final colorScheme = theme.colorScheme;

      return AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        titlePadding: const EdgeInsets.fromLTRB(20, 20, 20, 0),
        contentPadding: const EdgeInsets.fromLTRB(20, 12, 20, 8),
        actionsPadding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
        title: Row(
          children: [
            Icon(Icons.warning_amber_rounded, color: colorScheme.error),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                title,
                style: theme.textTheme.titleMedium?.copyWith(
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
          ],
        ),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              explanation,
              style: theme.textTheme.bodyMedium?.copyWith(
                color: colorScheme.onSurfaceVariant,
                height: 1.35,
              ),
            ),
            const SizedBox(height: 12),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: colorScheme.surfaceContainerHighest,
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: colorScheme.outlineVariant),
              ),
              child: Text(
                originalText,
                maxLines: 5,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.bodyMedium?.copyWith(
                  fontStyle: FontStyle.italic,
                ),
              ),
            ),
          ],
        ),
        actionsAlignment: MainAxisAlignment.end,
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(
              dialogContext,
              const BullyingRewriteResult(choice: BullyingRewriteChoice.cancel),
            ),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(
              dialogContext,
              const BullyingRewriteResult(
                choice: BullyingRewriteChoice.editMessage,
              ),
            ),
            child: const Text('Edit message'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(
              dialogContext,
              const BullyingRewriteResult(
                choice: BullyingRewriteChoice.sendAnyway,
              ),
            ),
            child: const Text('Send anyway'),
          ),
        ],
      );
    },
  );
}
