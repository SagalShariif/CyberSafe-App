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
/// Shown as a single overlay by [IncomingCallHost]. The Accept button owns
/// navigation to [ActiveCallPage] — the ringing query must not dispose this
/// widget before that push runs.
class IncomingCallPage extends StatefulWidget {
  final String callId;
  final GlobalKey<NavigatorState>? navigatorKey;
  final VoidCallback? onClosed;

  /// Notifies the host while Accept is in flight so it does not auto-clear
  /// the overlay when the call leaves the ringing query.
  final void Function(String callId, bool accepting)? onAcceptingChanged;

  const IncomingCallPage({
    super.key,
    required this.callId,
    this.navigatorKey,
    this.onClosed,
    this.onAcceptingChanged,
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
  bool _hasNavigatedToActiveCall = false;

  bool get _buttonsLocked =>
      _isAccepting || _isDeclining || _leaving || _hasNavigatedToActiveCall;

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
      // Do not auto-dismiss while Accept owns the handoff.
      if (_isAccepting || _hasNavigatedToActiveCall) return;
      _closeOverlay();
      return;
    }
    final call = CallModel.fromFirestore(snap);
    if (!mounted) return;
    setState(() => _call = call);

    // Accept callback owns ActiveCallPage navigation — never navigate here.
    if (_isAccepting || _hasNavigatedToActiveCall || _leaving) {
      return;
    }

    // Declined / ended elsewhere — close overlay once.
    if (call.isTerminal) {
      _closeOverlay();
      return;
    }
    // Accepted without our Accept tap (should not happen for receiver) — close.
    if (call.isAccepted) {
      _closeOverlay();
    }
  }

  void _closeOverlay() {
    if (_leaving) return;
    _leaving = true;
    widget.onClosed?.call();
  }

  NavigatorState? _resolveRootNavigator() {
    final fromKey = widget.navigatorKey?.currentState;
    if (fromKey != null) return fromKey;
    if (!mounted) return null;
    return Navigator.of(context, rootNavigator: true);
  }

  Future<void> _accept() async {
    if (_buttonsLocked) return;
    final uid = FirebaseAuth.instance.currentUser?.uid;
    if (uid == null) return;

    setState(() => _isAccepting = true);
    widget.onAcceptingChanged?.call(widget.callId, true);
    debugPrint('RECEIVER ACCEPT START callId=${widget.callId}');
    CallTiming.mark(widget.callId, 'accept_tapped', createdAt: _call?.createdAt);

    try {
      await CallService.acceptCall(callId: widget.callId, userId: uid);
      debugPrint(
        'RECEIVER ACCEPT FIRESTORE COMPLETE callId=${widget.callId}',
      );
      CallTiming.mark(
        widget.callId,
        'ActiveCallPage_opened',
        createdAt: _call?.createdAt,
      );

      if (_hasNavigatedToActiveCall) return;

      // Capture root navigator BEFORE closing the overlay (which disposes us).
      final nav = _resolveRootNavigator();

      _hasNavigatedToActiveCall = true;
      _leaving = true;

      debugPrint('RECEIVER OVERLAY CLOSE START callId=${widget.callId}');
      widget.onClosed?.call();
      debugPrint('RECEIVER OVERLAY CLOSED callId=${widget.callId}');

      if (nav == null) {
        debugPrint(
          'RECEIVER ACTIVE CALL PUSH FAILED callId=${widget.callId} '
          '— root navigator unavailable',
        );
        throw StateError(
          'Could not open the call screen. Please try again.',
        );
      }

      debugPrint(
        'RECEIVER ACTIVE CALL PUSH START callId=${widget.callId}',
      );
      await nav.push(
        MaterialPageRoute<void>(
          fullscreenDialog: true,
          builder: (_) => ActiveCallPage(callId: widget.callId),
        ),
      );
      debugPrint(
        'RECEIVER ACTIVE CALL PUSH COMPLETE callId=${widget.callId}',
      );
    } catch (e, st) {
      debugPrint(
        'RECEIVER ACCEPT / NAVIGATION ERROR callId=${widget.callId}: $e\n$st',
      );
      CallTiming.mark(
        widget.callId,
        'accept_firestore_error',
        createdAt: _call?.createdAt,
      );

      widget.onAcceptingChanged?.call(widget.callId, false);

      final message = _formatAcceptError(e);
      final navContext = widget.navigatorKey?.currentContext;
      if (navContext != null && navContext.mounted) {
        ScaffoldMessenger.of(navContext).showSnackBar(
          SnackBar(content: Text(message)),
        );
      } else if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(message)),
        );
      }

      // If we already closed the overlay, cannot restore it here.
      // If still mounted (Firestore failed before close), allow retry.
      if (mounted && !_hasNavigatedToActiveCall) {
        setState(() {
          _isAccepting = false;
          _leaving = false;
        });
      }
    }
  }

  String _formatAcceptError(Object e) {
    final raw = e.toString();
    if (raw.contains('Unable to accept the call')) {
      return 'Unable to accept the call. Check your connection and try again.';
    }
    if (raw.contains('Could not open the call screen')) {
      return 'Could not open the call screen. Please try again.';
    }
    return raw
        .replaceFirst('Bad state: ', '')
        .replaceFirst('StateError: ', '')
        .replaceFirst('TimeoutException after 0:00:20.000000: ', '')
        .replaceFirst('TimeoutException after 0:00:10.000000: ', '')
        .replaceFirst('TimeoutException: ', '');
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
