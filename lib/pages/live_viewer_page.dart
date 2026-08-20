import 'dart:async';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:livekit_client/livekit_client.dart' hide ConnectionState;

import '../config/live_stream_config.dart';
import '../models/app_user.dart';
import '../models/live_session_model.dart';
import '../services/live_kit_service.dart';
import '../services/live_session_service.dart';
import '../services/user_service.dart';
import '../utils/media_helpers.dart';
import '../widgets/delayed_remote_video.dart';
import '../widgets/live_camera_off_placeholder.dart';
import '../widgets/live_caption_overlay.dart';
import '../widgets/live_chat_panel.dart';

/// Viewer screen: LiveKit subscribe-only (host video + moderated audio).
class LiveViewerPage extends StatefulWidget {
  final LiveSessionModel session;

  const LiveViewerPage({super.key, required this.session});

  @override
  State<LiveViewerPage> createState() => _LiveViewerPageState();
}

class _LiveViewerPageState extends State<LiveViewerPage> {
  late LiveSessionModel _session;
  String _status = 'Connecting…';
  bool _leaving = false;
  bool _joining = true;
  bool _hasRemoteVideo = false;
  bool _hostCameraMuted = false;
  bool _videoDelayReady = false;
  bool? _lastLoggedDelayed;
  int? _lastLoggedDelayMs;
  String? _lastLoggedCameraSid;
  bool? _lastLoggedCameraOff;
  bool? _lastLoggedHostMuted;
  AppUser? _hostProfile;
  AppUser? _selfProfile;
  StreamSubscription<LiveSessionModel?>? _sessionSub;
  LiveKitService? _liveKit;

  /// Local system welcome — once per successful join (not published/moderated).
  bool _joinWelcomeShown = false;
  String? _joinWelcomeText;

  /// Keeps the platform video view stable across overlay/setState rebuilds.
  final GlobalKey _stableVideoKey = GlobalKey();

  @override
  void initState() {
    super.initState();
    _session = widget.session;
    unawaited(_loadHostProfile());
    unawaited(_loadSelfProfile());
    _sessionSub = LiveSessionService.sessionStream(_session.id).listen((s) {
      if (!mounted || s == null) return;
      setState(() => _session = s);
      if (!s.isLive) {
        _status = 'Live ended';
        unawaited(_leave(pop: true, endedByHost: true));
      }
    });
    unawaited(_join());
  }

  Future<void> _loadHostProfile() async {
    final hostId = _session.hostId;
    if (hostId.isEmpty) return;
    try {
      final profile = await UserService.getUser(hostId);
      if (!mounted || profile == null) return;
      LiveChatAvatarResolver.primeFromUser(hostId, profile);
      setState(() => _hostProfile = profile);
    } catch (_) {}
  }

  Future<void> _loadSelfProfile() async {
    final uid = FirebaseAuth.instance.currentUser?.uid;
    if (uid == null || uid.isEmpty) return;
    try {
      final profile = await UserService.getUser(uid);
      if (!mounted || profile == null) return;
      LiveChatAvatarResolver.primeFromUser(uid, profile);
      setState(() => _selfProfile = profile);
    } catch (_) {}
  }

  @override
  void dispose() {
    unawaited(_sessionSub?.cancel());
    final lk = _liveKit;
    _liveKit = null;
    final user = FirebaseAuth.instance.currentUser;
    final sessionId = _session.id;
    unawaited(() async {
      if (lk != null) {
        lk.removeListener(_onLiveKitChanged);
        await lk.disconnect();
        lk.dispose();
      }
      if (user != null) {
        try {
          await LiveSessionService.leaveAsViewer(
            sessionId: sessionId,
            viewerId: user.uid,
          );
        } catch (_) {}
      }
    }());
    super.dispose();
  }

