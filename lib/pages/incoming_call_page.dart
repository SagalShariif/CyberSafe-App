import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';

import '../models/call_model.dart';
import '../services/call_service.dart';
import '../widgets/call_shell_widgets.dart';
import 'active_call_page.dart';

/// Incoming ringing UI (Stage 1 — signaling only).
class IncomingCallPage extends StatefulWidget {
  final String callId;

  const IncomingCallPage({super.key, required this.callId});

  @override
  State<IncomingCallPage> createState() => _IncomingCallPageState();
}

class _IncomingCallPageState extends State<IncomingCallPage> {
  StreamSubscription<DocumentSnapshot<Map<String, dynamic>>>? _sub;
  CallModel? _call;
  bool _busy = false;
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
      _popIfNeeded();
      return;
    }
    final call = CallModel.fromFirestore(snap);
    if (!mounted) return;
    setState(() => _call = call);

    if (call.isTerminal) {
      _popIfNeeded();
    }
  }

  void _popIfNeeded() {
    if (_leaving || !mounted) return;
    _leaving = true;
    Navigator.of(context).pop();
  }

  Future<void> _accept() async {
    if (_busy) return;
    final uid = FirebaseAuth.instance.currentUser?.uid;
    if (uid == null) return;
    setState(() => _busy = true);
    try {
      await CallService.acceptCall(callId: widget.callId, userId: uid);
      if (!mounted) return;
      _leaving = true;
      Navigator.of(context).pushReplacement(
        MaterialPageRoute<void>(
          builder: (_) => ActiveCallPage(callId: widget.callId),
        ),
      );
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(e.toString().replaceFirst('StateError: ', ''))),
        );
        setState(() => _busy = false);
      }
    }
  }

  Future<void> _decline() async {
    if (_busy) return;
    final uid = FirebaseAuth.instance.currentUser?.uid;
    if (uid == null) return;
    setState(() => _busy = true);
    try {
      await CallService.declineCall(callId: widget.callId, userId: uid);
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
    final callerId = call?.callerId ?? '';
    final typeLabel = call == null
        ? 'Incoming call'
        : (call.isVideo ? 'Video Call' : 'Voice Call');

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) unawaited(_decline());
      },
      child: Scaffold(
        backgroundColor: const Color(0xFF12141A),
        body: SafeArea(
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 32),
            child: Column(
              children: [
                const Spacer(flex: 2),
                CallPeerAvatar(userId: callerId),
                const SizedBox(height: 24),
                CallPeerName(userId: callerId),
                const SizedBox(height: 8),
                Text(
                  typeLabel,
                  style: TextStyle(
                    color: Colors.white.withValues(alpha: 0.7),
                    fontSize: 16,
                  ),
                ),
                const Spacer(flex: 3),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                  children: [
                    CallRoundButton(
                      color: const Color(0xFFE53935),
                      icon: Icons.call_end,
                      label: 'Decline',
                      onPressed: _busy ? null : _decline,
                    ),
                    CallRoundButton(
                      color: const Color(0xFF2E7D32),
                      icon: Icons.call,
                      label: 'Accept',
                      onPressed: _busy ? null : _accept,
                    ),
                  ],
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
