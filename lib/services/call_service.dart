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

  /// Receiver accepts a ringing call (status → accepted).
  ///
  /// Uses a single read + direct update (not [runTransaction]). Accept only
  /// writes `status` and `answeredAt`; a transaction is unnecessary and has
  /// been slow / timing out on physical Android.
  static Future<void> acceptCall({
    required String callId,
    required String userId,
  }) async {
    const acceptTimeout = Duration(seconds: 20);
    const offlineMessage =
        'Unable to accept the call. Check your connection and try again.';

    CallTiming.mark(callId, 'accept_firestore_start');
    final ref = callRef(callId);
    try {
      CallTiming.mark(callId, 'accept_read_start');
      debugPrint('accept_read_start callId=$callId');
      final snap = await ref.get().timeout(
        acceptTimeout,
        onTimeout: () {
          throw TimeoutException(offlineMessage);
        },
      );
      CallTiming.mark(callId, 'accept_read_complete');
      debugPrint(
        'accept_read_complete callId=$callId exists=${snap.exists}',
      );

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

      CallTiming.mark(callId, 'accept_update_start');
      debugPrint('accept_update_start callId=$callId');
      await ref
          .update({
            'status': CallModel.statusAccepted,
            'answeredAt': FieldValue.serverTimestamp(),
          })
          .timeout(
            acceptTimeout,
            onTimeout: () {
              throw TimeoutException(offlineMessage);
            },
          );
      CallTiming.mark(callId, 'accept_update_complete');
      CallTiming.mark(callId, 'accept_firestore_complete');
      CallTiming.mark(callId, 'firestore_status_accepted');
      debugPrint('accept_update_complete callId=$callId');
    } on FirebaseException catch (e, st) {
      CallTiming.mark(callId, 'accept_error');
      CallTiming.mark(callId, 'accept_firestore_error');
      debugPrint(
        'accept_error callId=$callId code=${e.code} message=${e.message}\n$st',
      );
      if (e.code == 'unavailable' ||
          e.code == 'deadline-exceeded' ||
          e.code == 'network-request-failed') {
        throw StateError(offlineMessage);
      }
      rethrow;
    } on TimeoutException catch (e, st) {
      CallTiming.mark(callId, 'accept_error');
      CallTiming.mark(callId, 'accept_firestore_error');
      debugPrint('accept_error callId=$callId: $e\n$st');
      throw TimeoutException(offlineMessage);
    } catch (e, st) {
      CallTiming.mark(callId, 'accept_error');
      CallTiming.mark(callId, 'accept_firestore_error');
      debugPrint('accept_error callId=$callId: $e\n$st');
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
  ///
  /// Uses a single read + direct update (same pattern as [acceptCall]) so both
  /// peers observe `ended` promptly without transaction latency.
  static Future<void> endCall({
    required String callId,
    required String userId,
  }) async {
    const endTimeout = Duration(seconds: 20);
    final ref = callRef(callId);
    debugPrint('CALL STATUS UPDATE START callId=$callId userId=$userId');
    try {
      final snap = await ref.get().timeout(endTimeout);
      if (!snap.exists) {
        throw StateError('Call not found.');
      }
      final call = CallModel.fromFirestore(snap);
      if (!call.participantIds.contains(userId)) {
        throw StateError('You are not a participant in this call.');
      }
      if (call.isTerminal) {
        debugPrint(
          'CALL STATUS UPDATE COMPLETE callId=$callId alreadyTerminal=true '
          'status=${call.status}',
        );
        return;
      }
      if (call.isRinging && call.callerId == userId) {
        await ref
            .update({
              'status': CallModel.statusEnded,
              'endedAt': FieldValue.serverTimestamp(),
              'endedBy': userId,
            })
            .timeout(endTimeout);
        debugPrint(
          'CALL STATUS UPDATE COMPLETE callId=$callId status=ended '
          '(cancel ringing) endedBy=$userId',
        );
        return;
      }
      if (call.isAccepted) {
        await ref
            .update({
              'status': CallModel.statusEnded,
              'endedAt': FieldValue.serverTimestamp(),
              'endedBy': userId,
            })
            .timeout(endTimeout);
        debugPrint(
          'CALL STATUS UPDATE COMPLETE callId=$callId status=ended '
          'endedBy=$userId',
        );
        return;
      }
      throw StateError('This call cannot be ended in its current state.');
    } catch (e, st) {
      debugPrint('CALL STATUS UPDATE ERROR callId=$callId: $e\n$st');
      rethrow;
    }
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

    final now = DateTime.now();
    for (final doc in snap.docs) {
      final call = CallModel.fromFirestore(doc);
      if (!call.participantIds.contains(userIdB)) continue;

      // Ignore stale ringing leftovers — they block the first tap otherwise.
      if (call.isRinging &&
          call.createdAt != null &&
          now.difference(call.createdAt!) > const Duration(seconds: 60)) {
        unawaited(
          markRingingCallMissed(callId: call.id, userId: userIdA),
        );
        continue;
      }

      throw StateError(
        'A call is already in progress with this user. '
        'End or finish the current call first.',
      );
    }
  }
}
