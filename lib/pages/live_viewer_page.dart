import 'dart:async';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:livekit_client/livekit_client.dart' hide ConnectionState;

import '../models/live_session_model.dart';
import '../services/live_kit_service.dart';
import '../services/live_session_service.dart';
import '../services/user_service.dart';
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
    setState(() {
      _status = lk.status;
      _hasRemoteVideo = lk.hasRemoteVideo;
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

      // Same room as host: live session document ID.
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

  Widget _buildRemoteVideoArea(List<VideoTrack> remoteTracks) {
    final Widget videoBody;
    if (remoteTracks.isEmpty) {
      videoBody = Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (_joining)
              const Padding(
                padding: EdgeInsets.only(bottom: 16),
                child: CircularProgressIndicator(
                  color: Colors.white,
                ),
              ),
            Padding(
              padding: const EdgeInsets.all(24),
              child: Text(
                _status,
                textAlign: TextAlign.center,
                style: const TextStyle(
                  color: Colors.white70,
                ),
              ),
            ),
          ],
        ),
      );
    } else if (remoteTracks.length == 1) {
      videoBody = Stack(
        fit: StackFit.expand,
        children: [
          VideoTrackRenderer(
            remoteTracks.first,
            fit: VideoViewFit.cover,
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
    } else {
      // Multiple remote publishers: keep the same chrome, show a 2-column grid.
      videoBody = GridView.builder(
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
            child: VideoTrackRenderer(
              remoteTracks[index],
              fit: VideoViewFit.cover,
            ),
          );
        },
      );
    }

    return Stack(
      fit: StackFit.expand,
      children: [
        videoBody,
        // Captions sit on the video only — never over Leave live.
        LiveCaptionLayer(
          captionListenable: _liveKit?.captionText,
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final remoteTracks = _liveKit?.remoteVideoTracks ?? const <VideoTrack>[];
    final connectionLabel = _liveKit == null
        ? _status
        : '$_status · ${_liveKit!.connectionState.name}';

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
          title: Text(_session.title),
          backgroundColor: const Color(0xFF0F172A),
          foregroundColor: Colors.white,
          leading: IconButton(
            icon: const Icon(Icons.close),
            onPressed: _joining ? null : () => unawaited(_leave(pop: true)),
          ),
        ),
        body: SafeArea(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
                child: Row(
                  children: [
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 5,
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
                          fontSize: 13,
                        ),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        '${_session.hostName} · ${_session.viewerCount} watching',
                        style: const TextStyle(color: Colors.white70),
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ],
                ),
              ),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: Text(
                  connectionLabel,
                  style: const TextStyle(color: Colors.white60, fontSize: 13),
                ),
              ),
              const SizedBox(height: 8),
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 12),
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
                padding: const EdgeInsets.all(16),
                child: OutlinedButton.icon(
                  onPressed:
                      _joining ? null : () => unawaited(_leave(pop: true)),
                  icon: const Icon(Icons.logout),
                  label: const Text('Leave live'),
                  style: OutlinedButton.styleFrom(
                    foregroundColor: Colors.white,
                    side: const BorderSide(color: Colors.white54),
                    minimumSize: const Size.fromHeight(48),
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
