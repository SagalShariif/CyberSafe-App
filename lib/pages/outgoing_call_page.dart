import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';

import '../models/call_model.dart';
import '../services/call_service.dart';
import '../services/call_timing.dart';
import '../widgets/call_shell_widgets.dart';
import 'active_call_page.dart';

/// Outgoing ringing UI — full-screen route (root navigator).
class OutgoingCallPage extends StatefulWidget {
  final String callId;

  const OutgoingCallPage({super.key, required this.callId});

  @override
  State<OutgoingCallPage> createState() => _OutgoingCallPageState();
}

class _OutgoingCallPageState extends State<OutgoingCallPage> {
  StreamSubscription<DocumentSnapshot<Map<String, dynamic>>>? _sub;
  CallModel? _call;
  bool _busy = false;
  bool _navigatedToActive = false;
  bool _leaving = false;

  @override
  void initState() {
    super.initState();
    _sub = CallService.callStream(widget.callId).listen(_onCallSnap);
  }

  @override
  void dispose() {
    _sub?.cancel();
    super.dispose();
  }

  void _onCallSnap(DocumentSnapshot<Map<String, dynamic>> snap) {
    if (!snap.exists) {
      _popOnce();
      return;
    }
    final call = CallModel.fromFirestore(snap);
    if (!mounted) return;
    setState(() => _call = call);

    if (call.isAccepted && !_navigatedToActive) {
      _navigatedToActive = true;
      CallTiming.mark(widget.callId, 'caller_receives_accepted_status');
      CallTiming.mark(widget.callId, 'caller_enters_ActiveCallPage');
      Navigator.of(context, rootNavigator: true).pushReplacement(
        MaterialPageRoute<void>(
          fullscreenDialog: true,
          builder: (_) => ActiveCallPage(callId: widget.callId),
        ),
      );
      return;
    }

    if (call.isTerminal) {
      _popOnce();
    }
  }

  void _popOnce() {
    if (_leaving || !mounted) return;
    _leaving = true;
    Navigator.of(context, rootNavigator: true).pop();
  }

  Future<void> _cancel() async {
    if (_busy || _leaving) return;
    final uid = FirebaseAuth.instance.currentUser?.uid;
    if (uid == null) return;
    setState(() => _busy = true);
    try {
      await CallService.cancelCall(callId: widget.callId, userId: uid);
      // Stream listener pops when status becomes ended.
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(e.toString().replaceFirst('StateError: ', ''))),
        );
        setState(() => _busy = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final call = _call;
    final uid = FirebaseAuth.instance.currentUser?.uid ?? '';
    final otherId = call?.otherUserId(uid) ?? '';
    final isVideo = call?.isVideo == true;
    final title = call == null
        ? 'Call'
        : (isVideo ? 'Video Call' : 'Voice Call');
    final statusText = call == null
        ? 'Connecting…'
        : (isVideo ? 'Video calling…' : 'Calling…');

    // Full-bleed page — must be pushed with rootNavigator so it is not
    // constrained to the embedded chat column beside the sidebar.
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) unawaited(_cancel());
      },
      child: Scaffold(
        backgroundColor: const Color(0xFF12141A),
        body: SafeArea(
          child: SizedBox.expand(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 28),
              child: Column(
                children: [
                  Text(
                    title,
                    style: TextStyle(
                      color: Colors.white.withValues(alpha: 0.65),
                      fontSize: 14,
                      fontWeight: FontWeight.w600,
                      letterSpacing: 0.4,
                    ),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    statusText,
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 18,
                    ),
                  ),
                  const Spacer(flex: 2),
                  CallPeerAvatar(userId: otherId),
                  const SizedBox(height: 20),
                  CallPeerName(userId: otherId),
                  const SizedBox(height: 10),
                  Text(
                    'Calling…',
                    style: TextStyle(
                      color: Colors.white.withValues(alpha: 0.55),
                      fontSize: 13,
                    ),
                  ),
                  const Spacer(flex: 3),
                  CallRoundButton(
                    color: const Color(0xFFE53935),
                    icon: Icons.call_end,
                    label: 'Cancel Call',
                    onPressed: _busy || _leaving ? null : _cancel,
                  ),
                  const SizedBox(height: 20),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
