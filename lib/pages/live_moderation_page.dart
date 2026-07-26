import 'package:flutter/material.dart';

import '../widgets/live_moderation_recorder.dart';
import '../widgets/responsive_app_shell.dart';

/// Live Somali speech moderation: sequential 3–5s chunks → local ASR → bullying check.
class LiveModerationPage extends StatelessWidget {
  const LiveModerationPage({super.key});

  @override
  Widget build(BuildContext context) {
    return ResponsiveAppShell(
      activeRoute: '/live-moderation',
      title: 'Live voice moderation',
      child: const SingleChildScrollView(
        padding: EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Speak in Somali. Audio is sent in short chunks (not concurrently), '
              'transcribed with the local ASR model, then checked for bullying.',
              style: TextStyle(height: 1.35),
            ),
            SizedBox(height: 8),
            Text(
              '1st detection: gentle warning · 2nd: stronger warning · '
              '3rd: session stops temporarily.',
              style: TextStyle(height: 1.35, fontSize: 13),
            ),
            SizedBox(height: 20),
            LiveModerationRecorder(),
          ],
        ),
      ),
    );
  }
}
