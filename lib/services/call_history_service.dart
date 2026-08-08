import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/foundation.dart';

import '../models/call_history_entry.dart';
import '../models/call_model.dart';

/// Persists a per-user call log without touching `calls` signaling docs.
class CallHistoryService {
  CallHistoryService._();

  static final FirebaseFirestore _db = FirebaseFirestore.instance;

  static CollectionReference<Map<String, dynamic>> _historyCol(String ownerId) {
    return _db.collection('users').doc(ownerId).collection('callHistory');
  }

  /// Upserts a history row for [ownerId] from a terminal [call].
  ///
  /// Idempotent — safe to call from a listener when status becomes terminal.
  static Future<void> recordFromCall({
    required String ownerId,
    required CallModel call,
  }) async {
    if (ownerId.isEmpty || call.id.isEmpty || !call.isTerminal) return;
    if (!call.participantIds.contains(ownerId) &&
        call.callerId != ownerId &&
        call.receiverId != ownerId) {
      return;
    }

    final entry = CallHistoryEntry.fromCall(ownerId: ownerId, call: call);
    if (entry.peerUserId.isEmpty) return;

    try {
      await _historyCol(ownerId).doc(call.id).set(
            entry.toFirestore(),
            SetOptions(merge: true),
          );
      debugPrint(
        'CallHistoryService.recordFromCall: owner=$ownerId callId=${call.id} '
        'outcome=${entry.outcome}',
      );
    } catch (e) {
      debugPrint('CallHistoryService.recordFromCall failed: $e');
      rethrow;
    }
  }

  static Stream<List<CallHistoryEntry>> historyStream(String ownerId) {
    if (ownerId.isEmpty) return const Stream.empty();
    return _historyCol(ownerId)
        .orderBy('endedAt', descending: true)
        .snapshots()
        .map(
          (snap) => snap.docs
              .map(CallHistoryEntry.fromFirestore)
              .toList(growable: false),
        );
  }

  /// Backfill history from existing terminal `calls` docs (idempotent).
  static Future<void> syncFromExistingCalls(String ownerId) async {
    if (ownerId.isEmpty) return;

    final snap = await _db
        .collection('calls')
        .where('participantIds', arrayContains: ownerId)
        .get();

    for (final doc in snap.docs) {
      final call = CallModel.fromFirestore(doc);
      if (!call.isTerminal) continue;
      try {
        await recordFromCall(ownerId: ownerId, call: call);
      } catch (_) {
        // Keep going; host/page can retry later.
      }
    }
  }

  static Future<void> deleteEntry({
    required String ownerId,
    required String callId,
  }) async {
    if (ownerId.isEmpty || callId.isEmpty) return;
    await _historyCol(ownerId).doc(callId).delete();
  }

  static Future<void> clearAll(String ownerId) async {
    if (ownerId.isEmpty) return;

    const pageSize = 200;
    while (true) {
      final snap = await _historyCol(ownerId).limit(pageSize).get();
      if (snap.docs.isEmpty) break;

      final batch = _db.batch();
      for (final doc in snap.docs) {
        batch.delete(doc.reference);
      }
      await batch.commit();

      if (snap.docs.length < pageSize) break;
    }
  }
}
