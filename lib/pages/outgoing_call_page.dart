import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';

import '../models/call_model.dart';
import '../services/call_service.dart';
import '../services/call_timing.dart';
import '../widgets/call_shell_widgets.dart';
import 'active_call_page.dart';

/// Outgoing ringing UI (Stage 1 — signaling only).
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
      if (mounted) Navigator.of(context).pop();
      return;
    }
    final call = CallModel.fromFirestore(snap);
    if (!mounted) return;
    setState(() => _call = call);

    if (call.isAccepted && !_navigatedToActive) {
      _navigatedToActive = true;
      CallTiming.mark(widget.callId, 'caller_receives_accepted_status');
      CallTiming.mark(widget.callId, 'caller_enters_ActiveCallPage');
      // Pass Stage 1 widget.callId unchanged (same Firestore document ID).
      Navigator.of(context).pushReplacement(
        MaterialPageRoute<void>(
          builder: (_) => ActiveCallPage(callId: widget.callId),
        ),
      );
      return;
    }

    if (call.isTerminal) {
      Navigator.of(context).pop();
    }
  }

  Future<void> _cancel() async {
    if (_busy) return;
    final uid = FirebaseAuth.instance.currentUser?.uid;
    if (uid == null) return;
    setState(() => _busy = true);
    try {
      await CallService.cancelCall(callId: widget.callId, userId: uid);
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

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) unawaited(_cancel());
      },
      child: Scaffold(
        backgroundColor: const Color(0xFF12141A),
        body: SafeArea(
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 32),
            child: Column(
              children: [
                const Spacer(flex: 2),
                CallPeerAvatar(userId: otherId),
                const SizedBox(height: 24),
                CallPeerName(userId: otherId),
                const SizedBox(height: 8),
                Text(
                  call == null
                      ? 'Connecting…'
                      : (call.isVideo ? 'Video calling…' : 'Calling…'),
                  style: TextStyle(
                    color: Colors.white.withValues(alpha: 0.7),
                    fontSize: 16,
                  ),
                ),
                const Spacer(flex: 3),
                CallRoundButton(
                  color: const Color(0xFFE53935),
                  icon: Icons.call_end,
                  label: 'Cancel',
                  onPressed: _busy ? null : _cancel,
                ),
                const SizedBox(height: 24),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
