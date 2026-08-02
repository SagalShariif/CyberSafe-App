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
    final initials = userInitials(_hostDisplayName);

    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 4, 12, 0),
      child: Row(
        children: [
          IconButton(
            icon: const Icon(Icons.close, color: Colors.white),
            tooltip: 'Back to lobby',
            onPressed: (_busy || _starting)
                ? null
                : () => unawaited(_leaveToLobby()),
          ),
          CircleAvatar(
            radius: 16,
            backgroundColor: const Color(0xFF334155),
            backgroundImage: avatar,
            child: avatar == null
                ? Text(
                    initials,
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                    ),
                  )
                : null,
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              _hostDisplayName,
              style: const TextStyle(
                color: Colors.white,
                fontWeight: FontWeight.w700,
                fontSize: 16,
              ),
              overflow: TextOverflow.ellipsis,
            ),
          ),
          const SizedBox(width: 8),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
            decoration: BoxDecoration(
              color: const Color(0xFFDC2626),
              borderRadius: BorderRadius.circular(5),
            ),
            child: const Text(
              'LIVE',
              style: TextStyle(
                color: Colors.white,
                fontWeight: FontWeight.w800,
                fontSize: 11,
                letterSpacing: 0.4,
              ),
            ),
          ),
          const SizedBox(width: 4),
          Material(
            color: Colors.white.withValues(alpha: 0.10),
            borderRadius: BorderRadius.circular(20),
            child: InkWell(
              borderRadius: BorderRadius.circular(20),
              onTap: (_busy || _starting || _liveKit == null)
                  ? null
                  : _openViewersSheet,
              child: Padding(
                padding:
                    const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      Icons.visibility_outlined,
                      size: 16,
                      color: Colors.white.withValues(alpha: 0.85),
                    ),
                    const SizedBox(width: 4),
                    Text(
                      '$_viewerCount',
                      style: TextStyle(
                        color: Colors.white.withValues(alpha: 0.9),
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(width: 2),
                    Icon(
                      Icons.expand_more,
                      size: 16,
                      color: Colors.white.withValues(alpha: 0.7),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildBottomControls() {
    final controlsEnabled = !_busy && !_starting && _liveKit != null;

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 14),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (!_micEnabled)
            Padding(
              padding: const EdgeInsets.only(left: 4, bottom: 8),
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: Colors.black.withValues(alpha: 0.55),
                  borderRadius: BorderRadius.circular(16),
                  border: Border.all(
                    color: Colors.white.withValues(alpha: 0.12),
                  ),
                ),
                child: const Padding(
                  padding: EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(Icons.mic_off, color: Colors.white70, size: 14),
                      SizedBox(width: 6),
                      Text(
                        'You are muted',
                        style: TextStyle(
                          color: Colors.white70,
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          DecoratedBox(
            decoration: BoxDecoration(
              color: Colors.black.withValues(alpha: 0.45),
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: Colors.white.withValues(alpha: 0.12)),
            ),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
              child: Row(
                children: [
                  _HostControlIconButton(
                    tooltip:
                        _micEnabled ? 'Mute microphone' : 'Unmute microphone',
                    icon: _micEnabled ? Icons.mic : Icons.mic_off,
                    emphasized: !_micEnabled,
                    onPressed: controlsEnabled
                        ? () => unawaited(_toggleMicrophone())
                        : null,
                  ),
                  const SizedBox(width: 6),
                  _HostControlIconButton(
                    tooltip:
                        _cameraEnabled ? 'Turn camera off' : 'Turn camera on',
                    icon: _cameraEnabled ? Icons.videocam : Icons.videocam_off,
                    onPressed: controlsEnabled
                        ? () => unawaited(_toggleCamera())
                        : null,
                  ),
                  const Spacer(),
                  SizedBox(
                    height: 44,
                    child: ElevatedButton(
                      onPressed: controlsEnabled ? _endLive : null,
                      style: ElevatedButton.styleFrom(
                        backgroundColor: const Color(0xFFDC2626),
                        foregroundColor: Colors.white,
                        disabledBackgroundColor:
                            const Color(0xFFDC2626).withValues(alpha: 0.4),
                        elevation: 0,
                        padding: const EdgeInsets.symmetric(horizontal: 18),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(10),
                        ),
                      ),
                      child: const Text(
                        'End Live',
                        style: TextStyle(
                          fontWeight: FontWeight.w700,
                          fontSize: 14,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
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
        body: SafeArea(
          child: Stack(
            fit: StackFit.expand,
            children: [
              // Stable camera layer — not rebuilt by caption ValueListenable.
              _buildStableCameraLayer(localTrack),

              // Subtle top / bottom dark gradients over the video.
              const IgnorePointer(
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      colors: [
                        Color(0x99000000),
                        Color(0x00000000),
                        Color(0x00000000),
                        Color(0xB3000000),
                      ],
                      stops: [0.0, 0.18, 0.62, 1.0],
                    ),
                  ),
                ),
              ),

              // Top chrome
              Positioned(
                top: 0,
                left: 0,
                right: 0,
                child: _buildTopOverlay(),
              ),

              // Stage 4: host-only bullying warning (does not cover controls).
              Positioned(
                top: 0,
                left: 0,
                right: 0,
                child: LiveHostWarningOverlay(liveKit: _liveKit),
              ),

              // Raw captions — listens separately from the warning card.
              Positioned.fill(
                child: LiveCaptionLayer(
                  captionListenable: _liveKit?.captionText,
                  padding: EdgeInsets.fromLTRB(
                    16,
                    0,
                    16,
                    _micEnabled ? 86 : 118,
                  ),
                ),
              ),

              // Bottom control bar
              Positioned(
                left: 0,
                right: 0,
                bottom: 0,
                child: _buildBottomControls(),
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

class _HostControlIconButton extends StatelessWidget {
  final String tooltip;
  final IconData icon;
  final VoidCallback? onPressed;
  final bool emphasized;

  const _HostControlIconButton({
    required this.tooltip,
    required this.icon,
    required this.onPressed,
    this.emphasized = false,
  });

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: tooltip,
      child: Material(
        color: emphasized
            ? const Color(0xFFDC2626).withValues(alpha: 0.85)
            : Colors.white.withValues(alpha: 0.12),
        shape: const CircleBorder(),
        child: InkWell(
          customBorder: const CircleBorder(),
          onTap: onPressed,
          child: SizedBox(
            width: 44,
            height: 44,
            child: Icon(icon, color: Colors.white, size: 22),
          ),
        ),
      ),
    );
  }
}
