import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart';

class AdminService {
  static const String statusPending = 'pending';
  static const String statusConfirmed = 'confirmed';
  static const String statusDismissed = 'dismissed';
  static const String statusRevealed = 'revealed';
  static const String statusDeleted = 'deleted';

  static Future<bool> isAdmin(String userId) async {
    final doc = await FirebaseFirestore.instance
        .collection("users")
        .doc(userId)
        .get();
    final data = doc.data();
    if (data == null) return false;
    return data["isAdmin"] == true;
  }

  static Stream<bool> isAdminStream(String userId) {
    return FirebaseFirestore.instance
        .collection("users")
        .doc(userId)
        .snapshots()
        .map((snap) {
          final data = snap.data();
          if (data == null) return false;
          return data["isAdmin"] == true;
        });
  }

  static Future<void> debugLogAdminIdentity() async {
    final user = FirebaseAuth.instance.currentUser;
    if (user == null) {
      debugPrint('[AdminAuth] no signed-in user');
      return;
    }
    final admin = await isAdmin(user.uid);
    debugPrint('[AdminAuth] uid=${user.uid} isAdmin=$admin');
  }

  static Future<Map<String, int>> getStats() async {
    final db = FirebaseFirestore.instance;
    final users = await db.collection("users").count().get();
    final posts = await db.collection("posts").count().get();
    final comments = await db.collection("comments").count().get();
    final flagged = await db.collection("blocked_comments").count().get();
    final reports = await db.collection("reports").count().get();

    return {
      "users": users.count ?? 0,
      "posts": posts.count ?? 0,
      "comments": comments.count ?? 0,
      "flaggedComments": flagged.count ?? 0,
      "reports": reports.count ?? 0,
    };
  }

  static Stream<QuerySnapshot> flaggedCommentsStream() {
    return FirebaseFirestore.instance
        .collection("blocked_comments")
        .orderBy("createdAt", descending: true)
        .limit(50)
        .snapshots();
  }

  static Stream<QuerySnapshot> reportsStream() {
    return FirebaseFirestore.instance
        .collection("reports")
        .orderBy("reportedAt", descending: true)
        .limit(50)
        .snapshots();
  }

  /// Client-side filter over users — high-risk / review candidates.
  /// Each row includes live reportCount from the reports collection.
  static Stream<List<Map<String, dynamic>>> highRiskUsersStream() {
    return FirebaseFirestore.instance
        .collection("users")
        .limit(200)
        .snapshots()
        .asyncMap((snap) async {
          final reportCounts = <String, int>{};
          try {
            final reportsSnap = await FirebaseFirestore.instance
                .collection("reports")
                .limit(300)
                .get();
            for (final r in reportsSnap.docs) {
              final data = r.data();
              final uid = data['reportedUserId']?.toString() ??
                  data['userId']?.toString() ??
                  '';
              if (uid.isEmpty) continue;
              reportCounts[uid] = (reportCounts[uid] ?? 0) + 1;
            }
          } catch (e) {
            debugPrint('[AdminService] report count lookup failed: $e');
          }

          final list = <Map<String, dynamic>>[];
          for (final doc in snap.docs) {
            final data = Map<String, dynamic>.from(doc.data());
            data['id'] = doc.id;
            final liveReports = reportCounts[doc.id] ?? 0;
            if (liveReports > asInt(data['reportCount'])) {
              data['reportCount'] = liveReports;
            }
            final rep = reputationFromData(data);
            final violations = asInt(rep['bullyingViolationCount']);
            final warnings = asInt(rep['warningCount']);
            final reports = asInt(rep['reportCount']);
            final risk = rep['riskLevel'].toString();
            final suspended = rep['isSuspended'] == true;
            if (violations >= 2 ||
                warnings >= 2 ||
                reports >= 3 ||
                risk == 'High' ||
                suspended) {
              list.add(data);
            }
          }

          list.sort((a, b) {
            final ra = reputationFromData(a);
            final rb = reputationFromData(b);
            final sa = ra['isSuspended'] == true ? 1 : 0;
            final sb = rb['isSuspended'] == true ? 1 : 0;
            if (sa != sb) return sb - sa;
            return asInt(rb['bullyingViolationCount'])
                .compareTo(asInt(ra['bullyingViolationCount']));
          });
          return list;
        });
  }

