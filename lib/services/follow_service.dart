import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/foundation.dart';

import 'notification_service.dart';

class FollowService {
  static final Map<String, Stream<QuerySnapshot<Map<String, dynamic>>>>
  _followersStreams = {};
  static final Map<String, Stream<QuerySnapshot<Map<String, dynamic>>>>
  _followingStreams = {};

  static Stream<bool> isFollowingStream(
    String currentUserId,
    String targetUserId,
  ) {
    return FirebaseFirestore.instance
        .collection("users")
        .doc(currentUserId)
        .collection("following")
        .doc(targetUserId)
        .snapshots()
        .map((snap) => snap.exists);
  }

  static Future<void> follow({
    required String currentUserId,
    required String targetUserId,
    required String senderName,
  }) async {
    if (currentUserId == targetUserId) return;

    final db = FirebaseFirestore.instance;
    final followerRef = db
        .collection("users")
        .doc(targetUserId)
        .collection("followers")
        .doc(currentUserId);
    final followingRef = db
        .collection("users")
        .doc(currentUserId)
        .collection("following")
        .doc(targetUserId);

    final alreadyFollowing = await followingRef.get();
    if (alreadyFollowing.exists) return;

    await db.runTransaction((transaction) async {
      final followerSnap = await transaction.get(followerRef);
      if (followerSnap.exists) return;

      transaction.set(followerRef, {"createdAt": FieldValue.serverTimestamp()});
      transaction.set(followingRef, {
        "createdAt": FieldValue.serverTimestamp(),
      });
      transaction.update(db.collection("users").doc(targetUserId), {
        "followersCount": FieldValue.increment(1),
      });
      transaction.update(db.collection("users").doc(currentUserId), {
        "followingCount": FieldValue.increment(1),
      });
    });

    await NotificationService.createNotification(
      recipientId: targetUserId,
      senderId: currentUserId,
      senderName: senderName,
      type: "follow",
      message: "$senderName started following you",
      notificationId: NotificationService.followNotificationId(
        currentUserId,
        targetUserId,
      ),
      creationLocation: 'FollowService.follow',
    );
  }

  static Future<void> unfollow({
    required String currentUserId,
    required String targetUserId,
  }) async {
    if (currentUserId == targetUserId) return;

    final db = FirebaseFirestore.instance;
    final followerRef = db
        .collection("users")
        .doc(targetUserId)
        .collection("followers")
        .doc(currentUserId);
    final followingRef = db
        .collection("users")
        .doc(currentUserId)
        .collection("following")
        .doc(targetUserId);

    await db.runTransaction((transaction) async {
      final followingSnap = await transaction.get(followingRef);
      if (!followingSnap.exists) return;

      transaction.delete(followerRef);
      transaction.delete(followingRef);

      final targetSnap = await transaction.get(
        db.collection("users").doc(targetUserId),
      );
      final currentSnap = await transaction.get(
        db.collection("users").doc(currentUserId),
      );
      final targetCount =
          (targetSnap.data()?["followersCount"] as num?)?.toInt() ?? 0;
      final currentCount =
          (currentSnap.data()?["followingCount"] as num?)?.toInt() ?? 0;

      transaction.update(db.collection("users").doc(targetUserId), {
        "followersCount": targetCount > 0 ? targetCount - 1 : 0,
      });
      transaction.update(db.collection("users").doc(currentUserId), {
        "followingCount": currentCount > 0 ? currentCount - 1 : 0,
      });
    });
  }

  static Stream<QuerySnapshot<Map<String, dynamic>>> followersStream(
    String userId,
  ) {
    return _followersStreams.putIfAbsent(userId, () {
      debugPrint('FollowService.followersStream: userId=$userId');
      return FirebaseFirestore.instance
          .collection("users")
          .doc(userId)
          .collection("followers")
          .orderBy("createdAt", descending: true)
          .snapshots();
    });
  }

  static Stream<QuerySnapshot<Map<String, dynamic>>> followingStream(
    String userId,
  ) {
    return _followingStreams.putIfAbsent(userId, () {
      debugPrint('FollowService.followingStream: userId=$userId');
      return FirebaseFirestore.instance
          .collection("users")
          .doc(userId)
          .collection("following")
          .orderBy("createdAt", descending: true)
          .snapshots();
    });
  }
}
