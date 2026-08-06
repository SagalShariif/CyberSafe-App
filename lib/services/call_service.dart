import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/foundation.dart';

import '../models/call_model.dart';
import 'call_timing.dart';
import 'friend_request_service.dart';

/// Stage 1 call signaling only — no LiveKit / media.
class CallService {
  CallService._();

  static final CollectionReference<Map<String, dynamic>> _calls =
      FirebaseFirestore.instance.collection('calls');

  static final Map<String, Stream<QuerySnapshot<Map<String, dynamic>>>>
  _incomingStreams = {};

  static DocumentReference<Map<String, dynamic>> callRef(String callId) =>
      _calls.doc(callId);

  static Stream<DocumentSnapshot<Map<String, dynamic>>> callStream(
    String callId,
  ) {
    return callRef(callId).snapshots();
  }

  /// One shared stream: ringing calls where the current user is the receiver.
  static Stream<QuerySnapshot<Map<String, dynamic>>> incomingRingingStream(
    String userId,
  ) {
    if (userId.isEmpty) {
      return const Stream.empty();
    }
    return _incomingStreams.putIfAbsent(userId, () {
      debugPrint(
        'CallService.incomingRingingStream: creating query for userId=$userId',
      );
      return _calls
          .where('receiverId', isEqualTo: userId)
          .where('status', isEqualTo: CallModel.statusRinging)
          .snapshots();
    });
  }

  static void resetIncomingStream(String userId) {
    if (userId.isEmpty) return;
    _incomingStreams.remove(userId);
  }

  /// Creates a ringing call after verifying accepted friendship.
  ///
  /// Rejects non-friends and prevents duplicate simultaneous calls between
  /// the same pair (any `ringing` or `accepted` call).
  static Future<CallModel> startCall({
    required String callerId,
    required String receiverId,
    required String type,
  }) async {
    if (callerId.isEmpty || receiverId.isEmpty) {
      throw StateError('Invalid call participants.');
    }
    if (callerId == receiverId) {
      throw StateError('You cannot call yourself.');
    }
    if (type != CallModel.typeVoice && type != CallModel.typeVideo) {
      throw StateError('Invalid call type.');
    }

    final friends = await FriendRequestService.checkFriendshipOrThrow(
      callerId,
      receiverId,
    );
    if (!friends) {
      throw StateError(
        'You can only call accepted friends. Send a friend request first.',
      );
    }

    await _assertNoActiveCallBetween(callerId, receiverId);

    final docRef = _calls.doc();
    final roomName = 'call_${docRef.id}';
    final payload = <String, dynamic>{
      'callerId': callerId,
      'receiverId': receiverId,
      'participantIds': [callerId, receiverId],
      'type': type,
      'roomName': roomName,
      'status': CallModel.statusRinging,
      'createdAt': FieldValue.serverTimestamp(),
      'answeredAt': null,
      'endedAt': null,
      'endedBy': null,
    };

    debugPrint(
      'CallService.startCall: creating calls/${docRef.id} '
      'type=$type room=$roomName',
    );
    await docRef.set(payload);
    CallTiming.start(docRef.id, 'call_document_created');

    final snap = await docRef.get();
    return CallModel.fromFirestore(snap);
  }

  static Future<void> acceptCall({
    required String callId,
    required String userId,
  }) async {
    CallTiming.mark(callId, 'accept_firestore_start');
    final ref = callRef(callId);
    try {
      await FirebaseFirestore.instance
          .runTransaction((tx) async {
            final snap = await tx.get(ref);
            if (!snap.exists) {
              throw StateError('Call not found.');
            }
            final call = CallModel.fromFirestore(snap);
            if (call.receiverId != userId) {
              throw StateError('Only the receiver can accept this call.');
            }
            if (!call.isRinging) {
              throw StateError('This call is no longer ringing.');
            }
            tx.update(ref, {
              'status': CallModel.statusAccepted,
              'answeredAt': FieldValue.serverTimestamp(),
            });
          })
          .timeout(
            const Duration(seconds: 10),
            onTimeout: () {
              throw TimeoutException(
                'Accept timed out after 10 seconds. Check your connection and try again.',
              );
            },
          );
      CallTiming.mark(callId, 'accept_firestore_complete');
      CallTiming.mark(callId, 'firestore_status_accepted');
    } catch (e, st) {
      CallTiming.mark(callId, 'accept_firestore_error');
      debugPrint('CallService.acceptCall error callId=$callId: $e\n$st');
      rethrow;
    }
  }

