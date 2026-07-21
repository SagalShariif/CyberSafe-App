import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/foundation.dart';

import '../utils/firestore_debug.dart';

import 'notification_service.dart';

class LikeService {
  static final Map<String, Stream<QuerySnapshot<Map<String, dynamic>>>>
  _likedPostsStreams = {};

  static CollectionReference<Map<String, dynamic>> _likesRef(String postId) =>
      FirebaseFirestore.instance
          .collection("posts")
          .doc(postId)
          .collection("likes");

  static Stream<bool> isLikedStream(String postId, String userId) {
    return _likesRef(postId).doc(userId).snapshots().map((snap) => snap.exists);
  }

  static Stream<int> likesCountStream(String postId) {
    return FirebaseFirestore.instance
        .collection("posts")
        .doc(postId)
        .snapshots()
        .map((snap) => (snap.data()?["likesCount"] as num?)?.toInt() ?? 0);
  }

  static Stream<QuerySnapshot<Map<String, dynamic>>> likersStream(
    String postId,
  ) {
    return _likesRef(
      postId,
    ).orderBy("createdAt", descending: true).limit(100).snapshots();
  }

  static Stream<QuerySnapshot<Map<String, dynamic>>> likedPostsStream(
    String userId,
  ) {
    return _likedPostsStreams.putIfAbsent(userId, () {
      debugPrint('LikeService.likedPostsStream: userId=$userId');
      return FirebaseFirestore.instance
          .collectionGroup("likes")
          .where("userId", isEqualTo: userId)
          .orderBy("createdAt", descending: true)
          .limit(50)
          .snapshots();
    });
  }

  static Future<void> toggleLike({
    required String postId,

    required String userId,

    required String senderName,

    String? postOwnerId,

    String? postText,

    String? postFileUrl,

    String? postFileType,
  }) async {
    final stopwatch = Stopwatch()..start();

    final db = FirebaseFirestore.instance;

    final postRef = db.collection("posts").doc(postId);

    final likeRef = _likesRef(postId).doc(userId);

    var liked = false;

    await db.runTransaction((transaction) async {
      final likeSnap = await transaction.get(likeRef);

      final postSnap = await transaction.get(postRef);

      final currentCount =
          (postSnap.data()?["likesCount"] as num?)?.toInt() ?? 0;

      if (likeSnap.exists) {
        liked = false;

        transaction.delete(likeRef);

        transaction.update(postRef, {
          "likesCount": currentCount > 0 ? currentCount - 1 : 0,

          "likes": currentCount > 0 ? currentCount - 1 : 0,

          "likedBy": FieldValue.arrayRemove([userId]),
        });
      } else {
        liked = true;

        transaction.set(likeRef, {
          "userId": userId,

          "createdAt": FieldValue.serverTimestamp(),
        });

        transaction.update(postRef, {
          "likesCount": currentCount + 1,

          "likes": currentCount + 1,

          "likedBy": FieldValue.arrayUnion([userId]),
        });
      }
    });

    logOperationTiming('LikeService.toggleLike transaction', stopwatch);

    final notificationId = NotificationService.likeNotificationId(
      postId,
      userId,
    );

    if (postOwnerId != null && postOwnerId != userId) {
      if (liked) {
        unawaited(
          NotificationService.createNotification(
            recipientId: postOwnerId,
            senderId: userId,
            senderName: senderName,
            type: "like",
            postId: postId,
            postFileUrl: postFileUrl,
            postFileType: postFileType,
            message: "$senderName liked your post",
            notificationId: notificationId,
            creationLocation: 'LikeService.toggleLike',
          ),
        );
      } else {
        unawaited(
          NotificationService.deleteNotification(
            recipientId: postOwnerId,
            notificationId: notificationId,
            creationLocation: 'LikeService.toggleLike',
          ),
        );
      }
    }
  }
}
