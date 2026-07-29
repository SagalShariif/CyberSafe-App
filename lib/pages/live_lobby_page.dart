import 'dart:async';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';

import '../models/live_session_model.dart';
import '../services/live_session_service.dart';
import '../widgets/responsive_app_shell.dart';
import 'live_host_page.dart';
import 'live_viewer_page.dart';

/// Social Live Lobby (Phase 1): list active lives + Go Live / End Live.
///
/// Separate from `/live-moderation` voice moderation.
class LiveLobbyPage extends StatefulWidget {
  const LiveLobbyPage({super.key});

  @override
  State<LiveLobbyPage> createState() => _LiveLobbyPageState();
}

class _LiveLobbyPageState extends State<LiveLobbyPage> {
  static const _primaryPurple = Color(0xFF5548F5);

  LiveSessionModel? _myLiveSession;
  bool _busy = false;
  Timer? _heartbeatTimer;

  @override
  void initState() {
    super.initState();
    unawaited(_loadMyLiveSession());
  }

  @override
  void dispose() {
    _heartbeatTimer?.cancel();
    super.dispose();
  }

  Future<void> _loadMyLiveSession() async {
    final user = FirebaseAuth.instance.currentUser;
    if (user == null) return;
    try {
      final session =
          await LiveSessionService.findActiveSessionForHost(user.uid);
      if (!mounted) return;
      setState(() => _myLiveSession = session);
      _syncHeartbeat(session);
    } catch (e) {
      debugPrint('LiveLobbyPage: failed to load host session: $e');
    }
  }

  void _syncHeartbeat(LiveSessionModel? session) {
    _heartbeatTimer?.cancel();
    _heartbeatTimer = null;
    final user = FirebaseAuth.instance.currentUser;
    // Host page owns heartbeat while you are on that screen.
    if (session == null || user == null || !session.isLive) return;
  }

  Future<String?> _askLiveTitle() async {
    return showDialog<String>(
      context: context,
      builder: (ctx) => const _GoLiveTitleDialog(),
    );
  }

  Future<void> _onGoLive() async {
    final user = FirebaseAuth.instance.currentUser;
    if (user == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Sign in to go live.')),
      );
      return;
    }

    final title = await _askLiveTitle();
    if (title == null || !mounted) return;

    final navigator = Navigator.of(context);
    final messenger = ScaffoldMessenger.of(context);