  // ── Helpers ───────────────────────────────────────────────────────────────

  static int asInt(dynamic value) {
    if (value is int) return value;
    if (value is num) return value.toInt();
    return int.tryParse(value?.toString() ?? '') ?? 0;
  }

  static double asDouble(dynamic value) {
    if (value is double) return value;
    if (value is num) return value.toDouble();
    return double.tryParse(value?.toString() ?? '') ?? 0.0;
  }

  static List<String> asIntListIds(dynamic value) {
    if (value is! List) return <String>[];
    return value
        .map((e) => e?.toString() ?? '')
        .where((e) => e.isNotEmpty)
        .toList();
  }

  static String censorText(String text) {
    final trimmed = text.trim();
    if (trimmed.isEmpty) return '••••••••';
    if (trimmed.length <= 2) return '••';
    if (trimmed.length <= 6) {
      return '${trimmed[0]}${'•' * (trimmed.length - 1)}';
    }
    return '${trimmed.substring(0, 2)}${'•' * (trimmed.length - 4)}'
        '${trimmed.substring(trimmed.length - 2)}';
  }

  static String moderationStatusOf(Map<String, dynamic> data) {
    final status = data['status']?.toString().toLowerCase().trim() ?? '';
    if (status.isEmpty) return statusPending;
    return status;
  }

  static bool isActiveModerationItem(Map<String, dynamic> data) {
    final status = moderationStatusOf(data);
    return status != statusDismissed &&
        status != statusConfirmed &&
        status != statusDeleted;
  }

  /// Derived reputation / risk from a users/{uid} document.
  static Map<String, dynamic> reputationFromData(Map<String, dynamic>? data) {
    final map = data ?? <String, dynamic>{};
    final checked = asInt(
      map['checkedContentCount'] ?? map['totalCommentsAnalyzed'] ?? 0,
    );
    final violations = asInt(
      map['bullyingViolationCount'] ?? map['bullyingCount'] ?? 0,
    );
    final reportCount = asInt(map['reportCount'] ?? 0);
    final warningCount = asInt(map['warningCount'] ?? 0);
    final suspended = map['isSuspended'] == true;

    final rate = checked > 0 ? violations / checked : 0.0;

    // Risk rules (rate-based High only with enough samples).
    String risk;
    if (violations >= 3 || (checked >= 5 && rate >= 0.25)) {
      risk = 'High';
    } else if (violations == 2) {
      risk = 'Medium';
    } else if (violations == 1) {
      risk = 'Low';
    } else if (map['riskLevel']?.toString().isNotEmpty == true) {
      risk = map['riskLevel'].toString();
      // Never treat 1/1 as High solely from a stored rate of 100%.
      if (risk == 'High' && violations < 3 && !(checked >= 5 && rate >= 0.25)) {
        risk = violations == 2 ? 'Medium' : (violations == 1 ? 'Low' : 'Low');
      }
    } else {
      risk = 'Low';
    }

    final suspensionRecommended = violations >= 5;

    return {
      'checkedContentCount': checked,
      'bullyingViolationCount': violations,
      'reportCount': reportCount,
      'warningCount': warningCount,
      'bullyingRate': rate,
      'riskLevel': risk,
      'isSuspended': suspended,
      'suspensionReason': map['suspensionReason']?.toString() ?? '',
      'suspensionRecommended': suspensionRecommended,
      'confirmedViolationCommentIds':
          asIntListIds(map['confirmedViolationCommentIds']),
      'needsReview': violations == 1 || risk == 'Low' && violations > 0,
    };
  }

  static Map<String, dynamic> _reputationWriteFields({
    required int checked,
    required int violations,
    required int reportCount,
  }) {
    final rate = checked > 0 ? violations / checked : 0.0;
    String risk;
    if (violations >= 3 || (checked >= 5 && rate >= 0.25)) {
      risk = 'High';
    } else if (violations == 2) {
      risk = 'Medium';
    } else if (violations == 1) {
      risk = 'Low';
    } else {
      risk = 'Low';
    }
    return {
      'checkedContentCount': checked,
      'bullyingViolationCount': violations,
      'reportCount': reportCount,
      'bullyingRate': rate,
      'riskLevel': risk,
      'needsReview': violations == 1,
    };
  }

