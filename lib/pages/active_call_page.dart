import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';

import '../models/call_model.dart';
import '../services/call_service.dart';
import '../widgets/call_shell_widgets.dart';

/// Active call UI shell only (Stage 1 — no mic/camera/LiveKit).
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
  bool _busy = false;
  bool _leaving = false;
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
    super.dispose();
  }

  void _onCallSnap(DocumentSnapshot<Map<String, dynamic>> snap) {
    if (!snap.exists) {
      _popIfNeeded();
      return;
    }
    final call = CallModel.fromFirestore(snap);
    if (!mounted) return;
    setState(() => _call = call);
    _refreshElapsed();

    if (call.isTerminal) {
      _popIfNeeded();
    }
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

  void _popIfNeeded() {
    if (_leaving || !mounted) return;
    _leaving = true;
    Navigator.of(context).pop();
  }

  Future<void> _end() async {
    if (_busy) return;
    final uid = FirebaseAuth.instance.currentUser?.uid;
    if (uid == null) return;
    setState(() => _busy = true);
    try {
      await CallService.endCall(callId: widget.callId, userId: uid);
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(e.toString().replaceFirst('StateError: ', ''))),
        );
        setState(() => _busy = false);
      }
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
    final typeLabel = call == null
        ? 'Call'
        : (call.isVideo ? 'Video Call' : 'Voice Call');

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) unawaited(_end());
      },
      child: Scaffold(
        backgroundColor: const Color(0xFF12141A),
        body: SafeArea(
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 28),
            child: Column(
              children: [
                Text(
                  typeLabel,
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
                const SizedBox(height: 10),
                Text(
                  'Media connects in Stage 2',
                  style: TextStyle(
                    color: Colors.white.withValues(alpha: 0.45),
                    fontSize: 13,
                  ),
                ),
                const Spacer(flex: 3),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                  children: [
                    const _ShellControl(
                      icon: Icons.mic_off,
                      label: 'Mute',
                      enabled: false,
                      hint: 'Available in Stage 2',
                    ),
                    if (call?.isVideo == true)
                      const _ShellControl(
                        icon: Icons.videocam_off,
                        label: 'Camera',
                        enabled: false,
                        hint: 'Available in Stage 2',
                      ),
                    _ShellControl(
                      icon: Icons.call_end,
                      label: 'End Call',
                      enabled: !_busy,
                      color: const Color(0xFFE53935),
                      onPressed: _end,
                    ),
                  ],
                ),
                const SizedBox(height: 20),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _ShellControl extends StatelessWidget {
  final IconData icon;
  final String label;
  final bool enabled;
  final String? hint;
  final Color color;
  final VoidCallback? onPressed;

  const _ShellControl({
    required this.icon,
    required this.label,
    required this.enabled,
    this.hint,
    this.color = const Color(0xFF2A2D36),
    this.onPressed,
  });

  @override
  Widget build(BuildContext context) {
    final button = Column(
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
        if (!enabled && hint != null)
          Padding(
            padding: const EdgeInsets.only(top: 2),
            child: Text(
              hint!,
              style: TextStyle(
                color: Colors.white.withValues(alpha: 0.35),
                fontSize: 10,
              ),
            ),
          ),
      ],
    );

    if (!enabled && hint != null) {
      return Tooltip(message: hint!, child: button);
    }
    return button;
  }
}
