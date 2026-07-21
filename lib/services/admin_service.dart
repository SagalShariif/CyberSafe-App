import 'package:cloud_firestore/cloud_firestore.dart';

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

  static Future<void> dismissReport(String blockedCommentId) async {
    await FirebaseFirestore.instance
        .collection("blocked_comments")
        .doc(blockedCommentId)
        .delete();
  }

  static Future<void> deleteFlaggedComment({
    required String blockedCommentId,
    String? postId,
    String? userId,
    String? text,
  }) async {
    if (postId != null && userId != null && text != null) {
      final snap = await FirebaseFirestore.instance
          .collection("comments")
          .where("postId", isEqualTo: postId)
          .where("userId", isEqualTo: userId)
          .where("text", isEqualTo: text)
          .limit(1)
          .get();

      if (snap.docs.isNotEmpty) {
        await snap.docs.first.reference.delete();
        await FirebaseFirestore.instance.collection("posts").doc(postId).update(
          {"commentsCount": FieldValue.increment(-1)},
        );
      }
    }
    await dismissReport(blockedCommentId);
  }

  static Future<void> revealFlaggedComment(String blockedCommentId) async {
    await FirebaseFirestore.instance
        .collection("blocked_comments")
        .doc(blockedCommentId)
        .update({"revealed": true});
  }
}
