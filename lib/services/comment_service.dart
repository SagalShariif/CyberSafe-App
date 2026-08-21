import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';

import 'package:flutter/foundation.dart';

import '../utils/firestore_debug.dart';

import 'bullying_service.dart';

import 'notification_service.dart';

import 'user_service.dart';

class CommentSuspendedException implements Exception {
  final String message;
  const CommentSuspendedException(this.message);

  @override
  String toString() => message;
}

class CommentService {
  static const int commentsLimit = 100;

  static final Map<String, Stream<QuerySnapshot<Map<String, dynamic>>>>
  _myCommentsStreams = {};

  /// Saves comment immediately; AI check runs in background via [finalizeBullyingCheck].

  static Future<String> addComment({
    required String commentId,

    required String postId,

    required String userId,

    required String text,

    bool isBullying = false,

    bool pendingAiCheck = false,

    dynamic prediction,

    dynamic confidence,

    String? postOwnerId,

    String? postText,

    String? postFileUrl,

    String? postFileType,

    String? userName,
  }) async {
    final stopwatch = Stopwatch()..start();

    final db = FirebaseFirestore.instance;

    final userDoc = await db.collection("users").doc(userId).get();
    if (UserService.isSuspendedFromData(userDoc.data())) {
      throw const CommentSuspendedException(
        'Your account is suspended. You cannot comment.',
      );
    }

    final resolvedUserName =
        userName ?? await UserService.getDisplayName(userId);

    final commentRef = db.collection("comments").doc(commentId);

    await commentRef.set({
      "postId": postId,

      "userId": userId,

      "userName": resolvedUserName,

      "text": text,

      "isBullying": isBullying,

      "pendingAiCheck": pendingAiCheck,

      "prediction": prediction,

      "confidence": confidence,

      "createdAt": FieldValue.serverTimestamp(),
    });

    await db.collection("posts").doc(postId).update({
      "commentsCount": FieldValue.increment(1),
    });

    logOperationTiming('CommentService.addComment', stopwatch);

    if (postOwnerId != null && postOwnerId != userId) {
      final excerpt = postTextExcerpt(text);
      final message = excerpt.isEmpty
          ? "$resolvedUserName commented on your post"
          : "$resolvedUserName commented on your post: $excerpt";

      unawaited(
        NotificationService.createNotification(
          recipientId: postOwnerId,
          senderId: userId,
          senderName: resolvedUserName,
          type: "comment",
          postId: postId,
          commentId: commentRef.id,
          postFileUrl: postFileUrl,
          postFileType: postFileType,
          message: message,
          notificationId: NotificationService.commentNotificationId(
            postId,
            commentRef.id,
          ),
          creationLocation: 'CommentService.addComment',
        ),
      );
    }

    return commentRef.id;
  }

  /// Runs bullying detection and updates the saved comment document.

  static Future<void> finalizeBullyingCheck({
    required String commentId,

    required String postId,

    required String userId,

    required String text,
  }) async {
    final stopwatch = Stopwatch()..start();

    try {
      final result = await BullyingService.predict(text);

      final isBullying = result["is_bullying"] == true;

      await FirebaseFirestore.instance
          .collection("comments")
          .doc(commentId)
          .update({
            "isBullying": isBullying,

            "pendingAiCheck": false,

            "prediction": result["prediction"],

            "confidence": result["confidence"],
          });

      if (isBullying) {
        await FirebaseFirestore.instance.collection("blocked_comments").add({
          "postId": postId,

          "userId": userId,

          "text": text,

          "commentId": commentId,

          "prediction": result["prediction"],

          "confidence": result["confidence"],

          "createdAt": FieldValue.serverTimestamp(),
        });
      }

      logOperationTiming('CommentService.finalizeBullyingCheck', stopwatch);
    } catch (e) {
      debugPrint('CommentService.finalizeBullyingCheck error: $e');

      await FirebaseFirestore.instance
          .collection("comments")
          .doc(commentId)
          .update({"pendingAiCheck": false});
    }
  }

  static Stream<QuerySnapshot<Map<String, dynamic>>> commentsForPost(
    String postId,
  ) {
    return FirebaseFirestore.instance
        .collection("comments")
        .where("postId", isEqualTo: postId)
        .orderBy("createdAt", descending: true)
        .limit(commentsLimit)
        .snapshots();
  }

  static Stream<QuerySnapshot<Map<String, dynamic>>> myCommentsStream(
    String userId,
  ) {
    return _myCommentsStreams.putIfAbsent(userId, () {
      debugPrint('CommentService.myCommentsStream: userId=$userId');
      return FirebaseFirestore.instance
          .collection("comments")
          .where("userId", isEqualTo: userId)
          .orderBy("createdAt", descending: true)
          .limit(50)
          .snapshots();
    });
  }
}
