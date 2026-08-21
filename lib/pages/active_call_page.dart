import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:livekit_client/livekit_client.dart' hide ConnectionState;
import 'package:permission_handler/permission_handler.dart';

import '../models/call_model.dart';
import '../services/call_livekit_service.dart';
import '../services/call_service.dart';
import '../services/call_timing.dart';
import '../services/user_service.dart';
import '../widgets/call_shell_widgets.dart';

/// Active call page — Stage 1 signaling + Stage 2 LiveKit media.
class ActiveCallPage extends StatefulWidget {
  final String callId;

  const ActiveCallPage({super.key, required this.callId});

  @override
  State<ActiveCallPage> createState() => _ActiveCallPageState();
}

class _ActiveCallPageState extends State<ActiveCallPage> {
  StreamSubscription<DocumentSnapshot<Map<String, dynamic>>>? _sub;
  Timer? _ticker;
  CallModel? _call;
  CallLiveKitService? _media;
  bool _busy = false;
  bool _leaving = false;
  bool _endingCall = false;
  bool _remoteEndHandled = false;
  bool _mediaStarted = false;
  bool _mediaConnecting = false;
  bool _cleanupStarted = false;
  bool _showCallEnded = false;
  String? _mediaError;
  Duration _elapsed = Duration.zero;

  @override
  void initState() {
    super.initState();
    _sub = CallService.callStream(widget.callId).listen(_onCallSnap);
    _ticker = Timer.periodic(const Duration(seconds: 1), (_) {
      _refreshElapsed();
    });
  }

  @override
  void dispose() {
    _sub?.cancel();
    _ticker?.cancel();
    // Only ActiveCallPage owns CallLiveKitService — tear down with an explicit reason.
    unawaited(_cleanupMediaOnce(reason: 'widget_disposed'));
    super.dispose();
  }

  Future<void> _cleanupMediaOnce({required String reason}) async {
    if (_cleanupStarted) {
      debugPrint(
        'ActiveCallPage cleanup skipped — already started '
        '(requested reason=$reason callId=${widget.callId})',
      );
      return;
    }
    _cleanupStarted = true;
    final media = _media;
    _media = null;
    debugPrint(
      'ActiveCallPage CLEANUP START reason=$reason callId=${widget.callId} '
      'hadMedia=${media != null}',
    );
    debugPrint(StackTrace.current.toString());
    if (media == null) {
      CallTiming.clear(widget.callId);
      return;
    }
    media.removeListener(_onMediaChanged);
    // Single teardown path: disconnect() runs Room cleanup once;
    // dispose() only marks the ChangeNotifier dead (skips second Room dispose).
    try {
      await media.disconnect(reason: reason);
    } catch (_) {}
    media.dispose();
    debugPrint('CALL CLEANUP COMPLETE reason=$reason callId=${widget.callId}');
    CallTiming.clear(widget.callId);
  }

  void _onMediaChanged() {
    if (!mounted || _cleanupStarted || _leaving) return;
    setState(() {});
  }

  void _onCallSnap(DocumentSnapshot<Map<String, dynamic>> snap) {
    if (!snap.exists) {
      unawaited(
        _handleRemoteCallEnded(reason: 'call_status_ended'),
      );
      return;
    }
    final call = CallModel.fromFirestore(snap);
    if (!mounted) return;
    setState(() => _call = call);
    _refreshElapsed();

    if (call.isTerminal) {
      final reason = call.status == CallModel.statusDeclined
          ? 'remote_declined'
          : 'call_status_ended';
      unawaited(_handleRemoteCallEnded(reason: reason));
      return;
    }

    if (call.isAccepted) {
      unawaited(_ensureMedia(call));
    }
  }

  /// Peer (or self via stream) observed terminal status — show Call ended, then leave.
  Future<void> _handleRemoteCallEnded({required String reason}) async {
    if (_remoteEndHandled || _leaving || _cleanupStarted) return;
    // Local End Call already owns teardown — stream echo must not navigate twice.
    if (_endingCall) {
      debugPrint(
        'REMOTE CALL STATUS ENDED RECEIVED (ignored — local end in progress) '
        'callId=${widget.callId} reason=$reason',
      );
      return;
    }
    _remoteEndHandled = true;
    debugPrint(
      'REMOTE CALL STATUS ENDED RECEIVED callId=${widget.callId} reason=$reason',
    );
    if (mounted) {
      setState(() => _showCallEnded = true);
    }
    await Future<void>.delayed(const Duration(milliseconds: 500));
    debugPrint('ACTIVE CALL AUTO CLOSE callId=${widget.callId} reason=$reason');
    await _teardownAndPop(reason: reason);
  }

