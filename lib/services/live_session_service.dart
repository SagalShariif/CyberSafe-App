import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/foundation.dart';

import '../models/live_session_model.dart';
import 'user_service.dart';

/// Firestore foundation for social Live sessions (Phase 1).
///
/// Separate from Live Voice Moderation — no WebRTC / ASR here.
class LiveSessionService {
  static final CollectionReference<Map<String, dynamic>> _sessions =
      FirebaseFirestore.instance.collection('live_sessions');

  /// Real-time stream of sessions with `status == live`.
  /// Sorted client-side by [startedAt] to avoid a composite index for Phase 1.
  static Stream<List<LiveSessionModel>> activeSessionsStream() {
    return _sessions
        .where('status', isEqualTo: LiveSessionModel.statusLive)
        .snapshots()
        .map((snap) {
          final sessions = snap.docs
              .map(LiveSessionModel.fromFirestore)
              .toList(growable: false);
          final sorted = [...sessions]
            ..sort((a, b) {
              final aTime = a.startedAt ?? DateTime.fromMillisecondsSinceEpoch(0);
              final bTime = b.startedAt ?? DateTime.fromMillisecondsSinceEpoch(0);
              return bTime.compareTo(aTime);
            });
          return sorted;
        });
  }

  /// Returns the host's current live session, if any.
  static Future<LiveSessionModel?> findActiveSessionForHost(String hostId) async {
    // Filter status client-side to avoid a composite index for Phase 1.
    final snap = await _sessions.where('hostId', isEqualTo: hostId).get();
    for (final doc in snap.docs) {
      final session = LiveSessionModel.fromFirestore(doc);
      if (session.isLive) return session;
    }
    return null;
  }

  static Stream<LiveSessionModel?> sessionStream(String sessionId) {
    return _sessions.doc(sessionId).snapshots().map((doc) {
      if (!doc.exists) return null;
      return LiveSessionModel.fromFirestore(doc);
    });
  }

  /// Creates a `live_sessions` document for the authenticated host.
  static Future<LiveSessionModel> goLive({
    required String hostId,
    String? title,
  }) async {
    if (hostId.isEmpty) {
      throw StateError('You must be signed in to go live.');
    }

    final existing = await findActiveSessionForHost(hostId);
    if (existing != null) {
      debugPrint(
        'LiveSessionService.goLive: host already live sessionId=${existing.id}',
      );
      return existing;
    }

    final hostName = await UserService.getDisplayName(hostId);
    final trimmedTitle = (title ?? '').trim();
    final resolvedTitle =
        trimmedTitle.isEmpty ? '$hostName is live' : trimmedTitle;

    final doc = _sessions.doc();
    final now = FieldValue.serverTimestamp();

    final payload = <String, dynamic>{
      'hostId': hostId,
      'hostName': hostName,
      'title': resolvedTitle,
      'status': LiveSessionModel.statusLive,
      'startedAt': now,
      'heartbeatAt': now,
      'warningCount': 0,
      'viewerCount': 0,
      'moderationSessionId': doc.id,
    };

    debugPrint(
      'LiveSessionService.goLive: creating sessionId=${doc.id} hostId=$hostId',
    );
    await doc.set(payload);

    final created = await doc.get();
    return LiveSessionModel.fromFirestore(created);
  }

  /// Marks the session as ended. Only the host should call this.
  static Future<void> endLive({
    required String sessionId,
    required String hostId,
  }) async {
    final ref = _sessions.doc(sessionId);
    final snap = await ref.get();
    if (!snap.exists) {
      throw StateError('Live session not found.');
    }

    final data = snap.data() ?? {};
    if (data['hostId']?.toString() != hostId) {
      throw StateError('Only the host can end this live session.');
    }
    if (data['status']?.toString() == LiveSessionModel.statusEnded) {
      return;
    }

    debugPrint(
      'LiveSessionService.endLive: sessionId=$sessionId hostId=$hostId',
    );
    await ref.update({
      'status': LiveSessionModel.statusEnded,
      'endedAt': FieldValue.serverTimestamp(),
      'heartbeatAt': FieldValue.serverTimestamp(),
    });
  }

  /// Updates [heartbeatAt] so the lobby can detect stale sessions later.
  static Future<void> touchHeartbeat({
    required String sessionId,
    required String hostId,
  }) async {
    final ref = _sessions.doc(sessionId);
    final snap = await ref.get();
    if (!snap.exists) return;

    final data = snap.data() ?? {};
    if (data['hostId']?.toString() != hostId) return;
    if (data['status']?.toString() != LiveSessionModel.statusLive) return;

    await ref.update({'heartbeatAt': FieldValue.serverTimestamp()});
  }

  static CollectionReference<Map<String, dynamic>> viewersRef(String sessionId) {
    return _sessions.doc(sessionId).collection('viewers');
  }

  /// Join as the single viewer for Phase 2 (one host + one viewer).
  static Future<void> joinAsViewer({
    required String sessionId,
    required String viewerId,
    required String displayName,
  }) async {
    final ref = _sessions.doc(sessionId);
    final snap = await ref.get();
    if (!snap.exists) {
      throw StateError('Live session not found.');
    }
    final data = snap.data() ?? {};
    if (data['status']?.toString() != LiveSessionModel.statusLive) {
      throw StateError('This live has already ended.');
    }
    if (data['hostId']?.toString() == viewerId) {
      throw StateError('Host cannot join as a viewer.');
    }

    final viewers = viewersRef(sessionId);
    final existing = await viewers.get();
    final alreadyIn = existing.docs.any((d) => d.id == viewerId);
    if (!alreadyIn && existing.docs.isNotEmpty) {
      throw StateError(
        'This live already has a viewer. Phase 2 supports one viewer only.',
      );
    }

    await viewers.doc(viewerId).set({
      'uid': viewerId,
      'displayName': displayName,
      'joinedAt': FieldValue.serverTimestamp(),
    });

    final countSnap = await viewers.get();
    await ref.update({'viewerCount': countSnap.docs.length});
    debugPrint(
      'LiveSessionService.joinAsViewer: sessionId=$sessionId viewerId=$viewerId count=${countSnap.docs.length}',
    );
  }

  static Future<void> leaveAsViewer({
    required String sessionId,
    required String viewerId,
  }) async {
    final ref = _sessions.doc(sessionId);
    final viewerRef = viewersRef(sessionId).doc(viewerId);
    await viewerRef.delete().catchError((_) {});

    final countSnap = await viewersRef(sessionId).get();
    final snap = await ref.get();
    if (snap.exists &&
        snap.data()?['status']?.toString() == LiveSessionModel.statusLive) {
      await ref.update({'viewerCount': countSnap.docs.length});
    }
    debugPrint(
      'LiveSessionService.leaveAsViewer: sessionId=$sessionId viewerId=$viewerId',
    );
  }
}
