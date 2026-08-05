import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';

import '../models/call_model.dart';
import '../pages/incoming_call_page.dart';
import '../services/call_service.dart';

/// App-wide Stage 1 incoming-call listener.
///
/// Owns one Firestore stream per signed-in user. Does not change AuthGate or
/// navigation structure — mounted via [MaterialApp.builder].
class IncomingCallHost extends StatefulWidget {
  final Widget child;
  final GlobalKey<NavigatorState> navigatorKey;

  const IncomingCallHost({
    super.key,
    required this.child,
    required this.navigatorKey,
  });

  @override
  State<IncomingCallHost> createState() => _IncomingCallHostState();
}

class _IncomingCallHostState extends State<IncomingCallHost> {
  StreamSubscription<User?>? _authSub;
  StreamSubscription<QuerySnapshot<Map<String, dynamic>>>? _incomingSub;
  String? _uid;
  String? _presentedCallId;
  bool _presenting = false;

  @override
  void initState() {
    super.initState();
    _authSub = FirebaseAuth.instance.authStateChanges().listen(_onAuth);
    final current = FirebaseAuth.instance.currentUser;
    if (current != null) {
      _bindIncoming(current.uid);
    }
  }

  @override
  void dispose() {
    _authSub?.cancel();
    _incomingSub?.cancel();
    if (_uid != null) {
      CallService.resetIncomingStream(_uid!);
    }
    super.dispose();
  }

  void _onAuth(User? user) {
    final uid = user?.uid;
    if (uid == null || uid.isEmpty) {
      _incomingSub?.cancel();
      _incomingSub = null;
      if (_uid != null) {
        CallService.resetIncomingStream(_uid!);
      }
      _uid = null;
      _presentedCallId = null;
      _presenting = false;
      return;
    }
    if (_uid == uid && _incomingSub != null) return;
    _bindIncoming(uid);
  }

  void _bindIncoming(String uid) {
    _incomingSub?.cancel();
    if (_uid != null && _uid != uid) {
      CallService.resetIncomingStream(_uid!);
    }
    _uid = uid;
    _presentedCallId = null;
    _presenting = false;
    _incomingSub = CallService.incomingRingingStream(uid).listen(
      _onIncomingSnap,
      onError: (Object e, StackTrace st) {
        debugPrint('IncomingCallHost listen error: $e\n$st');
      },
    );
  }

  void _onIncomingSnap(QuerySnapshot<Map<String, dynamic>> snap) {
    if (_uid == null) return;

    // Prefer the oldest ringing invite.
    final docs = [...snap.docs]..sort((a, b) {
      final aAt = a.data()['createdAt'];
      final bAt = b.data()['createdAt'];
      if (aAt is Timestamp && bAt is Timestamp) {
        return aAt.compareTo(bAt);
      }
      return a.id.compareTo(b.id);
    });

    if (docs.isEmpty) {
      _presentedCallId = null;
      _presenting = false;
      return;
    }

    final call = CallModel.fromFirestore(docs.first);
    if (call.id == _presentedCallId || _presenting) return;
    if (call.callerId == _uid) return;

    _presentedCallId = call.id;
    _presenting = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _presentIncoming(call.id);
    });
  }

  Future<void> _presentIncoming(String callId) async {
    final nav = widget.navigatorKey.currentState;
    if (nav == null) {
      _presenting = false;
      _presentedCallId = null;
      return;
    }

    try {
      await nav.push(
        MaterialPageRoute<void>(
          fullscreenDialog: true,
          builder: (_) => IncomingCallPage(callId: callId),
        ),
      );
    } finally {
      if (_presentedCallId == callId) {
        _presentedCallId = null;
      }
      _presenting = false;
    }
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
