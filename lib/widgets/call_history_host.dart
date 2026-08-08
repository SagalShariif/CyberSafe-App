import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';

import '../models/call_model.dart';
import '../services/call_history_service.dart';

/// Observes terminal `calls` docs for the signed-in user and writes
/// `users/{uid}/callHistory/{callId}` — without changing call signaling.
class CallHistoryHost extends StatefulWidget {
  final Widget child;

  const CallHistoryHost({super.key, required this.child});

  @override
  State<CallHistoryHost> createState() => _CallHistoryHostState();
}

class _CallHistoryHostState extends State<CallHistoryHost> {
  StreamSubscription<User?>? _authSub;
  StreamSubscription<QuerySnapshot<Map<String, dynamic>>>? _callsSub;
  String? _uid;

  /// Avoid repeat writes for the same terminal call in this session.
  final Set<String> _recordedCallIds = {};

  @override
  void initState() {
    super.initState();
    _authSub = FirebaseAuth.instance.authStateChanges().listen(_onAuth);
    final current = FirebaseAuth.instance.currentUser;
    if (current != null) {
      _bind(current.uid);
    }
  }

  @override
  void dispose() {
    _authSub?.cancel();
    _callsSub?.cancel();
    super.dispose();
  }

  void _onAuth(User? user) {
    final uid = user?.uid;
    if (uid == null || uid.isEmpty) {
      _callsSub?.cancel();
      _callsSub = null;
      _uid = null;
      _recordedCallIds.clear();
      return;
    }
    if (uid == _uid) return;
    _bind(uid);
  }

  void _bind(String uid) {
    _callsSub?.cancel();
    _uid = uid;
    _recordedCallIds.clear();

    debugPrint('CallHistoryHost: binding terminal-call listener uid=$uid');
    _callsSub = FirebaseFirestore.instance
        .collection('calls')
        .where('participantIds', arrayContains: uid)
        .snapshots()
        .listen(
          _onCallsSnap,
          onError: (Object e) {
            debugPrint('CallHistoryHost stream error: $e');
          },
        );
  }

  void _onCallsSnap(QuerySnapshot<Map<String, dynamic>> snap) {
    final uid = _uid;
    if (uid == null || uid.isEmpty) return;

    // Always scan the full snapshot so previously failed writes can retry
    // once rules allow them (docChanges alone may not fire again).
    for (final doc in snap.docs) {
      final call = CallModel.fromFirestore(doc);
      if (!call.isTerminal) continue;
      if (_recordedCallIds.contains(call.id)) continue;
      _recordedCallIds.add(call.id);
      unawaited(_record(uid, call));
    }
  }

  Future<void> _record(String uid, CallModel call) async {
    try {
      await CallHistoryService.recordFromCall(ownerId: uid, call: call);
    } catch (_) {
      // Allow a later snapshot / restart to retry after transient rule issues.
      _recordedCallIds.remove(call.id);
    }
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
