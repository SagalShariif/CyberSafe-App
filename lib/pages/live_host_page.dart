import 'dart:async';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:livekit_client/livekit_client.dart' hide ConnectionState;
import 'package:permission_handler/permission_handler.dart';

import '../models/app_user.dart';
import '../models/live_session_model.dart';
import '../services/live_kit_service.dart';
import '../services/live_session_service.dart';
import '../services/user_service.dart';
import '../utils/media_helpers.dart';
import '../widgets/live_camera_off_placeholder.dart';
import '../widgets/live_caption_overlay.dart';
import '../widgets/live_chat_panel.dart';
import '../widgets/live_host_warning_overlay.dart';

/// Host screen: LiveKit publish (camera + mic) with local preview.
class LiveHostPage extends StatefulWidget {
  final LiveSessionModel session;

  const LiveHostPage({super.key, required this.session});

  @override
  State<LiveHostPage> createState() => _LiveHostPageState();
}

class _LiveHostPageState extends State<LiveHostPage> {
  late LiveSessionModel _session;
  bool _busy = false;
  bool _starting = true;
  bool _closing = false;
  bool _micEnabled = true;
  bool _cameraEnabled = true;
  bool _hasLocalVideo = false;
  int _lastViewerCount = 0;
  String _status = 'Starting…';
  AppUser? _hostProfile;
  Timer? _heartbeatTimer;
  StreamSubscription<LiveSessionModel?>? _sessionSub;
  LiveKitService? _liveKit;

  /// Keeps the platform video view stable across overlay/setState rebuilds.
  final GlobalKey _cameraPreviewKey = GlobalKey();

  @override
  void initState() {
    super.initState();
    _session = widget.session;
    _startHeartbeat();
    unawaited(_loadHostProfile());
    _sessionSub = LiveSessionService.sessionStream(_session.id).listen((s) {
      if (!mounted || s == null || _closing) return;
      setState(() => _session = s);
      if (!s.isLive) {
        _heartbeatTimer?.cancel();
        unawaited(_closeBecauseEnded());
      }
    });
    unawaited(_startBroadcast());
  }

  Future<void> _loadHostProfile() async {
    final uid = FirebaseAuth.instance.currentUser?.uid ?? _session.hostId;
    if (uid.isEmpty) return;
    try {
      final profile = await UserService.getUser(uid);
      if (!mounted || profile == null) return;
      LiveChatAvatarResolver.primeFromUser(uid, profile);
      setState(() => _hostProfile = profile);
    } catch (_) {}
  }

  Future<void> _closeBecauseEnded() async {
    if (_closing || !mounted) return;
    _closing = true;
    await _teardownLiveKit();
    if (!mounted) return;
    final navigator = Navigator.of(context);
    if (navigator.canPop()) navigator.pop();
  }

  @override
  void dispose() {
    _heartbeatTimer?.cancel();
    unawaited(_sessionSub?.cancel());
    unawaited(_teardownLiveKit());
    super.dispose();
  }

  Future<void> _teardownLiveKit() async {
    final lk = _liveKit;
    _liveKit = null;
    if (lk != null) {
      lk.removeListener(_onLiveKitChanged);
      await lk.disconnect();
      lk.dispose();
    }
  }

