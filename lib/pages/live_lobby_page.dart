import 'dart:async';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';

import '../models/app_user.dart';
import '../models/live_session_model.dart';
import '../services/live_session_service.dart';
import '../services/user_service.dart';
import '../utils/media_helpers.dart';
import '../widgets/responsive_app_shell.dart';
import 'live_host_page.dart';
import 'live_viewer_page.dart';

/// Public Live discovery: browse active lives and start your own.
class LiveLobbyPage extends StatefulWidget {
  const LiveLobbyPage({super.key});

  @override
  State<LiveLobbyPage> createState() => _LiveLobbyPageState();
}

class _LiveLobbyPageState extends State<LiveLobbyPage> {
  static const _accentA = Color(0xFF5548F5);
  static const _accentB = Color(0xFF7C3AED);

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

  Widget _buildGoLiveCta({
    required bool iAmLive,
    required bool signedIn,
  }) {
    final onTap = !signedIn || _busy
        ? null
        : (iAmLive
            ? () {
                final session = _myLiveSession;
                if (session != null) unawaited(_openHostPage(session));
              }
            : _onGoLive);

    return Material(
      color: Colors.transparent,
      borderRadius: BorderRadius.circular(20),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(20),
        child: Ink(
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(20),
            gradient: LinearGradient(
              colors: onTap == null
                  ? [
                      _accentA.withValues(alpha: 0.45),
                      _accentB.withValues(alpha: 0.45),
                    ]
                  : const [_accentA, _accentB],
              begin: Alignment.centerLeft,
              end: Alignment.centerRight,
            ),
            boxShadow: onTap == null
                ? null
                : [
                    BoxShadow(
                      color: _accentB.withValues(alpha: 0.28),
                      blurRadius: 16,
                      offset: const Offset(0, 6),
                    ),
                  ],
          ),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 16),
            child: Row(
              children: [
                Container(
                  width: 44,
                  height: 44,
                  decoration: BoxDecoration(
                    color: Colors.white.withValues(alpha: 0.18),
                    shape: BoxShape.circle,
                  ),
                  child: Icon(
                    iAmLive ? Icons.sensors_rounded : Icons.cell_tower_rounded,
                    color: Colors.white,
                    size: 22,
                  ),
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        iAmLive ? 'Return to your Live' : 'Go Live',
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 17,
                          fontWeight: FontWeight.w800,
                          letterSpacing: 0.1,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        iAmLive
                            ? 'Jump back into your stream'
                            : 'Start your own live stream',
                        style: TextStyle(
                          color: Colors.white.withValues(alpha: 0.88),
                          fontSize: 13,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                    ],
                  ),
                ),
                Icon(
                  Icons.arrow_forward_rounded,
                  color: Colors.white.withValues(alpha: 0.9),
                  size: 20,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final user = FirebaseAuth.instance.currentUser;
    final colorScheme = Theme.of(context).colorScheme;
    final iAmLive = _myLiveSession?.isLive == true;
    final maxContentWidth = kIsWeb ? 720.0 : double.infinity;

    return ResponsiveAppShell(
      activeRoute: '/live',
      title: 'Live',
      child: Center(
        child: ConstrainedBox(
          constraints: BoxConstraints(maxWidth: maxContentWidth),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 18, 16, 8),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Live',
                      style: Theme.of(context).textTheme.headlineSmall?.copyWith(
                            fontWeight: FontWeight.w800,
                            letterSpacing: 0.2,
                          ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      'Watch live streams or start your own.',
                      style: TextStyle(
                        color: colorScheme.onSurfaceVariant,
                        fontSize: 14,
                        height: 1.35,
                      ),
                    ),
                    const SizedBox(height: 16),
                    if (user == null)
                      Text(
                        'Sign in to go live or watch active streams.',
                        style: TextStyle(color: colorScheme.onSurfaceVariant),
                      )
                    else ...[
                      _buildGoLiveCta(iAmLive: iAmLive, signedIn: true),
                      if (iAmLive) ...[
                        const SizedBox(height: 10),
                        OutlinedButton.icon(
                          onPressed: _busy ? null : _onEndLive,
                          icon: const Icon(Icons.stop_circle_outlined, size: 18),
                          label: const Text('End Live'),
                          style: OutlinedButton.styleFrom(
                            foregroundColor: const Color(0xFFDC2626),
                            side: const BorderSide(color: Color(0xFFDC2626)),
                            padding: const EdgeInsets.symmetric(
                              vertical: 12,
                              horizontal: 14,
                            ),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(14),
                            ),
                          ),
                        ),
                        if (_myLiveSession != null) ...[
                          const SizedBox(height: 10),
                          DecoratedBox(
                            decoration: BoxDecoration(
                              color: const Color(0xFFDC2626).withValues(
                                alpha: Theme.of(context).brightness ==
                                        Brightness.dark
                                    ? 0.18
                                    : 0.08,
                              ),
                              borderRadius: BorderRadius.circular(14),
                              border: Border.all(
                                color: const Color(0xFFDC2626)
                                    .withValues(alpha: 0.35),
                              ),
                            ),
                            child: Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 12,
                                vertical: 10,
                              ),
                              child: Row(
                                children: [
                                  Container(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 8,
                                      vertical: 3,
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
                                  const SizedBox(width: 10),
                                  Expanded(
                                    child: Text(
                                      _myLiveSession!.title.isNotEmpty
                                          ? _myLiveSession!.title
                                          : 'You are live now',
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(
                                        fontWeight: FontWeight.w600,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ],
                      ],
                    ],
                  ],
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 10, 16, 6),
                child: Text(
                  'Active lives',
                  style: Theme.of(context).textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.w800,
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
                            'Could not load live streams right now.',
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

                    final sessions =
                        snapshot.data ?? const <LiveSessionModel>[];
                    if (sessions.isEmpty) {
                      return Center(
                        child: Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 28),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(
                                Icons.live_tv_rounded,
                                size: 42,
                                color: colorScheme.onSurfaceVariant
                                    .withValues(alpha: 0.55),
                              ),
                              const SizedBox(height: 12),
                              Text(
                                'No one is live right now.',
                                textAlign: TextAlign.center,
                                style: TextStyle(
                                  color: colorScheme.onSurface,
                                  fontSize: 16,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                              const SizedBox(height: 6),
                              Text(
                                'Start a Live and be the first.',
                                textAlign: TextAlign.center,
                                style: TextStyle(
                                  color: colorScheme.onSurfaceVariant,
                                  fontSize: 14,
                                ),
                              ),
                            ],
                          ),
                        ),
                      );
                    }

                    return ListView.separated(
                      padding: const EdgeInsets.fromLTRB(16, 4, 16, 28),
                      itemCount: sessions.length,
                      separatorBuilder: (_, __) => const SizedBox(height: 10),
                      itemBuilder: (context, index) {
                        final session = sessions[index];
                        final isMine = user?.uid == session.hostId;
                        return _ActiveLiveCard(
                          session: session,
                          isMine: isMine,
                          startedLabel: _formatStartedAt(session.startedAt),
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
        ),
      ),
    );
  }
}

/// Modern Active Live preview card with host avatar (loaded once per host).
class _ActiveLiveCard extends StatefulWidget {
  final LiveSessionModel session;
  final bool isMine;
  final String startedLabel;
  final VoidCallback onTap;

  const _ActiveLiveCard({
    required this.session,
    required this.isMine,
    required this.startedLabel,
    required this.onTap,
  });

  @override
  State<_ActiveLiveCard> createState() => _ActiveLiveCardState();
}

class _ActiveLiveCardState extends State<_ActiveLiveCard> {
  AppUser? _host;
  bool _loadingAvatar = true;

  @override
  void initState() {
    super.initState();
    unawaited(_loadHost());
  }

  @override
  void didUpdateWidget(covariant _ActiveLiveCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.session.hostId != widget.session.hostId) {
      unawaited(_loadHost());
    }
  }

  Future<void> _loadHost() async {
    final hostId = widget.session.hostId;
    if (hostId.isEmpty) {
      if (mounted) setState(() => _loadingAvatar = false);
      return;
    }
    try {
      final user = await UserService.getUser(hostId);
      if (!mounted) return;
      setState(() {
        _host = user;
        _loadingAvatar = false;
      });
    } catch (_) {
      if (mounted) setState(() => _loadingAvatar = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final session = widget.session;
    final displayName = (_host?.username.trim().isNotEmpty == true)
        ? _host!.username.trim()
        : (_host?.displayName.trim().isNotEmpty == true
            ? _host!.displayName.trim()
            : session.hostName);
    final avatar = profileImageProvider(
      profileImageUrl: _host?.profileImageUrl,
      profileImageBase64: _host?.profileImageBase64,
    );
    final initials = userInitials(displayName);
    final viewers = session.viewerCount;
    final viewerLabel = viewers == 1 ? '1 viewer' : '$viewers viewers';

    return Material(
      color: colorScheme.surfaceContainerHighest.withValues(alpha: 0.55),
      borderRadius: BorderRadius.circular(18),
      child: InkWell(
        onTap: widget.onTap,
        borderRadius: BorderRadius.circular(18),
        child: Ink(
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(18),
            border: Border.all(
              color: colorScheme.outlineVariant.withValues(alpha: 0.8),
            ),
          ),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(14, 14, 14, 14),
            child: Row(
              children: [
                CircleAvatar(
                  radius: 26,
                  backgroundColor: colorScheme.primary.withValues(alpha: 0.12),
                  backgroundImage: avatar,
                  child: avatar == null
                      ? (_loadingAvatar
                          ? SizedBox(
                              width: 16,
                              height: 16,
                              child: CircularProgressIndicator(
                                strokeWidth: 2,
                                color: colorScheme.primary,
                              ),
                            )
                          : Text(
                              initials,
                              style: TextStyle(
                                color: colorScheme.primary,
                                fontWeight: FontWeight.w800,
                                fontSize: 14,
                              ),
                            ))
                      : null,
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Flexible(
                            child: Text(
                              displayName,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontWeight: FontWeight.w800,
                                fontSize: 15.5,
                              ),
                            ),
                          ),
                          if (widget.isMine) ...[
                            const SizedBox(width: 6),
                            Text(
                              'you',
                              style: TextStyle(
                                color: colorScheme.onSurfaceVariant,
                                fontSize: 12,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ],
                        ],
                      ),
                      const SizedBox(height: 3),
                      Text(
                        'LIVE NOW',
                        style: TextStyle(
                          color: const Color(0xFFDC2626).withValues(alpha: 0.95),
                          fontSize: 12,
                          fontWeight: FontWeight.w800,
                          letterSpacing: 0.3,
                        ),
                      ),
                      const SizedBox(height: 3),
                      Row(
                        children: [
                          Icon(
                            Icons.remove_red_eye_outlined,
                            size: 14,
                            color: colorScheme.onSurfaceVariant,
                          ),
                          const SizedBox(width: 4),
                          Flexible(
                            child: Text(
                              '$viewerLabel · ${widget.startedLabel}',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                color: colorScheme.onSurfaceVariant,
                                fontSize: 12.5,
                                fontWeight: FontWeight.w500,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
                  decoration: BoxDecoration(
                    color: const Color(0xFFDC2626),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: const Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(Icons.videocam_rounded, color: Colors.white, size: 13),
                      SizedBox(width: 4),
                      Text(
                        'LIVE',
                        style: TextStyle(
                          color: Colors.white,
                          fontWeight: FontWeight.w800,
                          fontSize: 11,
                          letterSpacing: 0.3,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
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