  // ── Flagged comments (working Stage 1 delete batch preserved below) ─────

  /// Dismiss matches current AdminPage behavior: remove the blocked record.
  static Future<void> dismissReport(String blockedCommentId) async {
    await FirebaseFirestore.instance
        .collection("blocked_comments")
        .doc(blockedCommentId)
        .delete();
  }

  static Future<void> dismissFlaggedComment(String blockedCommentId) {
    return dismissReport(blockedCommentId);
  }

  /// Resolves the original comments/{id} from blocked_comments fields.
  /// Prefer [commentId], then [originalCommentId]. Never use the flagged doc id.
  static String? resolveOriginalCommentId({
    String? commentId,
    String? originalCommentId,
  }) {
    final primary = commentId?.trim();
    if (primary != null && primary.isNotEmpty) return primary;
    final fallback = originalCommentId?.trim();
    if (fallback != null && fallback.isNotEmpty) return fallback;
    return null;
  }

  /// Deletes the original comment (if it exists) and the blocked_comments
  /// record in one WriteBatch. Does not touch posts or reports.
  static Future<void> deleteFlaggedComment({
    required String blockedCommentId,
    String? commentId,
    String? originalCommentId,
    String? postId,
    String? userId,
    String? text,
  }) async {
    final db = FirebaseFirestore.instance;
    final flaggedId = blockedCommentId;
    final blockedRef = db.collection("blocked_comments").doc(flaggedId);

    DocumentReference<Map<String, dynamic>>? commentRef;
    final resolvedCommentId = resolveOriginalCommentId(
      commentId: commentId,
      originalCommentId: originalCommentId,
    );

    // ── READ: comments/{commentId} (existence check only) ────────────────
    if (resolvedCommentId != null) {
      debugPrint('Reading original comment: comments/$resolvedCommentId');
      try {
        final byId = await db.collection("comments").doc(resolvedCommentId).get();
        if (byId.exists) {
          commentRef = byId.reference;
          debugPrint(
            'Original comment exists: comments/$resolvedCommentId',
          );
        } else {
          debugPrint(
            'Original comment missing (safe): comments/$resolvedCommentId',
          );
        }
      } catch (e) {
        debugPrint(
          'FAILED reading original comment: comments/$resolvedCommentId → $e',
        );
        rethrow;
      }
    } else {
      debugPrint(
        'No commentId/originalCommentId on blocked_comments/$flaggedId; '
        'attempting lookup by postId/userId/text',
      );
    }

    // Fallback lookup for older flagged rows without commentId.
    if (commentRef == null &&
        postId != null &&
        userId != null &&
        userId != "Unknown" &&
        text != null) {
      debugPrint(
        'Querying comments by postId=$postId userId=$userId (text match)',
      );
      try {
        final snap = await db
            .collection("comments")
            .where("postId", isEqualTo: postId)
            .where("userId", isEqualTo: userId)
            .where("text", isEqualTo: text)
            .limit(1)
            .get();
        if (snap.docs.isNotEmpty) {
          commentRef = snap.docs.first.reference;
          debugPrint('Resolved via query: comments/${commentRef.id}');
        } else {
          debugPrint('Query found no matching original comment (safe)');
        }
      } catch (e) {
        debugPrint('FAILED querying original comment → $e');
        rethrow;
      }
    }

    // ── WRITE BATCH: comment delete (optional) + blocked_comments delete ─
    final batch = db.batch();

    if (commentRef != null) {
      debugPrint('Deleting original comment: comments/${commentRef.id}');
      batch.delete(commentRef);
    } else {
      debugPrint(
        'Skipping original comment delete (missing). '
        'Still deleting flagged record.',
      );
    }

    debugPrint('Deleting flagged record: blocked_comments/$flaggedId');
    batch.delete(blockedRef);

    // Intentionally NOT updating posts/{postId} or deleting reports/{id}.
    debugPrint(
      'Committing WriteBatch '
      '(comment delete: ${commentRef != null}, '
      'blocked_comments/$flaggedId delete: true)',
    );

    try {
      await batch.commit();
      debugPrint('WriteBatch committed successfully for blocked_comments/$flaggedId');
    } catch (e) {
      debugPrint(
        'FAILED WriteBatch for blocked_comments/$flaggedId '
        '(included comment: ${commentRef?.path ?? "none"}) → $e',
      );
      rethrow;
    }
  }

