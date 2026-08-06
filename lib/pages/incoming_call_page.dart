import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';

import '../models/call_model.dart';
import '../services/call_service.dart';
import '../services/call_timing.dart';
import '../widgets/call_shell_widgets.dart';
import 'active_call_page.dart';

/// Incoming ringing UI (Stage 1 — signaling only).
///
/// Shown as a single overlay by [IncomingCallHost]. Does not push itself onto
/// the navigator (avoids queued `await push` delays).
class IncomingCallPage extends StatefulWidget {
  final String callId;
  final GlobalKey<NavigatorState>? navigatorKey;
  final VoidCallback? onClosed;

  const IncomingCallPage({
    super.key,
    required this.callId,
    this.navigatorKey,
    this.onClosed,
  });

  @override
  State<IncomingCallPage> createState() => _IncomingCallPageState();
}

class _IncomingCallPageState extends State<IncomingCallPage> {
  StreamSubscription<DocumentSnapshot<Map<String, dynamic>>>? _sub;
  CallModel? _call;
  bool _isAccepting = false;
  bool _isDeclining = false;
  bool _leaving = false;

  bool get _buttonsLocked => _isAccepting || _isDeclining || _leaving;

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
      _closeOverlay();
      return;
    }
    final call = CallModel.fromFirestore(snap);
    if (!mounted) return;
    setState(() => _call = call);

    // Accepted elsewhere / ended / declined — close overlay once.
    // Navigation to ActiveCallPage is owned by the Accept path (or caller side).
    if (call.isTerminal) {
      _closeOverlay();
      return;
    }
    if (call.isAccepted && !_isAccepting && !_leaving) {
      // Caller accepted path shouldn't happen on receiver overlay; close if stale.
      _closeOverlay();
    }
  }

  void _closeOverlay() {
    if (_leaving) return;
    _leaving = true;
    widget.onClosed?.call();
  }

  Future<void> _accept() async {
    if (_buttonsLocked) return;
    final uid = FirebaseAuth.instance.currentUser?.uid;
    if (uid == null) return;

    setState(() => _isAccepting = true);
    CallTiming.mark(widget.callId, 'accept_tapped', createdAt: _call?.createdAt);

    try {
      await CallService.acceptCall(callId: widget.callId, userId: uid);
      if (!mounted) return;

      _leaving = true;
      final nav =
          widget.navigatorKey?.currentState ?? Navigator.of(context);
      CallTiming.mark(
        widget.callId,
        'ActiveCallPage_opened',
        createdAt: _call?.createdAt,
      );
      // Close overlay first, then push ActiveCallPage once.
      widget.onClosed?.call();
      await nav.push(
        MaterialPageRoute<void>(
          builder: (_) => ActiveCallPage(callId: widget.callId),
        ),
      );
    } catch (e) {
      CallTiming.mark(
        widget.callId,
        'accept_firestore_error',
        createdAt: _call?.createdAt,
      );
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            e.toString().replaceFirst('Bad state: ', '').replaceFirst(
              'StateError: ',
              '',
            ).replaceFirst('TimeoutException: ', ''),
          ),
        ),
      );
      setState(() {
        _isAccepting = false;
        _leaving = false;
      });
    }
  }

  Future<void> _decline() async {
    if (_buttonsLocked) return;
    final uid = FirebaseAuth.instance.currentUser?.uid;
    if (uid == null) return;

    setState(() => _isDeclining = true);
    try {
      await CallService.declineCall(callId: widget.callId, userId: uid)
          .timeout(const Duration(seconds: 10));
      if (!mounted) return;
      _closeOverlay();
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            e.toString().replaceFirst('StateError: ', ''),
          ),
        ),
      );
      setState(() => _isDeclining = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final call = _call;
    final callerId = call?.callerId ?? '';
    final typeLabel = call == null
        ? 'Incoming call'
        : (call.isVideo ? 'Video Call' : 'Voice Call');

    return Material(
      color: const Color(0xFF12141A),
      child: SafeArea(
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
                    onPressed: _buttonsLocked ? null : _decline,
                  ),
                  CallRoundButton(
                    color: const Color(0xFF2E7D32),
                    icon: Icons.call,
                    label: _isAccepting ? 'Accepting…' : 'Accept',
                    showSpinner: _isAccepting,
                    onPressed: _buttonsLocked ? null : _accept,
                  ),
                ],
              ),
              const SizedBox(height: 24),
            ],
          ),
        ),
      ),
    );
  }
}
