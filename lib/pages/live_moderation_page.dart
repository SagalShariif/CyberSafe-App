import 'package:flutter/material.dart';

import '../widgets/live_moderation_recorder.dart';
import '../widgets/responsive_app_shell.dart';

/// Live Somali speech moderation: sequential 3–5s chunks → local ASR → bullying check.
class LiveModerationPage extends StatelessWidget {
  const LiveModerationPage({super.key});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return ResponsiveAppShell(
      activeRoute: '/live-moderation',
      title: 'Live voice moderation',
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Real-time Somali speech moderation',
              style: theme.textTheme.titleMedium?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
                fontWeight: FontWeight.w500,
              ),
            ),
            const SizedBox(height: 16),
            const LiveModerationRecorder(),
          ],
        ),
      ),
    );
  }
}