  // ── User reports ──────────────────────────────────────────────────────────

  static Future<void> dismissUserReport(String reportId) async {
    await FirebaseFirestore.instance.collection("reports").doc(reportId).update({
      "status": statusDismissed,
      "dismissedAt": FieldValue.serverTimestamp(),
      "dismissedBy": FirebaseAuth.instance.currentUser?.uid,
    });
  }

  static Future<void> deleteReportedComment({
    required String reportId,
    String? commentId,
    String? postId,
  }) async {
    final db = FirebaseFirestore.instance;
    final batch = db.batch();

    if (commentId != null && commentId.isNotEmpty) {
      final commentRef = db.collection("comments").doc(commentId);
      final snap = await commentRef.get();
      if (snap.exists) {
        batch.delete(commentRef);
      }
    }

    batch.update(db.collection("reports").doc(reportId), {
      "status": statusDeleted,
      "deletedAt": FieldValue.serverTimestamp(),
      "deletedBy": FirebaseAuth.instance.currentUser?.uid,
    });

    await batch.commit();
  }

  /// Confirming a report increments confirmed-violation reputation only.
  static Future<void> confirmUserReport({
    required String reportId,
    String? commentId,
    String? reportedUserId,
  }) async {
    final db = FirebaseFirestore.instance;
    final adminUid = FirebaseAuth.instance.currentUser?.uid;
    final reportRef = db.collection("reports").doc(reportId);

    String? userId = reportedUserId;
    if ((userId == null || userId.isEmpty) &&
        commentId != null &&
        commentId.isNotEmpty) {
      final comment = await db.collection("comments").doc(commentId).get();
      userId = comment.data()?['userId']?.toString();
    }

    final batch = db.batch();
    batch.update(reportRef, {
      "status": statusConfirmed,
      "confirmedAt": FieldValue.serverTimestamp(),
      "confirmedBy": adminUid,
    });

    if (userId != null && userId.isNotEmpty) {
      final userRef = db.collection("users").doc(userId);
      final userSnap = await userRef.get();
      final data = userSnap.data() ?? <String, dynamic>{};
      final rep = reputationFromData(data);
      final violations = asInt(rep['bullyingViolationCount']) + 1;
      final checked = asInt(rep['checkedContentCount']) < violations
          ? violations
          : asInt(rep['checkedContentCount']);
      final reportCount = asInt(rep['reportCount']);
      final ids = List<String>.from(
        asIntListIds(data['confirmedViolationCommentIds']),
      );
      if (commentId != null &&
          commentId.isNotEmpty &&
          !ids.contains(commentId)) {
        ids.add(commentId);
      }

      batch.set(userRef, {
        ..._reputationWriteFields(
          checked: checked,
          violations: violations,
          reportCount: reportCount,
        ),
        'confirmedViolationCommentIds': ids,
      }, SetOptions(merge: true));
    }

    await batch.commit();
  }

  // ── Warn / suspend ────────────────────────────────────────────────────────

  static Future<void> warnUser({
    required String userId,
    required String message,
    String? relatedContentId,
    String? relatedContentType,
    String? violationId,
  }) async {
    final adminUid = FirebaseAuth.instance.currentUser?.uid;
    final db = FirebaseFirestore.instance;
    final userRef = db.collection("users").doc(userId);
    final warningRef = userRef.collection("warnings").doc();

    final warningData = <String, dynamic>{
      "message": message,
      "createdAt": FieldValue.serverTimestamp(),
      "createdBy": adminUid,
      "status": "unread",
      "readAt": null,
    };
    final relatedId = relatedContentId?.trim();
    if (relatedId != null && relatedId.isNotEmpty) {
      warningData["relatedContentId"] = relatedId;
    }
    final relatedType = relatedContentType?.trim();
    if (relatedType != null && relatedType.isNotEmpty) {
      warningData["relatedContentType"] = relatedType;
    }
    final violation = violationId?.trim();
    if (violation != null && violation.isNotEmpty) {
      warningData["violationId"] = violation;
    }

    final batch = db.batch();
    batch.set(warningRef, warningData);
    batch.set(userRef, {
      "warningCount": FieldValue.increment(1),
      "lastWarningAt": FieldValue.serverTimestamp(),
      "lastWarningMessage": message,
      "lastWarnedBy": adminUid,
    }, SetOptions(merge: true));
    await batch.commit();
  }