  /// Receiver/caller closes a stale ringing invite so it leaves the query.
  static Future<void> markRingingCallMissed({
    required String callId,
    required String userId,
  }) async {
    final ref = callRef(callId);
    try {
      await FirebaseFirestore.instance.runTransaction((tx) async {
        final snap = await tx.get(ref);
        if (!snap.exists) return;
        final call = CallModel.fromFirestore(snap);
        if (!call.isRinging) return;
        if (!call.participantIds.contains(userId)) {
          throw StateError('You are not a participant in this call.');
        }
        tx.update(ref, {
          'status': CallModel.statusEnded,
          'endedAt': FieldValue.serverTimestamp(),
          'endedBy': userId,
        });
      }).timeout(const Duration(seconds: 10));
      debugPrint('CallService.markRingingCallMissed ok callId=$callId');
    } catch (e) {
      debugPrint('CallService.markRingingCallMissed failed callId=$callId: $e');
    }
  }

  static Future<void> declineCall({
    required String callId,
    required String userId,
  }) async {
    final ref = callRef(callId);
    await FirebaseFirestore.instance.runTransaction((tx) async {
      final snap = await tx.get(ref);
      if (!snap.exists) {
        throw StateError('Call not found.');
      }
      final call = CallModel.fromFirestore(snap);
      if (call.receiverId != userId) {
        throw StateError('Only the receiver can decline this call.');
      }
      if (!call.isRinging) {
        throw StateError('This call is no longer ringing.');
      }
      tx.update(ref, {
        'status': CallModel.statusDeclined,
        'endedAt': FieldValue.serverTimestamp(),
        'endedBy': userId,
      });
    });
  }

  /// Caller cancels while still ringing.
  static Future<void> cancelCall({
    required String callId,
    required String userId,
  }) async {
    final ref = callRef(callId);
    await FirebaseFirestore.instance.runTransaction((tx) async {
      final snap = await tx.get(ref);
      if (!snap.exists) {
        throw StateError('Call not found.');
      }
      final call = CallModel.fromFirestore(snap);
      if (call.callerId != userId) {
        throw StateError('Only the caller can cancel this call.');
      }
      if (!call.isRinging) {
        throw StateError('This call is no longer ringing.');
      }
      tx.update(ref, {
        'status': CallModel.statusEnded,
        'endedAt': FieldValue.serverTimestamp(),
        'endedBy': userId,
      });
    });
  }

  /// Either participant ends an accepted (or still-open) call.
  static Future<void> endCall({
    required String callId,
    required String userId,
  }) async {
    final ref = callRef(callId);
    await FirebaseFirestore.instance.runTransaction((tx) async {
      final snap = await tx.get(ref);
      if (!snap.exists) {
        throw StateError('Call not found.');
      }
      final call = CallModel.fromFirestore(snap);
      if (!call.participantIds.contains(userId)) {
        throw StateError('You are not a participant in this call.');
      }
      if (call.isTerminal) {
        return;
      }
      if (call.isRinging && call.callerId == userId) {
        tx.update(ref, {
          'status': CallModel.statusEnded,
          'endedAt': FieldValue.serverTimestamp(),
          'endedBy': userId,
        });
        return;
      }
      if (call.isAccepted) {
        tx.update(ref, {
          'status': CallModel.statusEnded,
          'endedAt': FieldValue.serverTimestamp(),
          'endedBy': userId,
        });
        return;
      }
      throw StateError('This call cannot be ended in its current state.');
    });
  }

  static Future<void> _assertNoActiveCallBetween(
    String userIdA,
    String userIdB,
  ) async {
    final snap = await _calls
        .where('participantIds', arrayContains: userIdA)
        .where('status', whereIn: CallModel.activeStatuses.toList())
        .limit(20)
        .get();

    for (final doc in snap.docs) {
      final call = CallModel.fromFirestore(doc);
      if (call.participantIds.contains(userIdB)) {
        throw StateError(
          'A call is already in progress with this user. '
          'End or finish the current call first.',
        );
      }
    }
  }
}