  Future<void> _ensureMedia(CallModel call) async {
    if (_mediaStarted || _mediaConnecting || _leaving || !mounted) return;
    _mediaStarted = true;
    _mediaConnecting = true;
    setState(() {
      _mediaError = null;
    });

    final user = FirebaseAuth.instance.currentUser;
    if (user == null) {
      setState(() {
        _mediaConnecting = false;
        _mediaError = 'You must be signed in to join the call.';
      });
      return;
    }

    final isVideo = call.isVideo;
    final micOk = await _requestMicrophone();
    if (!mounted) return;
    if (!micOk) {
      setState(() {
        _mediaConnecting = false;
        _mediaError =
            'Microphone permission is required for calls. Enable it in settings.';
      });
      return;
    }

    var enableCamera = isVideo;
    if (isVideo) {
      final camOk = await _requestCamera();
      if (!mounted) return;
      if (!camOk) {
        enableCamera = false;
        setState(() {
          _mediaError =
              'Camera permission denied. Continuing with audio only.';
        });
      }
    }

    // ActiveCallPage is the sole owner of CallLiveKitService for this call.
    final media = CallLiveKitService();
    media.addListener(_onMediaChanged);
    _media = media;
    debugPrint(
      'ActiveCallPage media owner created callId=${widget.callId} '
      'serviceHash=${media.hashCode}',
    );

    try {
      final displayName = await UserService.getDisplayName(user.uid);
      if (!mounted || _leaving) {
        // Page left before connect — do not leave an orphan service.
        _media = media;
        await _cleanupMediaOnce(reason: 'widget_disposed');
        return;
      }

      // Stage 1 navigation callId is the sole source of truth — never invent
      // a new id and never send LiveKit roomName as call_id.
      final documentCallId = CallLiveKitService.normalizeCallDocumentId(
        widget.callId,
      );
      final roomName = CallLiveKitService.roomNameForCallId(documentCallId);

      debugPrint(
        'ActiveCallPage media.connect start callId=$documentCallId',
      );
      await media.connect(
        callId: documentCallId,
        roomName: roomName,
        participantIdentity: user.uid,
        participantName: displayName.isNotEmpty ? displayName : 'User',
        enableCamera: enableCamera,
      );
      CallTiming.mark(documentCallId, 'active_page_media_connect_returned');
      debugPrint(
        'ActiveCallPage media connect returned callId=$documentCallId '
        'connected=${media.isConnected} localReady=${media.isLocalMediaReady}',
      );
      if (!mounted || _leaving || _cleanupStarted) return;
      setState(() {
        _mediaConnecting = false;
        // Local join succeeded — never surface a stale timeout while connected.
        if (media.isConnected || media.isLocalMediaReady) {
          _mediaError = null;
        } else if (media.lastError != null && _mediaError == null) {
          _mediaError = media.lastError.toString().replaceFirst(
            'Bad state: ',
            '',
          );
        }
      });
    } catch (e, st) {
      debugPrint('ActiveCallPage media.connect failed: $e\n$st');
      if (!mounted || _leaving || _cleanupStarted) return;
      // If local Room is already up, ignore a late/false timeout error.
      if (media.isConnected || media.isLocalMediaReady) {
        debugPrint(
          'ActiveCallPage ignoring error after local media ready: $e',
        );
        setState(() {
          _mediaConnecting = false;
          _mediaError = null;
        });
        return;
      }
      setState(() {
        _mediaConnecting = false;
        _mediaError = e.toString().replaceFirst('Bad state: ', '').replaceFirst(
          'StateError: ',
          '',
        );
      });
    }
  }

  Future<bool> _requestMicrophone() async {
    if (kIsWeb) return true;
    final status = await Permission.microphone.request();
    return status.isGranted;
  }