  static Future<void> suspendUser({
    required String userId,
    required String reason,
    required String category,
    String? note,
  }) async {
    final adminUid = FirebaseAuth.instance.currentUser?.uid;
    final trimmedNote = note?.trim() ?? '';
    await FirebaseFirestore.instance.collection("users").doc(userId).set({
      "isSuspended": true,
      "suspensionReason": reason,
      "suspensionCategory": category,
      "suspensionNote": trimmedNote.isEmpty ? FieldValue.delete() : trimmedNote,
      "suspendedAt": FieldValue.serverTimestamp(),
      "suspendedBy": adminUid,
    }, SetOptions(merge: true));
  }

  static Future<void> unsuspendUser({required String userId}) async {
    await FirebaseFirestore.instance.collection("users").doc(userId).set({
      "isSuspended": false,
      "suspensionReason": FieldValue.delete(),
      "suspensionCategory": FieldValue.delete(),
      "suspensionNote": FieldValue.delete(),
      "suspendedAt": FieldValue.delete(),
      "suspendedBy": FieldValue.delete(),
    }, SetOptions(merge: true));
  }

  // ── Optional streams used by unwired admin/statistics pages ─────────────

  static Stream<QuerySnapshot<Map<String, dynamic>>> statisticsUsersStream() {
    return FirebaseFirestore.instance
        .collection("users")
        .orderBy("createdAt", descending: true)
        .limit(40)
        .snapshots();
  }

  static Stream<QuerySnapshot<Map<String, dynamic>>> statisticsPostsStream() {
    return FirebaseFirestore.instance
        .collection("posts")
        .orderBy("createdAt", descending: true)
        .limit(40)
        .snapshots();
  }

  static Stream<QuerySnapshot<Map<String, dynamic>>>
      statisticsCommentsStream() {
    return FirebaseFirestore.instance
        .collection("comments")
        .orderBy("createdAt", descending: true)
        .limit(40)
        .snapshots();
  }

  static CollectionReference<Map<String, dynamic>> _warningsRef(String userId) {
    return FirebaseFirestore.instance
        .collection("users")
        .doc(userId)
        .collection("warnings");
  }

  static Stream<QuerySnapshot<Map<String, dynamic>>> warningsStream(
    String userId,
  ) {
    return _warningsRef(userId)
        .orderBy("createdAt", descending: true)
        .snapshots();
  }

  /// Unread warnings badge for the Safety & Warnings sidebar item only.
  static Stream<int> unreadWarningsCountStream(String userId) {
    return _warningsRef(userId)
        .where("status", isEqualTo: "unread")
        .limit(100)
        .snapshots()
        .map((snap) => snap.docs.length);
  }

  static Future<List<Map<String, dynamic>>> loadConfirmedViolationsForUser({
    required String userId,
    required List<String> commentIds,
  }) async {
    if (commentIds.isEmpty) return <Map<String, dynamic>>[];
    final out = <Map<String, dynamic>>[];
    for (final id in commentIds.take(30)) {
      final snap =
          await FirebaseFirestore.instance.collection("comments").doc(id).get();
      if (!snap.exists) continue;
      final data = snap.data() ?? <String, dynamic>{};
      final text = data['text']?.toString() ?? '';
      out.add({
        'id': snap.id,
        'preview': text.isEmpty ? 'Confirmed violation' : censorText(text),
        'moderation': 'confirmed',
        'createdAt': data['createdAt'],
        ...data,
      });
    }
    return out;
  }

  static Future<void> markAllUnreadWarningsRead(String userId) async {
    final snap = await _warningsRef(userId)
        .where("status", isEqualTo: "unread")
        .limit(50)
        .get();
    if (snap.docs.isEmpty) return;
    final batch = FirebaseFirestore.instance.batch();
    for (final doc in snap.docs) {
      batch.update(doc.reference, {
        "status": "read",
        "readAt": FieldValue.serverTimestamp(),
      });
    }
    await batch.commit();
  }
}
