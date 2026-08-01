import 'dart:async';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:livekit_client/livekit_client.dart' hide ConnectionState;

import '../config/live_stream_config.dart';
import '../models/live_session_model.dart';
import '../services/live_kit_service.dart';
import '../services/live_session_service.dart';
import '../services/user_service.dart';
import '../widgets/delayed_remote_video.dart';
import '../widgets/live_caption_overlay.dart';

/// Viewer screen: LiveKit subscribe-only (host video + audio).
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
  bool _videoDelayReady = false;
  bool? _lastLoggedDelayed;
  int? _lastLoggedDelayMs;
  StreamSubscription<LiveSessionModel?>? _sessionSub;
  LiveKitService? _liveKit;

  @override
  void initState() {
    super.initState();
    _session = widget.session;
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
      setState(() {
        _status = lk.status;
        _hasRemoteVideo = lk.hasRemoteVideo;
      });
    });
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
        _hasRemoteVideo = lk.hasRemoteVideo;
      });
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
    // livekit ConnectionState is hidden to avoid clashing with Flutter's enum.
    return _liveKit?.connectionState.name == 'reconnecting';
  }

  bool get _isConnectedWorking {
    final lk = _liveKit;
    if (lk == null || _joining) return false;
    if (!lk.isConnected) return false;
    if (_isReconnecting) return false;
    if (lk.moderatedAudioError.value != null) return false;
    return lk.moderatedAudioAvailable.value && _hasRemoteVideo;
  }

  Widget _buildHostVideo({
    required VideoTrack track,
    required Duration delay,
    required bool useDelayed,
  }) {
    if (!useDelayed) {
      return VideoTrackRenderer(track, fit: VideoViewFit.cover);
    }
    return DelayedRemoteVideo(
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

  Widget _buildVideoBody({
    required List<VideoTrack> remoteTracks,
    required Duration delay,
    required bool useDelayed,
  }) {
    if (remoteTracks.isEmpty) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (_joining)
              const Padding(
                padding: EdgeInsets.only(bottom: 16),
                child: CircularProgressIndicator(color: Colors.white),
              ),
            Padding(
              padding: const EdgeInsets.all(24),
              child: Text(
                _statusOverlayMessage() ?? 'Connecting…',
                textAlign: TextAlign.center,
                style: const TextStyle(color: Colors.white70),
              ),
            ),
          ],
        ),
      );
    }

    if (remoteTracks.length == 1) {
      return Stack(
        fit: StackFit.expand,
        children: [
          _buildHostVideo(
            track: remoteTracks.first,
            delay: delay,
            useDelayed: useDelayed,
          ),
          if (!_hasRemoteVideo)
            const ColoredBox(
              color: Color(0xCC111827),
              child: Center(
                child: Text(
                  'Connecting…',
                  style: TextStyle(color: Colors.white70),
                ),
              ),
            ),
        ],
      );
    }

    return GridView.builder(
      padding: EdgeInsets.zero,
      gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
        crossAxisCount: 2,
        crossAxisSpacing: 4,
        mainAxisSpacing: 4,
      ),
      itemCount: remoteTracks.length,
      itemBuilder: (context, index) {
        return ClipRRect(
          borderRadius: BorderRadius.circular(8),
          child: index == 0
              ? _buildHostVideo(
                  track: remoteTracks[index],
                  delay: delay,
                  useDelayed: useDelayed,
                )
              : VideoTrackRenderer(
                  remoteTracks[index],
                  fit: VideoViewFit.cover,
                ),
        );
      },
    );
  }

  String? _statusOverlayMessage() {
    final lk = _liveKit;
    if (_status.startsWith('Could not join') ||
        _status.startsWith('Sign in')) {
      return _status;
    }
    if (_joining || lk == null) return 'Connecting…';
    if (_isReconnecting) return 'Reconnecting…';
    final error = lk.moderatedAudioError.value;
    if (error != null && error.isNotEmpty) {
      return 'Moderated audio unavailable';
    }
    if (!lk.moderatedAudioAvailable.value &&
        (remoteTracksPresent || _hasRemoteVideo)) {
      return 'Preparing moderated audio…';
    }
    if (!_hasRemoteVideo && lk.isConnected) {
      return 'Connecting…';
    }
    // Connected and working — no overlay.
    return null;
  }

  bool get remoteTracksPresent =>
      (_liveKit?.remoteVideoTracks.isNotEmpty ?? false);

  Widget _statusBanner(String message) {
    return Align(
      alignment: Alignment.topCenter,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 12, 12, 0),
        child: DecoratedBox(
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
        ),
      ),
    );
  }

  Widget _buildRemoteVideoArea(List<VideoTrack> remoteTracks) {
    final lk = _liveKit;

    return Stack(
      fit: StackFit.expand,
      children: [
        if (lk != null)
          ValueListenableBuilder<bool>(
            valueListenable: lk.moderatedAudioAvailable,
            builder: (context, audioReady, _) {
              return ValueListenableBuilder<int>(
                valueListenable: lk.moderatedAudioDelayMs,
                builder: (context, delayMs, _) {
                  final hasRemoteVideo = remoteTracks.isNotEmpty;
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

                  return _buildVideoBody(
                    remoteTracks: remoteTracks,
                    delay: Duration(milliseconds: delayMs),
                    useDelayed: useDelayed,
                  );
                },
              );
            },
          )
        else
          _buildVideoBody(
            remoteTracks: remoteTracks,
            delay: const Duration(milliseconds: kDefaultModeratedAudioDelayMs),
            useDelayed: false,
          ),
        LiveCaptionLayer(
          captionListenable: lk?.captionText,
        ),
        if (lk != null && !_joining)
          ValueListenableBuilder<bool>(
            valueListenable: lk.moderatedAudioAvailable,
            builder: (context, audioReady, _) {
              return ValueListenableBuilder<String?>(
                valueListenable: lk.moderatedAudioError,
                builder: (context, error, _) {
                  // No technical delay labels. Compact status only when needed.
                  if (_isConnectedWorking) {
                    return const SizedBox.shrink();
                  }
                  if (_isReconnecting) {
                    return _statusBanner('Reconnecting…');
                  }
                  if (error != null && error.isNotEmpty) {
                    return _statusBanner('Moderated audio unavailable');
                  }
                  if (!audioReady && remoteTracks.isNotEmpty) {
                    return _statusBanner('Preparing moderated audio…');
                  }
                  if (remoteTracks.isEmpty) {
                    return _statusBanner('Connecting…');
                  }
                  return const SizedBox.shrink();
                },
              );
            },
          ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final remoteTracks = _liveKit?.remoteVideoTracks ?? const <VideoTrack>[];
    final viewerCount = _session.viewerCount;

    return PopScope(
      canPop: !_joining,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) {
          unawaited(_leave(pop: false));
        }
      },
      child: Scaffold(
        backgroundColor: Colors.black,
        appBar: AppBar(
          backgroundColor: const Color(0xFF0F172A),
          foregroundColor: Colors.white,
          elevation: 0,
          leading: IconButton(
            icon: const Icon(Icons.close),
            tooltip: 'Leave',
            onPressed: _joining ? null : () => unawaited(_leave(pop: true)),
          ),
          title: Text(
            _session.hostName,
            style: const TextStyle(
              fontWeight: FontWeight.w700,
              fontSize: 18,
            ),
            overflow: TextOverflow.ellipsis,
          ),
          actions: [
            Padding(
              padding: const EdgeInsets.only(right: 12),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 3,
                    ),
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
                  const SizedBox(width: 8),
                  Icon(
                    Icons.visibility_outlined,
                    size: 16,
                    color: Colors.white.withValues(alpha: 0.75),
                  ),
                  const SizedBox(width: 4),
                  Text(
                    '$viewerCount',
                    style: TextStyle(
                      color: Colors.white.withValues(alpha: 0.85),
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
        body: SafeArea(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(16),
                    child: ColoredBox(
                      color: const Color(0xFF111827),
                      child: _buildRemoteVideoArea(remoteTracks),
                    ),
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 14),
                child: SizedBox(
                  height: 42,
                  child: OutlinedButton.icon(
                    onPressed:
                        _joining ? null : () => unawaited(_leave(pop: true)),
                    icon: const Icon(Icons.logout, size: 18),
                    label: const Text('Leave live'),
                    style: OutlinedButton.styleFrom(
                      foregroundColor: Colors.white,
                      side: const BorderSide(color: Colors.white38),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(10),
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