  Future<bool> _requestCamera() async {
    if (kIsWeb) return true;
    final status = await Permission.camera.request();
    return status.isGranted;
  }

  void _refreshElapsed() {
    final answeredAt = _call?.answeredAt;
    if (answeredAt == null) {
      if (_elapsed != Duration.zero && mounted) {
        setState(() => _elapsed = Duration.zero);
      }
      return;
    }
    final next = DateTime.now().difference(answeredAt);
    if (!mounted) return;
    setState(() => _elapsed = next.isNegative ? Duration.zero : next);
  }

  Future<void> _teardownAndPop({required String reason}) async {
    if (_leaving) return;
    _leaving = true;
    _ticker?.cancel();
    _ticker = null;
    await _sub?.cancel();
    _sub = null;
    await _cleanupMediaOnce(reason: reason);
    if (!mounted) return;
    Navigator.of(context, rootNavigator: true).pop();
  }

  Future<void> _end() async {
    if (_endingCall || _busy || _leaving || _cleanupStarted) return;
    final uid = FirebaseAuth.instance.currentUser?.uid;
    if (uid == null) return;

    _endingCall = true;
    debugPrint('CALL END BUTTON TAPPED callId=${widget.callId}');
    setState(() {
      _busy = true;
      _showCallEnded = true;
    });

    try {
      debugPrint('CALL STATUS UPDATE START callId=${widget.callId}');
      await CallService.endCall(callId: widget.callId, userId: uid);
      debugPrint('CALL STATUS UPDATE COMPLETE callId=${widget.callId}');
      // Brief "Call ended" before leave — stream terminal must not double-pop.
      await Future<void>.delayed(const Duration(milliseconds: 400));
      await _teardownAndPop(reason: 'user_ended_call');
    } catch (e) {
      _endingCall = false;
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              e.toString().replaceFirst('Bad state: ', '').replaceFirst(
                'StateError: ',
                '',
              ),
            ),
          ),
        );
        setState(() {
          _busy = false;
          _showCallEnded = false;
        });
      }
    }
  }

  Future<void> _toggleMute() async {
    final media = _media;
    if (media == null || !media.isConnected) return;
    try {
      await media.setMicrophoneEnabled(!media.isMicrophoneEnabled);
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Could not toggle mute: $e')),
      );
    }
  }

  Future<void> _toggleCamera() async {
    final media = _media;
    if (media == null || !media.isConnected) return;
    try {
      await media.setCameraEnabled(!media.isCameraEnabled);
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            e.toString().replaceFirst('Bad state: ', ''),
          ),
        ),
      );
    }
  }

  Future<void> _toggleSpeaker() async {
    final media = _media;
    if (media == null || !media.isConnected) return;
    await media.setSpeakerOn(!media.isSpeakerOn);
  }

  Future<void> _switchCamera() async {
    final media = _media;
    if (media == null || !media.isConnected || !media.isCameraEnabled) return;
    try {
      await media.switchCamera();
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Could not switch camera: $e')),
      );
    }
  }

  String _formatElapsed(Duration d) {
    final total = d.inSeconds;
    final m = (total ~/ 60).toString().padLeft(2, '0');
    final s = (total % 60).toString().padLeft(2, '0');
    return '$m:$s';
  }

  @override
  Widget build(BuildContext context) {
    final call = _call;
    final uid = FirebaseAuth.instance.currentUser?.uid ?? '';
    final otherId = call?.otherUserId(uid) ?? '';
    final isVideo = call?.isVideo == true;
    final media = _media;

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) unawaited(_end());
      },
      child: Scaffold(
        backgroundColor: const Color(0xFF12141A),
        body: SafeArea(
          child: isVideo
              ? _buildVideoLayout(
                  otherId: otherId,
                  media: media,
                )
              : _buildVoiceLayout(
                  otherId: otherId,
                  media: media,
                ),
        ),
      ),
    );
  }

  Widget _buildVoiceLayout({
    required String otherId,
    required CallLiveKitService? media,
  }) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 28),
      child: Column(
        children: [
          Text(
            'Voice Call',
            style: TextStyle(
              color: Colors.white.withValues(alpha: 0.65),
              fontSize: 14,
              fontWeight: FontWeight.w600,
              letterSpacing: 0.4,
            ),
          ),
          const SizedBox(height: 8),
          Text(
            _formatElapsed(_elapsed),
            style: const TextStyle(
              color: Colors.white,
              fontSize: 18,
              fontFeatures: [FontFeature.tabularFigures()],
            ),
          ),
          const Spacer(flex: 2),
          CallPeerAvatar(userId: otherId),
          const SizedBox(height: 20),
          CallPeerName(userId: otherId),
          if (media?.isRemoteMicrophoneMuted == true) ...[
            const SizedBox(height: 12),
            _remoteMutedBadge(),
          ],
          const SizedBox(height: 10),
          _statusLine(media),
          if (_mediaError != null) ...[
            const SizedBox(height: 12),
            Text(
              _mediaError!,
              textAlign: TextAlign.center,
              style: const TextStyle(color: Color(0xFFFFB4A8), fontSize: 13),
            ),
          ],
          const Spacer(flex: 3),
          _buildControls(isVideo: false, media: media),
          const SizedBox(height: 20),
        ],
      ),
    );
  }

  Widget _buildVideoLayout({
    required String otherId,
    required CallLiveKitService? media,
  }) {
    final remoteOn = media?.isRemoteCameraOn == true;
    final remote = remoteOn ? media?.remoteVideoTrack : null;
    final localOn = media?.isCameraEnabled == true;
    final local = localOn ? media?.localVideoTrack : null;

    return Stack(
      fit: StackFit.expand,
      children: [
        if (remote != null)
          VideoTrackRenderer(
            remote,
            fit: VideoViewFit.cover,
          )
        else
          Container(
            color: const Color(0xFF12141A),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                CallPeerAvatar(userId: otherId, radius: 48),
                const SizedBox(height: 16),
                CallPeerName(userId: otherId),
                const SizedBox(height: 8),
                if (media?.hasRemoteParticipant == true)
                  Text(
                    'Camera off',
                    style: TextStyle(
                      color: Colors.white.withValues(alpha: 0.7),
                      fontSize: 14,
                      fontWeight: FontWeight.w600,
                    ),
                  )
                else
                  _statusLine(media),
              ],
            ),
          ),
        Positioned(
          top: 16,
          left: 16,
          right: 16,
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      'Video Call',
                      style: TextStyle(
                        color: Colors.white70,
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    Text(
                      _formatElapsed(_elapsed),
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 16,
                        fontFeatures: [FontFeature.tabularFigures()],
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
        if (local != null)
          Positioned(
            right: 16,
            top: 72,
            child: ClipRRect(
              borderRadius: BorderRadius.circular(12),
              child: SizedBox(
                width: 110,
                height: 160,
                child: VideoTrackRenderer(
                  local,
                  fit: VideoViewFit.cover,
                  mirrorMode: VideoViewMirrorMode.mirror,
                ),
              ),
            ),
          )
        else
          Positioned(
            right: 16,
            top: 72,
            child: ClipRRect(
              borderRadius: BorderRadius.circular(12),
              child: Container(
                width: 110,
                height: 160,
                color: const Color(0xFF1C1F28),
                child: const Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Icon(
                      Icons.videocam_off,
                      color: Colors.white70,
                      size: 28,
                    ),
                    SizedBox(height: 8),
                    Text(
                      'Camera off',
                      style: TextStyle(
                        color: Colors.white70,
                        fontSize: 11,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        if (media?.isRemoteMicrophoneMuted == true)
          Positioned(
            left: 16,
            bottom: 112,
            child: _remoteMutedBadge(),
          ),
        if (_mediaError != null)
          Positioned(
            left: 24,
            right: 24,
            bottom: 140,
            child: Text(
              _mediaError!,
              textAlign: TextAlign.center,
              style: const TextStyle(color: Color(0xFFFFB4A8), fontSize: 13),
            ),
          ),
        Positioned(
          left: 0,
          right: 0,
          bottom: 28,
          child: _buildControls(isVideo: true, media: media),
        ),
      ],
    );
  }

  Widget _remoteMutedBadge() {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: Colors.black.withValues(alpha: 0.55),
        borderRadius: BorderRadius.circular(20),
      ),
      child: const Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.mic_off, color: Colors.white, size: 16),
          SizedBox(width: 6),
          Text(
            'Muted',
            style: TextStyle(
              color: Colors.white,
              fontSize: 12,
              fontWeight: FontWeight.w600,
            ),
          ),
        ],
      ),
    );
  }

  Widget _statusLine(CallLiveKitService? media) {
    String text;
    final call = _call;
    final callAccepted = call?.isAccepted == true;
    final callTerminal = call?.isTerminal == true;
    final locallyUp =
        media != null && (media.isConnected || media.isLocalMediaReady);

    if (_showCallEnded ||
        _endingCall ||
        _leaving ||
        _remoteEndHandled ||
        callTerminal) {
      text = 'Call ended';
    } else if (locallyUp && media.hasRemoteParticipant) {
      text = 'Connected';
    } else if (locallyUp &&
        callAccepted &&
        !media.hasRemoteParticipant &&
        media.status != 'Call ended') {
      // Only while accepted and peer has not joined yet.
      text = 'Waiting for participant…';
    } else if (_mediaConnecting || media == null) {
      text = 'Connecting…';
    } else if (media.status == 'Call ended') {
      text = 'Call ended';
    } else {
      text = media.status;
    }

    return Text(
      text,
      style: TextStyle(
        color: Colors.white.withValues(alpha: 0.55),
        fontSize: 13,
      ),
    );
  }

  Widget _buildControls({
    required bool isVideo,
    required CallLiveKitService? media,
  }) {
    final connected =
        media != null && (media.isConnected || media.isLocalMediaReady);
    final muted = media != null && !media.isMicrophoneEnabled;
    final camOn = media?.isCameraEnabled == true;
    // Voice defaults to earpiece (false); video defaults to speaker (true).
    final speakerOn = media?.isSpeakerOn ?? isVideo;

    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceEvenly,
      children: [
        _CallControl(
          icon: muted ? Icons.mic_off : Icons.mic,
          label: muted ? 'Unmute' : 'Mute',
          enabled: connected && !_busy,
          color: muted ? const Color(0xFFE53935) : const Color(0xFF2A2D36),
          onPressed: _toggleMute,
        ),
        if (!isVideo)
          _CallControl(
            icon: speakerOn ? Icons.volume_up : Icons.volume_down,
            label: speakerOn ? 'Speaker' : 'Earpiece',
            enabled: connected && !_busy,
            onPressed: _toggleSpeaker,
          ),
        if (isVideo) ...[
          _CallControl(
            icon: camOn ? Icons.videocam : Icons.videocam_off,
            label: camOn ? 'Camera' : 'Cam Off',
            enabled: connected && !_busy,
            color: camOn ? const Color(0xFF2A2D36) : const Color(0xFFE53935),
            onPressed: _toggleCamera,
          ),
          _CallControl(
            icon: Icons.cameraswitch_outlined,
            label: 'Flip',
            enabled: connected && camOn && !_busy,
            onPressed: _switchCamera,
          ),
        ],
        _CallControl(
          icon: Icons.call_end,
          label: 'End Call',
          enabled: !_busy && !_leaving,
          color: const Color(0xFFE53935),
          onPressed: _end,
        ),
      ],
    );
  }
}

class _CallControl extends StatelessWidget {
  final IconData icon;
  final String label;
  final bool enabled;
  final Color color;
  final VoidCallback? onPressed;

  const _CallControl({
    required this.icon,
    required this.label,
    required this.enabled,
    this.color = const Color(0xFF2A2D36),
    this.onPressed,
  });

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Material(
          color: enabled ? color : color.withValues(alpha: 0.45),
          shape: const CircleBorder(),
          child: InkWell(
            customBorder: const CircleBorder(),
            onTap: enabled ? onPressed : null,
            child: SizedBox(
              width: 64,
              height: 64,
              child: Icon(icon, color: Colors.white, size: 28),
            ),
          ),
        ),
        const SizedBox(height: 8),
        Text(
          label,
          style: TextStyle(
            color: Colors.white.withValues(alpha: 0.8),
            fontSize: 12,
          ),
        ),
      ],
    );
  }
}
