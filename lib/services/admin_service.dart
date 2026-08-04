import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/foundation.dart';

class AdminService {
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

  static Future<Map<String, int>> getStats() async {
    final db = FirebaseFirestore.instance;
    final users = await db.collection("users").count().get();
    final posts = await db.collection("posts").count().get();
    final comments = await db.collection("comments").count().get();
    final bullying = await db
        .collection("comments")
        .where("isBullying", isEqualTo: true)
        .count()
        .get();

    return {
      "users": users.count ?? 0,
      "posts": posts.count ?? 0,
      "comments": comments.count ?? 0,
      "bullyingComments": bullying.count ?? 0,
    };
  }

  static Stream<QuerySnapshot> flaggedCommentsStream() {
    return FirebaseFirestore.instance
        .collection("blocked_comments")
        .orderBy("createdAt", descending: true)
        .limit(50)
        .snapshots();
  }

  /// Dismiss matches current AdminPage behavior: remove the blocked record.
  static Future<void> dismissReport(String blockedCommentId) async {
    await FirebaseFirestore.instance
        .collection("blocked_comments")
        .doc(blockedCommentId)
        .delete();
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
}
