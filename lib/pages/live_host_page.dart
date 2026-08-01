import 'dart:async';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:livekit_client/livekit_client.dart' hide ConnectionState;
import 'package:permission_handler/permission_handler.dart';

import '../models/live_session_model.dart';
import '../services/live_kit_service.dart';
import '../services/live_session_service.dart';
import '../services/user_service.dart';
import '../widgets/live_caption_overlay.dart';

/// Host screen: LiveKit publish (camera + mic) with local preview.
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
  String _status = 'Starting…';
  Timer? _heartbeatTimer;
  StreamSubscription<LiveSessionModel?>? _sessionSub;
  LiveKitService? _liveKit;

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
    setState(() => _status = lk.status);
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
      });
    } catch (e) {
      await lk.disconnect();
      lk.removeListener(_onLiveKitChanged);
      lk.dispose();
      if (!mounted) return;
      setState(() {
        _liveKit = null;
        _starting = false;
        _status = 'Could not go live: $e';
      });
    }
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

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final localTrack = _liveKit?.localVideoTrack;
    final connectedViewers = _liveKit?.isConnected == true
        ? _liveKit!.connectedViewerCount
        : _session.viewerCount;
    final connectionLabel = _liveKit == null
        ? _status
        : '$_status · ${_liveKit!.connectionState.name}';

    return PopScope(
      canPop: !_starting && !_busy,
      onPopInvokedWithResult: (didPop, _) async {
        if (didPop) {
          await _teardownLiveKit();
        }
      },
      child: Scaffold(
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
                          '$connectedViewers watching',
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
                      connectionLabel,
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
                      child: Stack(
                        fit: StackFit.expand,
                        children: [
                          if (_starting || localTrack == null)
                            Center(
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
                                      style: const TextStyle(
                                        color: Colors.white70,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            )
                          else
                            VideoTrackRenderer(
                              localTrack,
                              fit: VideoViewFit.cover,
                              mirrorMode: VideoViewMirrorMode.mirror,
                            ),
                          // Captions sit on the video only — never over End Live.
                          LiveCaptionLayer(
                            captionListenable: _liveKit?.captionText,
                          ),
                        ],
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
                      onPressed: (_busy || _starting) ? null : _endLive,
                      icon: const Icon(Icons.stop_circle_outlined),
                      label: const Text('End Live'),
                      style: ElevatedButton.styleFrom(
                        backgroundColor: const Color(0xFFDC2626),
                        foregroundColor: Colors.white,
                        minimumSize: const Size.fromHeight(48),
                      ),
                    ),
                    TextButton(
                      onPressed: (_busy || _starting)
                          ? null
                          : () async {
                              await _teardownLiveKit();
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
      ),
    );
  }
}