  void _onLiveKitChanged() {
    if (!mounted || _leaving) return;
    final lk = _liveKit;
    if (lk == null) return;
    // Defer setState so track/status updates never run during build.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _leaving || _liveKit != lk) return;
      final hasVideo = lk.hostCameraAvailable.value;
      final cameraMuted = lk.hostCameraMuted.value;
      final micMuted = lk.hostMicrophoneMuted.value;
      final sid = lk.activeHostCameraTrack?.sid;
      _logCameraUiState(cameraMuted: cameraMuted, trackSid: sid);
      _logHostMutedUiState(micMuted);
      setState(() {
        _status = lk.status;
        _hasRemoteVideo = hasVideo;
        _hostCameraMuted = cameraMuted;
      });
    });
  }

  void _logCameraUiState({
    required bool cameraMuted,
    required String? trackSid,
  }) {
    if (cameraMuted) {
      if (_lastLoggedCameraOff == true) return;
      _lastLoggedCameraOff = true;
      _lastLoggedCameraSid = null;
      debugPrint('LiveViewerPage: showing camera-off placeholder');
      return;
    }
    if (trackSid != null && trackSid != _lastLoggedCameraSid) {
      _lastLoggedCameraOff = false;
      _lastLoggedCameraSid = trackSid;
      debugPrint('LiveViewerPage: rendering host camera track sid=$trackSid');
    } else if (!cameraMuted) {
      _lastLoggedCameraOff = false;
    }
  }

  void _logHostMutedUiState(bool micMuted) {
    if (micMuted == _lastLoggedHostMuted) return;
    _lastLoggedHostMuted = micMuted;
    if (micMuted) {
      debugPrint('LiveViewerPage: showing host-muted state');
    }
  }

  Future<void> _join() async {
    final user = FirebaseAuth.instance.currentUser;
    if (user == null) {
      setState(() {
        _joining = false;
        _status = 'Sign in to watch.';
      });
      return;
    }

    final lk = LiveKitService();
    lk.addListener(_onLiveKitChanged);

    try {
      setState(() {
        _joining = true;
        _status = 'Connecting…';
        _liveKit = lk;
      });

      final name = await UserService.getDisplayName(user.uid);
      await LiveSessionService.joinAsViewer(
        sessionId: _session.id,
        viewerId: user.uid,
        displayName: name,
      );

      await lk.connectAsViewer(
        roomName: _session.id,
        participantIdentity: user.uid,
        participantName: name,
      );
      if (!mounted) {
        await lk.disconnect();
        lk.dispose();
        await LiveSessionService.leaveAsViewer(
          sessionId: _session.id,
          viewerId: user.uid,
        );
        return;
      }
      setState(() {
        _joining = false;
        _status = lk.status;
        _hasRemoteVideo = lk.hostCameraAvailable.value;
        _hostCameraMuted = lk.hostCameraMuted.value;
        if (!_joinWelcomeShown) {
          _joinWelcomeShown = true;
          final hostName = _hostDisplayName.trim().isNotEmpty
              ? _hostDisplayName.trim()
              : 'Host';
          _joinWelcomeText = 'kusoo dhawoow live-ka $hostName.';
        }
      });
      _logCameraUiState(
        cameraMuted: lk.hostCameraMuted.value,
        trackSid: lk.activeHostCameraTrack?.sid,
      );
      _logHostMutedUiState(lk.hostMicrophoneMuted.value);
    } catch (e) {
      lk.removeListener(_onLiveKitChanged);
      await lk.disconnect();
      lk.dispose();
      if (!mounted) return;
      setState(() {
        _liveKit = null;
        _joining = false;
        _status = 'Could not join: $e';
      });
    }
  }

  Future<void> _leave({required bool pop, bool endedByHost = false}) async {
    if (_leaving) return;
    _leaving = true;
    _videoDelayReady = false;

    final user = FirebaseAuth.instance.currentUser;
    final lk = _liveKit;
    _liveKit = null;
    if (lk != null) {
      lk.removeListener(_onLiveKitChanged);
      await lk.disconnect();
      lk.dispose();
    }
    if (user != null) {
      try {
        await LiveSessionService.leaveAsViewer(
          sessionId: _session.id,
          viewerId: user.uid,
        );
      } catch (_) {}
    }

    if (pop && mounted) {
      final navigator = Navigator.of(context);
      if (navigator.canPop()) {
        navigator.pop(endedByHost);
      }
    }
  }

  bool get _isReconnecting {
    return _liveKit?.connectionState.name == 'reconnecting';
  }

  bool get _isConnectedWorking {
    final lk = _liveKit;
    if (lk == null || _joining) return false;
    if (!lk.isConnected) return false;
    if (_isReconnecting) return false;
    if (lk.moderatedAudioError.value != null) return false;
    if (!lk.moderatedAudioAvailable.value) return false;
    if (_hostCameraMuted || lk.hostCameraMuted.value) return true;
    return _hasRemoteVideo;
  }

  String get _hostDisplayName {
    final fromProfile = _hostProfile?.displayName.trim() ?? '';
    if (fromProfile.isNotEmpty) return fromProfile;
    final fromSession = _session.hostName.trim();
    if (fromSession.isNotEmpty) return fromSession;
    return 'Host';
  }

  String get _selfChatName {
    final profile = _selfProfile;
    if (profile != null) {
      final username = profile.username.trim();
      if (username.isNotEmpty) return username;
      final display = profile.displayName.trim();
      if (display.isNotEmpty) return display;
    }
    return FirebaseAuth.instance.currentUser?.displayName?.trim().isNotEmpty ==
            true
        ? FirebaseAuth.instance.currentUser!.displayName!.trim()
        : 'Viewer';
  }

  String? get _selfChatAvatar {
    final url = _selfProfile?.profileImageUrl.trim() ?? '';
    return url.isNotEmpty ? url : null;
  }

  Widget _buildHostVideo({
    required VideoTrack track,
    required Duration delay,
    required bool useDelayed,
  }) {
    final key = ValueKey<String>('host-cam-${track.sid}');
    if (!useDelayed) {
      return VideoTrackRenderer(
        track,
        key: key,
        fit: VideoViewFit.cover,
      );
    }
    return DelayedRemoteVideo(
      key: key,
      track: track,
      delay: delay,
      fit: VideoViewFit.cover,
      targetFps: 15,
      onBufferReadyChanged: (ready) {
        if (!mounted || _leaving) return;
        if (_videoDelayReady == ready) return;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted || _leaving) return;
          if (_videoDelayReady == ready) return;
          setState(() => _videoDelayReady = ready);
        });
      },
    );
  }

  Widget _cameraOffPlaceholder() {
    final avatar = profileImageProvider(
      profileImageUrl: _hostProfile?.profileImageUrl,
      profileImageBase64: _hostProfile?.profileImageBase64,
    );
    return LiveCameraOffPlaceholder(
      message: 'Camera is off',
      avatarImage: avatar,
      initials: userInitials(_hostDisplayName),
    );
  }

  /// Stable video / camera-off layer — not rebuilt by captions / mute chrome.
  Widget _buildStableVideoLayer() {
    final lk = _liveKit;
    if (lk == null) {
      return _connectingPlaceholder();
    }

    return ValueListenableBuilder<bool>(
      valueListenable: lk.hostCameraMuted,
      builder: (context, cameraMuted, _) {
        return ValueListenableBuilder<bool>(
          valueListenable: lk.hostCameraAvailable,
          builder: (context, cameraAvailable, _) {
            final track = (!cameraMuted && cameraAvailable)
                ? lk.activeHostCameraTrack
                : null;

            return ValueListenableBuilder<bool>(
              valueListenable: lk.moderatedAudioAvailable,
              builder: (context, audioReady, _) {
                return ValueListenableBuilder<int>(
                  valueListenable: lk.moderatedAudioDelayMs,
                  builder: (context, delayMs, _) {
                    final hasRemoteVideo = track != null;
                    final useDelayed = supportsDelayedViewerVideo &&
                        audioReady &&
                        delayMs > 0 &&
                        hasRemoteVideo;

                    final bool? prevDelayed = _lastLoggedDelayed;
                    final int? prevMs = _lastLoggedDelayMs;
                    if (useDelayed) {
                      if (prevDelayed != true || prevMs != delayMs) {
                        WidgetsBinding.instance.addPostFrameCallback((_) {
                          if (!mounted) return;
                          _lastLoggedDelayed = true;
                          _lastLoggedDelayMs = delayMs;
                        });
                      }
                    } else if (prevDelayed != false) {
                      WidgetsBinding.instance.addPostFrameCallback((_) {
                        if (!mounted) return;
                        _lastLoggedDelayed = false;
                      });
                    }

                    if (!useDelayed && _videoDelayReady) {
                      WidgetsBinding.instance.addPostFrameCallback((_) {
                        if (mounted && _videoDelayReady) {
                          setState(() => _videoDelayReady = false);
                        }
                      });
                    }

                    WidgetsBinding.instance.addPostFrameCallback((_) {
                      if (!mounted || _leaving) return;
                      _logCameraUiState(
                        cameraMuted: cameraMuted,
                        trackSid: track?.sid,
                      );
                    });

                    if (cameraMuted) {
                      return _StableViewerMedia(
                        key: _stableVideoKey,
                        child: _cameraOffPlaceholder(),
                      );
                    }

                    if (track == null) {
                      return _StableViewerMedia(
                        key: _stableVideoKey,
                        child: _connectingPlaceholder(),
                      );
                    }

                    return _StableViewerMedia(
                      key: _stableVideoKey,
                      child: _buildHostVideo(
                        track: track,
                        delay: Duration(milliseconds: delayMs),
                        useDelayed: useDelayed,
                      ),
                    );
                  },
                );
              },
            );
          },
        );
      },
    );
  }

  Widget _connectingPlaceholder() {
    final message = _fatalStatusMessage() ?? 'Connecting…';
    return ColoredBox(
      color: const Color(0xFF0B1220),
      child: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (_joining ||
                (_liveKit != null &&
                    !_hostCameraMuted &&
                    !_hasRemoteVideo &&
                    !_status.startsWith('Could not join') &&
                    !_status.startsWith('Sign in')))
              const Padding(
                padding: EdgeInsets.only(bottom: 16),
                child: CircularProgressIndicator(color: Colors.white),
              ),
            Padding(
              padding: const EdgeInsets.all(24),
              child: Text(
                message,
                textAlign: TextAlign.center,
                style: const TextStyle(color: Colors.white70),
              ),
            ),
          ],
        ),
      ),
    );
  }

  String? _fatalStatusMessage() {
    if (_status.startsWith('Could not join') ||
        _status.startsWith('Sign in')) {
      return _status;
    }
    return null;
  }

  String? _compactStatusMessage(LiveKitService lk) {
    if (_fatalStatusMessage() != null) return _fatalStatusMessage();
    if (_joining) return 'Connecting…';
    if (_isReconnecting) return 'Reconnecting…';
    if (_isConnectedWorking) return null;
    final error = lk.moderatedAudioError.value;
    if (error != null && error.isNotEmpty) {
      return 'Safe audio unavailable';
    }
    if (!lk.moderatedAudioAvailable.value &&
        (_hasRemoteVideo || _hostCameraMuted || lk.isConnected)) {
      return 'Preparing safe audio…';
    }
    if (!_hasRemoteVideo && !_hostCameraMuted && lk.isConnected) {
      return 'Connecting…';
    }
    return null;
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
      viewerCount: _session.viewerCount,
      onClose: _joining ? null : () => unawaited(_leave(pop: true)),
      // Mobile: stacked below header; wide: same row — never forced into info Row.
      trailingActions: _buildLeaveIconButton(),
    );
  }

  /// Single circular exit — same size language as host round controls.
  Widget _buildLeaveIconButton() {
    final enabled = !_joining;
    return Tooltip(
      message: 'Leave Live',
      child: Material(
        color: Colors.black.withValues(alpha: 0.45),
        shape: const CircleBorder(),
        clipBehavior: Clip.antiAlias,
        elevation: 0,
        child: InkWell(
          customBorder: const CircleBorder(),
          onTap: enabled ? () => unawaited(_leave(pop: true)) : null,
          child: SizedBox(
            width: 48,
            height: 48,
            child: Icon(
              Icons.logout_rounded,
              color: Colors.white.withValues(alpha: enabled ? 1 : 0.45),
              size: 21,
            ),
          ),
        ),
      ),
    );
  }

  /// Caption + chat only. Keyboard lifts this strip; video/header/Leave stay put.
  Widget _buildLowerStageChrome(LiveKitService? lk) {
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
            enabled: !_joining && !_leaving && lk != null && lk.isConnected,
            senderUid: FirebaseAuth.instance.currentUser?.uid ?? '',
            senderName: _selfChatName,
            senderAvatar: _selfChatAvatar,
            hostId: _session.hostId,
            systemWelcomeText: _joinWelcomeText,
            keyboardInset: keyboard,
          ),
        ],
      ),
    );
  }

  Widget _buildLiveStage() {
    final lk = _liveKit;

    return Stack(
      fit: StackFit.expand,
      children: [
        _buildStableVideoLayer(),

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

        if (lk != null)
          ValueListenableBuilder<bool>(
            valueListenable: lk.hostMicrophoneMuted,
            builder: (context, micMuted, _) {
              if (!micMuted) return const SizedBox.shrink();
              return const Align(
                alignment: Alignment(0, -0.28),
                child: _HostMutedChip(),
              );
            },
          ),

        if (lk != null && !_joining)
          ValueListenableBuilder<bool>(
            valueListenable: lk.moderatedAudioAvailable,
            builder: (context, _, __) {
              return ValueListenableBuilder<String?>(
                valueListenable: lk.moderatedAudioError,
                builder: (context, __, ___) {
                  final message = _compactStatusMessage(lk);
                  if (message == null) return const SizedBox.shrink();
                  final micMuted = lk.hostMicrophoneMuted.value;
                  return Align(
                    alignment: micMuted
                        ? const Alignment(0, -0.12)
                        : Alignment.topCenter,
                    child: Padding(
                      padding:
                          EdgeInsets.fromLTRB(12, micMuted ? 0 : 56, 12, 0),
                      child: _StatusChip(message: message),
                    ),
                  );
                },
              );
            },
          ),

        Positioned(
          left: 0,
          right: 0,
          bottom: 0,
          child: _buildLowerStageChrome(lk),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final stage = SafeArea(
      child: _buildLiveStage(),
    );

    return PopScope(
      canPop: !_joining,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) {
          unawaited(_leave(pop: false));
        }
      },
      child: Scaffold(
        backgroundColor: Colors.black,
        // Keep video/header/Leave fixed; only the bottom chrome uses viewInsets.
        resizeToAvoidBottomInset: false,
        body: kIsWeb
            ? Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 480),
                  child: stage,
                ),
              )
            : stage,
      ),
    );
  }
}

/// Isolates media subtree so chrome rebuilds do not recreate the renderer.
class _StableViewerMedia extends StatelessWidget {
  final Widget child;

  const _StableViewerMedia({super.key, required this.child});

  @override
  Widget build(BuildContext context) => child;
}

class _HostMutedChip extends StatelessWidget {
  const _HostMutedChip();

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: BoxDecoration(
        color: Colors.black.withValues(alpha: 0.62),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: Colors.white.withValues(alpha: 0.14)),
      ),
      child: const Padding(
        padding: EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.mic_off, color: Colors.white, size: 16),
            SizedBox(width: 6),
            Text(
              'Host is muted',
              style: TextStyle(
                color: Colors.white,
                fontSize: 13,
                fontWeight: FontWeight.w600,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _StatusChip extends StatelessWidget {
  final String message;

  const _StatusChip({required this.message});

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: const BoxDecoration(
        color: Color(0xCC111827),
        borderRadius: BorderRadius.all(Radius.circular(8)),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        child: Text(
          message,
          textAlign: TextAlign.center,
          style: const TextStyle(color: Colors.white70, fontSize: 13),
        ),
      ),
    );
  }
}
