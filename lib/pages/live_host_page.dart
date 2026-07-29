import 'dart:async';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart';
import 'package:permission_handler/permission_handler.dart';

import '../models/live_session_model.dart';
import '../services/live_session_service.dart';
import '../services/live_webrtc_service.dart';

/// Host screen: local camera preview + WebRTC publish (Phase 2).
class LiveHostPage extends StatefulWidget {
  final LiveSessionModel session;

  const LiveHostPage({super.key, required this.session});

  @override
  State<LiveHostPage> createState() => _LiveHostPageState();
}

class _LiveHostPageState extends State<LiveHostPage> {
  static const _primaryPurple = Color(0xFF5548F5);

  late LiveSessionModel _session;
  bool _busy = false;
  bool _starting = true;
  bool _closing = false;
  String _status = 'Starting camera…';
  Timer? _heartbeatTimer;
  StreamSubscription<LiveSessionModel?>? _sessionSub;
  LiveWebRtcService? _webrtc;

  @override
  void initState() {
    super.initState();
    _session = widget.session;
    _startHeartbeat();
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

  Future<void> _closeBecauseEnded() async {
    if (_closing || !mounted) return;
    _closing = true;
    await _teardownWebRtc();
    if (!mounted) return;
    final navigator = Navigator.of(context);
    if (navigator.canPop()) navigator.pop();
  }

  @override
  void dispose() {
    _heartbeatTimer?.cancel();
    unawaited(_sessionSub?.cancel());
    unawaited(_teardownWebRtc());
    super.dispose();
  }

  Future<void> _teardownWebRtc() async {
    final rtc = _webrtc;
    _webrtc = null;
    if (rtc != null) {
      await rtc.dispose();
    }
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
    return cam.isGranted && mic.isGranted;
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
    if (!mounted) return;
    if (!granted) {
      setState(() {
        _starting = false;
        _status = 'Camera and microphone permission are required to go live.';
      });
      return;
    }

    final rtc = LiveWebRtcService(
      sessionId: _session.id,
      localUid: user.uid,
      isHost: true,
    );
    rtc.onStatus = (msg) {
      if (!mounted) return;
      setState(() => _status = msg);
    };
    rtc.onError = (err) {
      debugPrint('Host WebRTC error: $err');
      if (!mounted) return;
      setState(() => _status = 'WebRTC error: $err');
    };

    try {
      await rtc.initialize();
      await rtc.startHost();
      if (!mounted) {
        await rtc.dispose();
        return;
      }
      setState(() {
        _webrtc = rtc;
        _starting = false;
        _status = 'You are live — waiting for a viewer…';
      });
    } catch (e) {
      await rtc.dispose();
      if (!mounted) return;
      setState(() {
        _starting = false;
        _status = 'Could not start camera: $e';
      });
    }
  }

  Future<void> _endLive() async {
    final user = FirebaseAuth.instance.currentUser;
    if (user == null || _busy) return;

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
      await _teardownWebRtc();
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

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final renderer = _webrtc?.localRenderer;

    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        title: const Text('You are live'),
        backgroundColor: const Color(0xFF0F172A),
        foregroundColor: Colors.white,
      ),
      body: SafeArea(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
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
                      Text(
                        '${_session.viewerCount} watching',
                        style: const TextStyle(color: Colors.white70),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Text(
                    _session.title,
                    style: const TextStyle(
                      color: Colors.white,
                      fontWeight: FontWeight.w700,
                      fontSize: 20,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    _status,
                    style: TextStyle(
                      color: colorScheme.primary.withValues(alpha: 0.95),
                      fontSize: 13,
                    ),
                  ),
                ],
              ),
            ),
            Expanded(
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 12),
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(16),
                  child: ColoredBox(
                    color: const Color(0xFF111827),
                    child: _starting || renderer == null
                        ? Center(
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                if (_starting)
                                  const CircularProgressIndicator(
                                    color: Colors.white,
                                  ),
                                if (_starting) const SizedBox(height: 16),
                                Padding(
                                  padding: const EdgeInsets.all(24),
                                  child: Text(
                                    _status,
                                    textAlign: TextAlign.center,
                                    style: const TextStyle(color: Colors.white70),
                                  ),
                                ),
                              ],
                            ),
                          )
                        : RTCVideoView(
                            renderer,
                            objectFit:
                                RTCVideoViewObjectFit.RTCVideoViewObjectFitCover,
                            mirror: true,
                          ),
                  ),
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 12),
              child: Column(
                children: [
                  ElevatedButton.icon(
                    onPressed: _busy ? null : _endLive,
                    icon: const Icon(Icons.stop_circle_outlined),
                    label: const Text('End Live'),
                    style: ElevatedButton.styleFrom(
                      backgroundColor: const Color(0xFFDC2626),
                      foregroundColor: Colors.white,
                      minimumSize: const Size.fromHeight(48),
                    ),
                  ),
                  TextButton(
                    onPressed: _busy
                        ? null
                        : () async {
                            await _teardownWebRtc();
                            if (!context.mounted) return;
                            Navigator.pop(context);
                          },
                    child: const Text(
                      'Back to lobby',
                      style: TextStyle(color: _primaryPurple),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
