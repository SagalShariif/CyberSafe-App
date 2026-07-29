import 'dart:async';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart';

import '../models/live_session_model.dart';
import '../services/live_session_service.dart';
import '../services/live_webrtc_service.dart';
import '../services/user_service.dart';

/// Viewer screen: remote WebRTC video/audio from the host (Phase 2).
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
  bool _hasRemoteVideo = false;
  StreamSubscription<LiveSessionModel?>? _sessionSub;
  LiveWebRtcService? _webrtc;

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
    final rtc = _webrtc;
    _webrtc = null;
    final user = FirebaseAuth.instance.currentUser;
    final sessionId = _session.id;
    unawaited(() async {
      if (rtc != null) await rtc.dispose();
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

  Future<void> _join() async {
    final user = FirebaseAuth.instance.currentUser;
    if (user == null) {
      setState(() => _status = 'Sign in to watch.');
      return;
    }

    try {
      setState(() => _status = 'Connecting…');
      final name = await UserService.getDisplayName(user.uid);
      await LiveSessionService.joinAsViewer(
        sessionId: _session.id,
        viewerId: user.uid,
        displayName: name,
      );

      final rtc = LiveWebRtcService(
        sessionId: _session.id,
        localUid: user.uid,
        isHost: false,
      );
      rtc.onStatus = (msg) {
        if (!mounted) return;
        setState(() {
          _status = msg;
          _hasRemoteVideo = rtc.hasRemoteVideo;
        });
      };
      rtc.onRemoteVideo = () {
        if (!mounted) return;
        setState(() {
          _hasRemoteVideo = true;
          _status = 'Connected to host';
        });
      };
      rtc.onError = (err) {
        debugPrint('Viewer WebRTC error: $err');
        if (!mounted) return;
        setState(() => _status = 'WebRTC error: $err');
      };

      await rtc.initialize();
      // Put the initialized remoteRenderer into the tree before signaling.
      if (!mounted) {
        await rtc.dispose();
        return;
      }
      setState(() {
        _webrtc = rtc;
        _status = 'Connecting…';
        _hasRemoteVideo = false;
      });

      await rtc.startViewer();
      if (!mounted) {
        await rtc.dispose();
        await LiveSessionService.leaveAsViewer(
          sessionId: _session.id,
          viewerId: user.uid,
        );
        return;
      }
      if (!_hasRemoteVideo) {
        setState(() => _status = 'Connecting…');
      }
    } catch (e) {
      if (!mounted) return;
      setState(() => _status = 'Could not join: $e');
    }
  }

  Future<void> _leave({required bool pop, bool endedByHost = false}) async {
    if (_leaving) return;
    _leaving = true;

    final user = FirebaseAuth.instance.currentUser;
    final rtc = _webrtc;
    _webrtc = null;
    if (rtc != null) {
      await rtc.dispose();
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

  @override
  Widget build(BuildContext context) {
    // Must be the same renderer instance initialized in LiveWebRtcService.
    final remoteRenderer = _webrtc?.remoteRenderer;

    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        title: Text(_session.title),
        backgroundColor: const Color(0xFF0F172A),
        foregroundColor: Colors.white,
        leading: IconButton(
          icon: const Icon(Icons.close),
          onPressed: () => unawaited(_leave(pop: true)),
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
                _status,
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
                    child: remoteRenderer == null
                        ? Center(
                            child: Padding(
                              padding: const EdgeInsets.all(24),
                              child: Text(
                                _status,
                                textAlign: TextAlign.center,
                                style: const TextStyle(color: Colors.white70),
                              ),
                            ),
                          )
                        : Stack(
                            fit: StackFit.expand,
                            children: [
                              RTCVideoView(
                                remoteRenderer,
                                objectFit: RTCVideoViewObjectFit
                                    .RTCVideoViewObjectFitCover,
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
                          ),
                  ),
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.all(16),
              child: OutlinedButton.icon(
                onPressed: () => unawaited(_leave(pop: true)),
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
    );
  }
}