    setState(() => _busy = true);
    try {
      final session = await LiveSessionService.goLive(
        hostId: user.uid,
        title: title,
      );

      if (!mounted) return;

      setState(() {
        _myLiveSession = session;
        _busy = false;
      });

      // Navigate only after the document exists (never from build()).
      await navigator.push<void>(
        MaterialPageRoute<void>(
          builder: (_) => LiveHostPage(session: session),
        ),
      );

      if (!mounted) return;
      await _loadMyLiveSession();
    } catch (e) {
      if (!mounted) return;
      messenger.showSnackBar(
        SnackBar(content: Text('Could not go live: $e')),
      );
      setState(() => _busy = false);
    }
  }

  Future<void> _onEndLive() async {
    final user = FirebaseAuth.instance.currentUser;
    final session = _myLiveSession;
    if (user == null || session == null) return;

    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('End Live'),
        content: const Text('End your live session for everyone in the lobby?'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          ElevatedButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('End Live'),
          ),
        ],
      ),
    );
    if (confirm != true || !mounted) return;

    setState(() => _busy = true);
    try {
      await LiveSessionService.endLive(
        sessionId: session.id,
        hostId: user.uid,
      );
      if (!mounted) return;
      setState(() => _myLiveSession = null);
      _syncHeartbeat(null);
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Live ended.')),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Could not end live: $e')),
      );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _openHostPage(LiveSessionModel session) async {
    if (!context.mounted) return;
    final navigator = Navigator.of(context);
    await navigator.push<void>(
      MaterialPageRoute<void>(
        builder: (_) => LiveHostPage(session: session),
      ),
    );
    if (!mounted) return;
    await _loadMyLiveSession();
  }

  Future<void> _openViewerPage(LiveSessionModel session) async {
    if (!context.mounted) return;
    final navigator = Navigator.of(context);
    await navigator.push<void>(
      MaterialPageRoute<void>(
        builder: (_) => LiveViewerPage(session: session),
      ),
    );
  }

  String _formatStartedAt(DateTime? startedAt) {
    if (startedAt == null) return 'Just now';
    final local = startedAt.toLocal();
    final hh = local.hour.toString().padLeft(2, '0');
    final mm = local.minute.toString().padLeft(2, '0');
    return 'Started $hh:$mm';
  }

  @override
  Widget build(BuildContext context) {
    final user = FirebaseAuth.instance.currentUser;
    final colorScheme = Theme.of(context).colorScheme;
    final iAmLive = _myLiveSession?.isLive == true;

    return ResponsiveAppShell(
      activeRoute: '/live',
      title: 'Live',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Live Lobby',
                  style: Theme.of(context).textTheme.titleLarge?.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                ),
                const SizedBox(height: 6),
                Text(
                  'Phase 1: session discovery only. Streaming and captions come later. '
                  'Voice moderation remains on the separate Live Moderation page.',
                  style: TextStyle(
                    color: colorScheme.onSurfaceVariant,
                    height: 1.35,
                  ),
                ),
                const SizedBox(height: 16),
                if (user == null)
                  Text(
                    'Sign in to go live or browse active sessions.',
                    style: TextStyle(color: colorScheme.onSurfaceVariant),
                  )
                else
                  Row(
                    children: [
                      Expanded(
                        child: ElevatedButton.icon(
                          onPressed: _busy
                              ? null
                              : (iAmLive
                                  ? () {
                                      final session = _myLiveSession;
                                      if (session != null) {
                                        unawaited(_openHostPage(session));
                                      }
                                    }
                                  : _onGoLive),
                          icon: Icon(iAmLive ? Icons.open_in_new : Icons.podcasts),
                          label: Text(iAmLive ? 'Open host screen' : 'Go Live'),
                          style: ElevatedButton.styleFrom(
                            backgroundColor: _primaryPurple,
                            foregroundColor: Colors.white,
                            padding: const EdgeInsets.symmetric(vertical: 14),
                          ),
                        ),
                      ),
                      if (iAmLive) ...[
                        const SizedBox(width: 10),
                        Expanded(
                          child: OutlinedButton.icon(
                            onPressed: _busy ? null : _onEndLive,
                            icon: const Icon(Icons.stop_circle_outlined),
                            label: const Text('End Live'),
                            style: OutlinedButton.styleFrom(
                              foregroundColor: const Color(0xFFDC2626),
                              side: const BorderSide(color: Color(0xFFDC2626)),
                              padding: const EdgeInsets.symmetric(vertical: 14),
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),
                if (iAmLive && _myLiveSession != null) ...[
                  const SizedBox(height: 12),
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: const Color(0xFFFEF2F2),
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: const Color(0xFFFECACA)),
                    ),
                    child: Row(
                      children: [
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 4,
                          ),
                          decoration: BoxDecoration(
                            color: const Color(0xFFDC2626),
                            borderRadius: BorderRadius.circular(6),
                          ),
                          child: const Text(
                            'LIVE',
                            style: TextStyle(
                              color: Colors.white,
                              fontWeight: FontWeight.w800,
                              fontSize: 12,
                            ),
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Text(
                            _myLiveSession!.title,
                            style: const TextStyle(fontWeight: FontWeight.w600),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ],
            ),
          ),
          const Divider(height: 1),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
            child: Text(
              'Active lives',
              style: Theme.of(context).textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
            ),
          ),
          Expanded(
            child: StreamBuilder<List<LiveSessionModel>>(
              stream: LiveSessionService.activeSessionsStream(),
              builder: (context, snapshot) {
                if (snapshot.hasError) {
                  return Center(
                    child: Padding(
                      padding: const EdgeInsets.all(24),
                      child: Text(
                        'Could not load live sessions.\n${snapshot.error}',
                        textAlign: TextAlign.center,
                        style: TextStyle(color: colorScheme.error),
                      ),
                    ),
                  );
                }

                if (snapshot.connectionState == ConnectionState.waiting &&
                    !snapshot.hasData) {
                  return const Center(child: CircularProgressIndicator());
                }

                final sessions = snapshot.data ?? const <LiveSessionModel>[];
                if (sessions.isEmpty) {
                  return Center(
                    child: Text(
                      'No one is live right now.\nBe the first to Go Live.',
                      textAlign: TextAlign.center,
                      style: TextStyle(color: colorScheme.onSurfaceVariant),
                    ),
                  );
                }

                return ListView.separated(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
                  itemCount: sessions.length,
                  separatorBuilder: (_, __) => const SizedBox(height: 8),
                  itemBuilder: (context, index) {
                    final session = sessions[index];
                    final isMine = user?.uid == session.hostId;
                    return ListTile(
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12),
                        side: BorderSide(color: colorScheme.outlineVariant),
                      ),
                      leading: CircleAvatar(
                        backgroundColor: _primaryPurple.withValues(alpha: 0.15),
                        child: const Icon(
                          Icons.videocam,
                          color: _primaryPurple,
                        ),
                      ),
                      title: Text(
                        session.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontWeight: FontWeight.w600),
                      ),
                      subtitle: Text(
                        '${session.hostName}'
                        '${isMine ? ' (you)' : ''}'
                        ' · ${session.viewerCount} watching'
                        ' · ${_formatStartedAt(session.startedAt)}',
                      ),
                      trailing: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 4,
                        ),
                        decoration: BoxDecoration(
                          color: const Color(0xFFDC2626),
                          borderRadius: BorderRadius.circular(6),
                        ),
                        child: const Text(
                          'LIVE',
                          style: TextStyle(
                            color: Colors.white,
                            fontWeight: FontWeight.w800,
                            fontSize: 11,
                          ),
                        ),
                      ),
                      onTap: () {
                        if (isMine) {
                          unawaited(_openHostPage(session));
                          return;
                        }
                        unawaited(_openViewerPage(session));
                      },
                    );
                  },
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}

/// Owns its [TextEditingController] so it is not disposed while the dialog
/// route still has dependents (avoids `_dependents.isEmpty` assertion).
class _GoLiveTitleDialog extends StatefulWidget {
  const _GoLiveTitleDialog();

  @override
  State<_GoLiveTitleDialog> createState() => _GoLiveTitleDialogState();
}

class _GoLiveTitleDialogState extends State<_GoLiveTitleDialog> {
  late final TextEditingController _titleController;

  @override
  void initState() {
    super.initState();
    _titleController = TextEditingController();
  }

  @override
  void dispose() {
    _titleController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Go Live'),
      content: TextField(
        controller: _titleController,
        textCapitalization: TextCapitalization.sentences,
        decoration: const InputDecoration(
          labelText: 'Title (optional)',
          hintText: 'What are you talking about?',
          border: OutlineInputBorder(),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        ElevatedButton(
          onPressed: () => Navigator.pop(context, _titleController.text.trim()),
          child: const Text('Go Live'),
        ),
      ],
    );
  }
}
