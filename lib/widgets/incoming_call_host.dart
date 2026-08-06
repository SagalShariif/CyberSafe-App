import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';

import '../models/call_model.dart';
import '../pages/incoming_call_page.dart';
import '../services/call_service.dart';
import '../services/call_timing.dart';

/// App-wide Stage 1 incoming-call listener.
///
/// Owns one Firestore stream per signed-in user. Presents at most one
/// incoming overlay via state (never queues `await Navigator.push`).
///
/// Does **not** navigate to ActiveCallPage — the Accept button on
/// [IncomingCallPage] owns that push. While Accept is in flight, this host
/// must not clear the overlay just because the call left the ringing query.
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
  static const Duration _staleAfter = Duration(seconds: 60);

  StreamSubscription<User?>? _authSub;
  StreamSubscription<QuerySnapshot<Map<String, dynamic>>>? _incomingSub;
  String? _uid;

  /// Currently displayed ringing call — at most one.
  String? _displayedIncomingCallId;

  /// Call id whose Accept is in progress — block auto-dismiss for this id.
  String? _acceptInProgressCallId;

  /// Stale docs we already tried to close (avoid update spam).
  final Set<String> _staleCleanupAttempted = {};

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
      _acceptInProgressCallId = null;
      if (_displayedIncomingCallId != null && mounted) {
        setState(() => _displayedIncomingCallId = null);
      } else {
        _displayedIncomingCallId = null;
      }
      _staleCleanupAttempted.clear();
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
    _displayedIncomingCallId = null;
    _acceptInProgressCallId = null;
    _staleCleanupAttempted.clear();
    // Single subscription — never recreated from build().
    _incomingSub = CallService.incomingRingingStream(uid).listen(
      _onIncomingSnap,
      onError: (Object e, StackTrace st) {
        debugPrint('IncomingCallHost listen error: $e\n$st');
      },
    );
  }

  bool _isStale(CallModel call) {
    final created = call.createdAt;
    if (created == null) {
      // Server timestamp may still resolve — treat missing age as eligible briefly.
      return false;
    }
    return DateTime.now().difference(created) > _staleAfter;
  }

  void _onAcceptingChanged(String callId, bool accepting) {
    if (accepting) {
      _acceptInProgressCallId = callId;
      debugPrint(
        'IncomingCallHost: accept in progress callId=$callId '
        '(suppress left_ringing_query auto-dismiss)',
      );
    } else if (_acceptInProgressCallId == callId) {
      _acceptInProgressCallId = null;
      debugPrint(
        'IncomingCallHost: accept progress cleared callId=$callId',
      );
    }
  }

  void _onIncomingSnap(QuerySnapshot<Map<String, dynamic>> snap) {
    final uid = _uid;
    if (uid == null) return;

    final fresh = <CallModel>[];
    final stale = <CallModel>[];

    for (final doc in snap.docs) {
      final call = CallModel.fromFirestore(doc);
      CallTiming.ensureStarted(
        call.id,
        'snapshot_received',
        createdAt: call.createdAt,
      );
      CallTiming.mark(
        call.id,
        'eligibility_checked',
        createdAt: call.createdAt,
      );

      if (call.status != CallModel.statusRinging) continue;
      if (call.receiverId != uid) continue;
      if (call.callerId == uid) continue;

      if (_isStale(call)) {
        stale.add(call);
      } else {
        fresh.add(call);
      }
    }

    for (final call in stale) {
      CallTiming.mark(
        call.id,
        'stale_check_complete',
        createdAt: call.createdAt,
      );
      if (_staleCleanupAttempted.contains(call.id)) continue;
      _staleCleanupAttempted.add(call.id);
      debugPrint(
        'IncomingCallHost: marking stale ringing call as ended '
        'callId=${call.id} createdAt=${call.createdAt}',
      );
      unawaited(CallService.markRingingCallMissed(callId: call.id, userId: uid));
      if (_displayedIncomingCallId == call.id &&
          _acceptInProgressCallId != call.id) {
        _clearDisplayed('stale');
      }
    }

    // Newest first among fresh ringing invites.
    fresh.sort((a, b) {
      final aAt = a.createdAt;
      final bAt = b.createdAt;
      if (aAt != null && bAt != null) return bAt.compareTo(aAt);
      if (aAt != null) return -1;
      if (bAt != null) return 1;
      return b.id.compareTo(a.id);
    });

    if (fresh.isNotEmpty) {
      CallTiming.mark(
        fresh.first.id,
        'stale_check_complete',
        createdAt: fresh.first.createdAt,
      );
    }

    if (fresh.isEmpty) {
      if (_displayedIncomingCallId != null) {
        // Displayed call left the ringing query (accepted/declined/ended).
        final stillThere =
            snap.docs.any((d) => d.id == _displayedIncomingCallId);
        if (!stillThere) {
          // Accept owns the handoff — do not dispose IncomingCallPage mid-accept.
          if (_acceptInProgressCallId == _displayedIncomingCallId) {
            debugPrint(
              'IncomingCallHost: ignoring left_ringing_query for '
              'callId=$_displayedIncomingCallId — accept in progress',
            );
            return;
          }
          _clearDisplayed('left_ringing_query');
        }
      }
      return;
    }

    final next = fresh.first;

    // Already showing this call — ignore repeat snapshots.
    if (_displayedIncomingCallId == next.id) {
      return;
    }

    // Another call already displayed — do not open a second overlay.
    if (_displayedIncomingCallId != null) {
      debugPrint(
        'IncomingCallHost: skipping callId=${next.id} — already displaying '
        '$_displayedIncomingCallId',
      );
      return;
    }

    CallTiming.mark(next.id, 'overlay_requested', createdAt: next.createdAt);
    _showIncoming(next);
  }

  void _showIncoming(CallModel call) {
    if (!mounted) return;
    setState(() => _displayedIncomingCallId = call.id);
    CallTiming.mark(call.id, 'overlay_displayed', createdAt: call.createdAt);
    debugPrint(
      'IncomingCallHost: overlay displayed callId=${call.id} '
      '(single active ringing UI)',
    );
  }

  void _clearDisplayed(String reason) {
    final id = _displayedIncomingCallId;
    if (id == null) return;
    debugPrint('IncomingCallHost: clear displayed callId=$id reason=$reason');
    if (_acceptInProgressCallId == id && reason != 'page_closed') {
      // Safety: never auto-clear during accept except explicit Accept close.
      debugPrint(
        'IncomingCallHost: blocked clear reason=$reason — accept in progress',
      );
      return;
    }
    if (mounted) {
      setState(() => _displayedIncomingCallId = null);
    } else {
      _displayedIncomingCallId = null;
    }
  }

  void _onIncomingClosed(String callId) {
    if (_acceptInProgressCallId == callId) {
      _acceptInProgressCallId = null;
    }
    if (_displayedIncomingCallId == callId) {
      _clearDisplayed('page_closed');
    }
  }

  @override
  Widget build(BuildContext context) {
    // Overlay is state-driven — never create streams/listeners here.
    return Stack(
      fit: StackFit.expand,
      children: [
        widget.child,
        if (_displayedIncomingCallId != null)
          Positioned.fill(
            child: IncomingCallPage(
              key: ValueKey<String>(_displayedIncomingCallId!),
              callId: _displayedIncomingCallId!,
              navigatorKey: widget.navigatorKey,
              onClosed: () => _onIncomingClosed(_displayedIncomingCallId!),
              onAcceptingChanged: _onAcceptingChanged,
            ),
          ),
      ],
    );
  }
}
