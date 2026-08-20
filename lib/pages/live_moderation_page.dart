import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';

import '../services/admin_service.dart';
import '../widgets/live_moderation_recorder.dart';
import '../widgets/responsive_app_shell.dart';

/// Live Somali speech moderation: sequential 3–5s chunks → local ASR → bullying check.
class LiveModerationPage extends StatefulWidget {
  const LiveModerationPage({super.key});

  @override
  State<LiveModerationPage> createState() => _LiveModerationPageState();
}

class _LiveModerationPageState extends State<LiveModerationPage> {
  Stream<bool>? _isAdminStream;
  String? _boundUid;
  bool _redirectScheduled = false;

  void _ensureStreams(String uid) {
    if (_boundUid == uid && _isAdminStream != null) return;
    _boundUid = uid;
    _isAdminStream = AdminService.isAdminStream(uid);
  }

  void _redirectTo(String route) {
    if (_redirectScheduled) return;
    _redirectScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      Navigator.pushReplacementNamed(context, route);
    });
  }

  @override
  Widget build(BuildContext context) {
    final user = FirebaseAuth.instance.currentUser;
    if (user == null) {
      _redirectTo('/login');
      return const Scaffold(
        body: Center(child: CircularProgressIndicator()),
      );
    }

    _ensureStreams(user.uid);

    return StreamBuilder<bool>(
      stream: _isAdminStream,
      builder: (context, adminSnap) {
        if (!adminSnap.hasData) {
          return const Scaffold(
            body: Center(child: CircularProgressIndicator()),
          );
        }

        if (adminSnap.data != true) {
          _redirectTo('/feed');
          return const Scaffold(
            body: Center(child: CircularProgressIndicator()),
          );
        }

        return _buildModerationPage(context);
      },
    );
  }

  Widget _buildModerationPage(BuildContext context) {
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