  void _onLiveKitChanged() {
    if (!mounted || _closing) return;
    final lk = _liveKit;
    if (lk == null) return;

    // Defer so track updates never run during build.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _closing || _liveKit != lk) return;
      final local = lk.room?.localParticipant;
      final hasVideo = lk.localVideoTrack != null;
      final mic = local?.isMicrophoneEnabled() ?? _micEnabled;
      final cam = local?.isCameraEnabled() ?? _cameraEnabled;
      final viewerCount = lk.connectedViewerCount;
      final nextStatus = lk.status;

      final needsRebuild = _starting ||
          hasVideo != _hasLocalVideo ||
          mic != _micEnabled ||
          cam != _cameraEnabled ||
          viewerCount != _lastViewerCount;

      _status = nextStatus;
      _lastViewerCount = viewerCount;
      if (!needsRebuild) return;

      setState(() {
        _starting = false;
        _hasLocalVideo = hasVideo;
        _micEnabled = mic;
        _cameraEnabled = cam;
      });
    });
  }

  void _startHeartbeat() {
    final user = FirebaseAuth.instance.currentUser;
    if (user == null) return;
    _heartbeatTimer?.cancel();
    _heartbeatTimer = Timer.periodic(const Duration(seconds: 15), (_) {
      unawaited(
        LiveSessionService.touchHeartbeat(
          sessionId: _session.id,
          hostId: user.uid,
        ),
      );
    });
  }

  Future<bool> _requestPermissions() async {
    final cam = await Permission.camera.request();
    final mic = await Permission.microphone.request();
    if (!cam.isGranted && !mic.isGranted) {
      return false;
    }
    if (!cam.isGranted) {
      setState(() {
        _starting = false;
        _status = 'Camera permission is required to go live.';
      });
      return false;
    }
    if (!mic.isGranted) {
      setState(() {
        _starting = false;
        _status = 'Microphone permission is required to go live.';
      });
      return false;
    }
    return true;
  }

  Future<void> _startBroadcast() async {
    final user = FirebaseAuth.instance.currentUser;
    if (user == null) {
      setState(() {
        _starting = false;
        _status = 'Not signed in';
      });
      return;
    }

    final granted = await _requestPermissions();
    if (!mounted || !granted) return;

    final lk = LiveKitService();
    lk.addListener(_onLiveKitChanged);

    try {
      setState(() {
        _liveKit = lk;
        _status = 'Connecting…';
      });

      final displayName = await UserService.getDisplayName(user.uid);
      // Room name = live session ID (unique per session; not a shared permanent room).
      await lk.connectAsHost(
        roomName: _session.id,
        participantIdentity: user.uid,
        participantName: displayName,
      );
      if (!mounted) {
        lk.removeListener(_onLiveKitChanged);
        await lk.disconnect();
        lk.dispose();
        return;
      }
      setState(() {
        _starting = false;
        _status = lk.status;
        _hasLocalVideo = lk.localVideoTrack != null;
        _micEnabled =
            lk.room?.localParticipant?.isMicrophoneEnabled() ?? true;
        _cameraEnabled =
            lk.room?.localParticipant?.isCameraEnabled() ?? true;
      });
    } catch (e) {
      await lk.disconnect();
      lk.removeListener(_onLiveKitChanged);
      lk.dispose();
      if (!mounted) return;
      setState(() {
        _liveKit = null;
        _starting = false;
        _hasLocalVideo = false;
        _status = 'Could not go live: $e';
      });
    }
  }

  Future<void> _toggleMicrophone() async {
    final local = _liveKit?.room?.localParticipant;
    if (local == null || _busy || _starting) return;
    final next = !_micEnabled;
    try {
      await local.setMicrophoneEnabled(next);
      if (!mounted) return;
      setState(() => _micEnabled = local.isMicrophoneEnabled());
    } catch (_) {}
  }

  Future<void> _toggleCamera() async {
    final local = _liveKit?.room?.localParticipant;
    if (local == null || _busy || _starting) return;
    final next = !_cameraEnabled;
    try {
      await local.setCameraEnabled(next);
      if (!mounted) return;
      setState(() {
        _cameraEnabled = local.isCameraEnabled();
        _hasLocalVideo = _liveKit?.localVideoTrack != null;
      });
    } catch (_) {}
  }

  Future<void> _leaveToLobby() async {
    if (_busy || _starting) return;
    await _teardownLiveKit();
    if (!mounted) return;
    Navigator.pop(context);
  }

  Future<void> _endLive() async {
    final user = FirebaseAuth.instance.currentUser;
    if (user == null || _busy || _starting) return;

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

    final navigator = Navigator.of(context);
    final messenger = ScaffoldMessenger.of(context);

    setState(() => _busy = true);
    _closing = true;
    try {
      await _teardownLiveKit();
      await LiveSessionService.endLive(
        sessionId: _session.id,
        hostId: user.uid,
      );
      if (!mounted) return;
      navigator.pop(true);
    } catch (e) {
      _closing = false;
      if (!mounted) return;
      setState(() => _busy = false);
      messenger.showSnackBar(
        SnackBar(content: Text('Could not end live: $e')),
      );
    }
  }

  String get _hostDisplayName {
    final fromProfile = _hostProfile?.displayName.trim() ?? '';
    if (fromProfile.isNotEmpty) return fromProfile;
    final fromSession = _session.hostName.trim();
    if (fromSession.isNotEmpty) return fromSession;
    return 'Host';
  }

  String get _hostChatName {
    final username = _hostProfile?.username.trim() ?? '';
    if (username.isNotEmpty) return username;
    return _hostDisplayName;
  }

  String? get _hostChatAvatar {
    final url = _hostProfile?.profileImageUrl.trim() ?? '';
    return url.isNotEmpty ? url : null;
  }

  int get _viewerCount {
    if (_liveKit?.isConnected == true) {
      return _liveKit!.connectedViewerCount;
    }
    return _session.viewerCount;
  }

  void _openViewersSheet() {
    final lk = _liveKit;
    if (lk == null || !mounted) return;
    final count = lk.connectedViewerCount;
    debugPrint('LiveHostPage: opening viewers sheet count=$count');

    showModalBottomSheet<void>(
      context: context,
      backgroundColor: const Color(0xFF111827),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(18)),
      ),
      builder: (ctx) {
        return SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 10, 16, 16),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Center(
                  child: Container(
                    width: 36,
                    height: 4,
                    decoration: BoxDecoration(
                      color: Colors.white.withValues(alpha: 0.22),
                      borderRadius: BorderRadius.circular(99),
                    ),
                  ),
                ),
                const SizedBox(height: 14),
                const Text(
                  'Viewers',
                  style: TextStyle(
                    color: Colors.white,
                    fontWeight: FontWeight.w800,
                    fontSize: 18,
                  ),
                ),
                const SizedBox(height: 12),
                ConstrainedBox(
                  constraints: BoxConstraints(
                    maxHeight: MediaQuery.sizeOf(ctx).height * 0.5,
                  ),
                  child: ValueListenableBuilder<List<LiveViewerInfo>>(
                    valueListenable: lk.connectedViewers,
                    builder: (context, viewers, _) {
                      if (viewers.isEmpty) {
                        return const Padding(
                          padding: EdgeInsets.symmetric(vertical: 28),
                          child: Text(
                            'No viewers yet',
                            textAlign: TextAlign.center,
                            style: TextStyle(
                              color: Colors.white54,
                              fontSize: 15,
                              fontWeight: FontWeight.w500,
                            ),
                          ),
                        );
                      }
                      return ListView.separated(
                        shrinkWrap: true,
                        itemCount: viewers.length,
                        separatorBuilder: (_, __) => Divider(
                          height: 1,
                          color: Colors.white.withValues(alpha: 0.08),
                        ),
                        itemBuilder: (context, index) {
                          final viewer = viewers[index];
                          final photo = viewer.photoUrl?.trim();
                          final hasPhoto = photo != null && photo.isNotEmpty;
                          final initials = userInitials(viewer.displayName);
                          return ListTile(
                            contentPadding: EdgeInsets.zero,
                            leading: CircleAvatar(
                              radius: 20,
                              backgroundColor: const Color(0xFF334155),
                              backgroundImage:
                                  hasPhoto ? NetworkImage(photo) : null,
                              child: hasPhoto
                                  ? null
                                  : Text(
                                      initials,
                                      style: const TextStyle(
                                        color: Colors.white,
                                        fontWeight: FontWeight.w700,
                                        fontSize: 13,
                                      ),
                                    ),
                            ),
                            title: Text(
                              viewer.displayName,
                              style: const TextStyle(
                                color: Colors.white,
                                fontWeight: FontWeight.w600,
                                fontSize: 15,
                              ),
                              overflow: TextOverflow.ellipsis,
                            ),
                            subtitle: Text(
                              'Watching',
                              style: TextStyle(
                                color: Colors.white.withValues(alpha: 0.55),
                                fontSize: 12,
                              ),
                            ),
                          );
                        },
                      );
                    },
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _buildStableCameraLayer(VideoTrack? localTrack) {
    if (_starting || (localTrack == null && _cameraEnabled)) {
      return ColoredBox(
        color: const Color(0xFF111827),
        child: Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (_starting)
                const Padding(
                  padding: EdgeInsets.only(bottom: 16),
                  child: CircularProgressIndicator(color: Colors.white),
                ),
              Padding(
                padding: const EdgeInsets.all(24),
                child: Text(
                  _statusOverlayMessage(),
                  textAlign: TextAlign.center,
                  style: const TextStyle(color: Colors.white70),
                ),
              ),
            ],
          ),
        ),
      );
    }

    if (!_cameraEnabled || localTrack == null) {
      final avatar = profileImageProvider(
        profileImageUrl: _hostProfile?.profileImageUrl,
        profileImageBase64: _hostProfile?.profileImageBase64,
      );
      return LiveCameraOffPlaceholder(
        message: 'Your camera is off',
        avatarImage: avatar,
        initials: userInitials(_hostDisplayName),
      );
    }

    // Isolated subtree + GlobalKey: overlays/captions/viewer count must not
    // recreate the local VideoTrackRenderer when only chrome state changes.
    return _StableHostCameraPreview(
      key: _cameraPreviewKey,
      track: localTrack,
    );
  }

  String _statusOverlayMessage() {
    if (_status.startsWith('Could not go live') ||
        _status.startsWith('Camera permission') ||
        _status.startsWith('Microphone permission') ||
        _status.startsWith('Not signed')) {
      return _status;
    }
    return 'Connecting…';
  }

  Widget _buildTopOverlay() {
    final avatar = profileImageProvider(
      profileImageUrl: _hostProfile?.profileImageUrl,
      profileImageBase64: _hostProfile?.profileImageBase64,
    );
    return LiveStageHeader(
      displayName: _hostDisplayName,
      avatar: avatar,
      initials: userInitials(_hostDisplayName),
      viewerCount: _viewerCount,
      onClose: (_busy || _starting)
          ? null
          : () => unawaited(_leaveToLobby()),
      onViewerCountTap: (_busy || _starting || _liveKit == null)
          ? null
          : _openViewersSheet,
      // Mobile: stacked below header; wide: same row — never forced into info Row.
      trailingActions: _buildHostControlIcons(),
    );
  }

  /// Three equal circular icons — no outer pill. Wired to existing handlers.
  Widget _buildHostControlIcons() {
    final controlsEnabled = !_busy && !_starting && _liveKit != null;

    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        _LiveRoundIconButton(
          tooltip: _micEnabled ? 'Mute microphone' : 'Unmute microphone',
          icon: _micEnabled ? Icons.mic_rounded : Icons.mic_off_rounded,
          background: _micEnabled
              ? Colors.black.withValues(alpha: 0.45)
              : const Color(0xFFE11D48).withValues(alpha: 0.92),
          onPressed: controlsEnabled
              ? () => unawaited(_toggleMicrophone())
              : null,
        ),
        const SizedBox(width: 8),
        _LiveRoundIconButton(
          tooltip: _cameraEnabled ? 'Turn camera off' : 'Turn camera on',
          icon: _cameraEnabled
              ? Icons.videocam_rounded
              : Icons.videocam_off_rounded,
          background: Colors.black.withValues(alpha: 0.45),
          onPressed:
              controlsEnabled ? () => unawaited(_toggleCamera()) : null,
        ),
        const SizedBox(width: 8),
        _LiveRoundIconButton(
          tooltip: 'End Live',
          icon: Icons.call_end_rounded,
          background: const Color(0xFFE11D48),
          onPressed: controlsEnabled ? _endLive : null,
        ),
      ],
    );
  }

  /// Caption + chat only. Keyboard lifts this strip; video/header/dock stay put.
  Widget _buildLowerStageChrome() {
    final lk = _liveKit;
    final keyboard = MediaQuery.viewInsetsOf(context).bottom;

    return Padding(
      padding: EdgeInsets.fromLTRB(8, 0, 8, 10 + keyboard),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          LiveCaptionLayer(
            captionListenable: lk?.captionText,
            padding: const EdgeInsets.symmetric(horizontal: 36),
          ),
          const SizedBox(height: 12),
          LiveChatCard(
            liveKit: lk,
            enabled: !_starting &&
                !_busy &&
                !_closing &&
                lk != null &&
                lk.isConnected,
            senderUid:
                FirebaseAuth.instance.currentUser?.uid ?? _session.hostId,
            senderName: _hostChatName,
            senderAvatar: _hostChatAvatar,
            hostId: _session.hostId,
            keyboardInset: keyboard,
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final localTrack = _liveKit?.localVideoTrack;

    return PopScope(
      canPop: !_starting && !_busy,
      onPopInvokedWithResult: (didPop, _) async {
        if (didPop) {
          await _teardownLiveKit();
        }
      },
      child: Scaffold(
        backgroundColor: Colors.black,
        // Keep video/header/controls fixed; only the bottom chrome uses viewInsets.
        resizeToAvoidBottomInset: false,
        body: SafeArea(
          child: Stack(
            fit: StackFit.expand,
            children: [
              _buildStableCameraLayer(localTrack),

              const IgnorePointer(
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      colors: [
                        Color(0x77000000),
                        Color(0x00000000),
                        Color(0x00000000),
                        Color(0x55000000),
                        Color(0x88000000),
                      ],
                      stops: [0.0, 0.12, 0.45, 0.72, 1.0],
                    ),
                  ),
                ),
              ),

              Positioned(
                top: 0,
                left: 0,
                right: 0,
                child: _buildTopOverlay(),
              ),

              Positioned(
                top: 0,
                left: 0,
                right: 0,
                child: LiveHostWarningOverlay(liveKit: _liveKit),
              ),

              Positioned(
                left: 0,
                right: 0,
                bottom: 0,
                child: _buildLowerStageChrome(),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Local camera preview kept in its own State so overlay rebuilds do not
/// recreate [VideoTrackRenderer] unless the track instance changes.
class _StableHostCameraPreview extends StatefulWidget {
  final VideoTrack track;

  const _StableHostCameraPreview({
    super.key,
    required this.track,
  });

  @override
  State<_StableHostCameraPreview> createState() =>
      _StableHostCameraPreviewState();
}

class _StableHostCameraPreviewState extends State<_StableHostCameraPreview> {
  @override
  Widget build(BuildContext context) {
    return VideoTrackRenderer(
      widget.track,
      fit: VideoViewFit.cover,
      mirrorMode: VideoViewMirrorMode.mirror,
    );
  }
}

/// Equal circular Live control (mic / camera / hang-up / leave).
class _LiveRoundIconButton extends StatelessWidget {
  static const double size = 48;

  final String tooltip;
  final IconData icon;
  final Color background;
  final VoidCallback? onPressed;

  const _LiveRoundIconButton({
    required this.tooltip,
    required this.icon,
    required this.background,
    required this.onPressed,
  });

  @override
  Widget build(BuildContext context) {
    final enabled = onPressed != null;
    return Tooltip(
      message: tooltip,
      child: Material(
        color: background.withValues(alpha: enabled ? 1 : 0.45),
        shape: const CircleBorder(),
        clipBehavior: Clip.antiAlias,
        elevation: 0,
        child: InkWell(
          customBorder: const CircleBorder(),
          onTap: onPressed,
          child: SizedBox(
            width: size,
            height: size,
            child: Icon(
              icon,
              color: Colors.white.withValues(alpha: enabled ? 1 : 0.5),
              size: 21,
            ),
          ),
        ),
      ),
    );
  }
}
