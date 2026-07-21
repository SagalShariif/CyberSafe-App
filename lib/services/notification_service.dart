import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/foundation.dart';

import '../utils/firestore_debug.dart';
import 'auth_service.dart';

class NotificationService {
  static const Set<String> socialTypes = {'like', 'comment', 'follow'};

  static CollectionReference<Map<String, dynamic>> _notificationsRef(
    String userId,
  ) => FirebaseFirestore.instance
      .collection("users")
      .doc(userId)
      .collection("notifications");

  static String likeNotificationId(String postId, String actorId) =>
      'like_${postId}_$actorId';

  static String commentNotificationId(String postId, String commentId) =>
      'comment_${postId}_$commentId';

  static String followNotificationId(String actorId, String recipientId) =>
      'follow_${actorId}_$recipientId';

  static String? actorIdFrom(Map<String, dynamic> data) {
    final actor = data['actorId']?.toString();
    if (actor != null && actor.isNotEmpty) return actor;
    return data['senderId']?.toString();
  }

  static bool isDisplayableSocialNotification(
    Map<String, dynamic> data,
    String recipientUserId,
  ) {
    final type = data['type']?.toString() ?? '';
    if (!socialTypes.contains(type)) return false;

    final actorId = actorIdFrom(data);
    if (actorId == null || actorId.isEmpty) return false;

    final recipientId = data['recipientId']?.toString() ?? recipientUserId;
    if (actorId == recipientId) return false;

    if (type == 'like' || type == 'comment') {
      final postId = data['postId']?.toString();
      if (postId == null || postId.isEmpty) return false;
    }

    if (type == 'comment') {
      final commentId = data['commentId']?.toString();
      if (commentId == null || commentId.isEmpty) return false;
    }

    final message = data['message']?.toString();
    if (message == null || message.trim().isEmpty) return false;

    return true;
  }

  static String dedupeKey(
    Map<String, dynamic> data,
    String docId,
    String recipientUserId,
  ) {
    final type = data['type']?.toString() ?? '';
    final actorId = actorIdFrom(data) ?? '';
    final postId = data['postId']?.toString() ?? '';
    final commentId = data['commentId']?.toString() ?? '';
    final recipientId = data['recipientId']?.toString() ?? recipientUserId;

    switch (type) {
      case 'like':
        return likeNotificationId(postId, actorId);
      case 'comment':
        return commentNotificationId(postId, commentId);
      case 'follow':
        return followNotificationId(actorId, recipientId);
      default:
        return docId;
    }
  }

  static List<QueryDocumentSnapshot<Map<String, dynamic>>>
  filterAndDedupeNotifications(
    List<QueryDocumentSnapshot<Map<String, dynamic>>> docs,
    String recipientUserId,
  ) {
    final grouped =
        <String, List<QueryDocumentSnapshot<Map<String, dynamic>>>>{};

    for (final doc in docs) {
      final data = doc.data();
      if (!isDisplayableSocialNotification(data, recipientUserId)) continue;

      final key = dedupeKey(data, doc.id, recipientUserId);
      grouped.putIfAbsent(key, () => []).add(doc);
    }

    final result = <QueryDocumentSnapshot<Map<String, dynamic>>>[];
    for (final entry in grouped.entries) {
      final key = entry.key;
      final group = entry.value;
      final deterministic = group.where((doc) => doc.id == key);
      result.add(deterministic.isNotEmpty ? deterministic.first : group.first);
    }

    result.sort((a, b) {
      final aTs = a.data()['createdAt'];
      final bTs = b.data()['createdAt'];
      if (aTs is Timestamp && bTs is Timestamp) {
        return bTs.compareTo(aTs);
      }
      return 0;
    });

    return result;
  }

  static Future<void> createNotification({
    required String recipientId,
    required String senderId,
    required String senderName,
    required String type,
    String? postId,
    String? commentId,
    String? conversationId,
    String? postText,
    String? postFileUrl,
    String? postFileType,
    required String message,
    required String notificationId,
    required String creationLocation,
  }) async {
    if (recipientId == senderId) {
      debugPrint(
        'NotificationService.createNotification: skipped self-notification '
        'location=$creationLocation type=$type actorId=$senderId '
        'recipientId=$recipientId postId=$postId docId=$notificationId',
      );
      return;
    }

    final path = 'users/$recipientId/notifications/$notificationId';

    debugPrint(
      'NotificationService.createNotification: location=$creationLocation '
      'type=$type actorId=$senderId recipientId=$recipientId postId=$postId '
      'docId=$notificationId path=$path',
    );

    final data = <String, dynamic>{
      "recipientId": recipientId,
      "senderId": senderId,
      "actorId": senderId,
      "senderName": senderName,
      "type": type,
      "postId": postId,
      "commentId": commentId,
      "conversationId": conversationId,
      "postText": postText,
      "postFileUrl": postFileUrl,
      "postFileType": postFileType,
      "message": message,
      "isRead": false,
      "createdAt": FieldValue.serverTimestamp(),
    };

    final stopwatch = Stopwatch()..start();
    try {
      await _notificationsRef(recipientId).doc(notificationId).set(data);
      logOperationTiming('NotificationService.createNotification', stopwatch);
      debugPrint(
        'NotificationService.createNotification: success location=$creationLocation '
        'docId=$notificationId path=$path',
      );
    } catch (e, st) {
      debugPrint(
        'NotificationService.createNotification ERROR location=$creationLocation '
        'docId=$notificationId path=$path error=$e',
      );
      debugPrint('$st');
      rethrow;
    }
  }

  static Stream<QuerySnapshot<Map<String, dynamic>>> notificationsStream(
    String userId,
  ) {
    debugPrint(
      'NotificationService.notificationsStream: currentUserId=$userId',
    );
    return _notificationsRef(
      userId,
    ).orderBy("createdAt", descending: true).limit(100).snapshots();
  }

  static Stream<int> unreadCountStream(String userId) {
    return _notificationsRef(
      userId,
    ).where("isRead", isEqualTo: false).limit(100).snapshots().map((snap) {
      return filterAndDedupeNotifications(
        snap.docs,
        userId,
      ).where((doc) => doc.data()['isRead'] != true).length;
    });
  }

  static Future<void> deleteNotification({
    required String recipientId,
    required String notificationId,
    String? creationLocation,
  }) async {
    if (recipientId.isEmpty || notificationId.isEmpty) return;
    final path = 'users/$recipientId/notifications/$notificationId';
    debugPrint(
      'NotificationService.deleteNotification: location=${creationLocation ?? "unknown"} '
      'docId=$notificationId path=$path',
    );
    try {
      await _notificationsRef(recipientId).doc(notificationId).delete();
      debugPrint(
        'NotificationService.deleteNotification: success docId=$notificationId path=$path',
      );
    } catch (e, st) {
      debugPrint(
        'NotificationService.deleteNotification ERROR path=$path error=$e',
      );
      debugPrint('$st');
    }
  }

  static Future<void> markAsRead(String userId, String notificationId) async {
    await _notificationsRef(
      userId,
    ).doc(notificationId).update({"isRead": true});
  }

  static Future<void> markAllAsRead(String userId) async {
    final snap = await _notificationsRef(
      userId,
    ).where("isRead", isEqualTo: false).limit(100).get();
    if (snap.docs.isEmpty) return;

    final batch = FirebaseFirestore.instance.batch();
    for (final doc in snap.docs) {
      if (!isDisplayableSocialNotification(doc.data(), userId)) continue;
      batch.update(doc.reference, {"isRead": true});
    }
    await batch.commit();
  }

  static Future<String> getSenderName(String userId) async {
    final doc = await FirebaseFirestore.instance
        .collection("users")
        .doc(userId)
        .get();
    return doc.data()?["fullName"] ?? doc.data()?["username"] ?? "Unknown User";
  }

  static String? currentUserId() => AuthService.currentUserId;

  /// One-time cleanup for invalid/duplicate social notifications in
  /// `users/{userId}/notifications` only. Does not touch chats/messages.
  static Future<NotificationCleanupResult> cleanupSocialNotifications(
    String userId,
  ) async {
    if (userId.isEmpty) {
      return const NotificationCleanupResult(
        invalidRemoved: 0,
        duplicatesRemoved: 0,
        totalScanned: 0,
      );
    }

    debugPrint(
      'NotificationService.cleanupSocialNotifications: starting userId=$userId',
    );

    final snap = await _notificationsRef(userId).get();
    final totalScanned = snap.docs.length;

    final toDelete = <DocumentReference<Map<String, dynamic>>>{};
    var invalidRemoved = 0;
    var duplicatesRemoved = 0;

    final likeGroups =
        <
          String,
          List<
            ({DocumentReference<Map<String, dynamic>> ref, DateTime? createdAt})
          >
        >{};

    for (final doc in snap.docs) {
      final data = doc.data();
      final type = data['type']?.toString() ?? '';
      final recipientId = data['recipientId']?.toString() ?? userId;
      final senderId = data['senderId']?.toString() ?? '';
      final actorId = actorIdFrom(data) ?? '';

      if (type == 'message' || type == 'chat') {
        toDelete.add(doc.reference);
        invalidRemoved++;
        continue;
      }

      if ((actorId.isNotEmpty && actorId == recipientId) ||
          (senderId.isNotEmpty && senderId == recipientId)) {
        toDelete.add(doc.reference);
        invalidRemoved++;
        continue;
      }

      if (type == 'like') {
        final postId = data['postId']?.toString() ?? '';
        if (postId.isNotEmpty && actorId.isNotEmpty) {
          final key = '$actorId|$recipientId|$postId';
          final createdAtRaw = data['createdAt'];
          final createdAt = createdAtRaw is Timestamp
              ? createdAtRaw.toDate()
              : null;
          likeGroups.putIfAbsent(key, () => []).add((
            ref: doc.reference,
            createdAt: createdAt,
          ));
        }
      }
    }

    for (final group in likeGroups.values) {
      if (group.length <= 1) continue;

      group.sort((a, b) {
        final aTime = a.createdAt ?? DateTime.fromMillisecondsSinceEpoch(0);
        final bTime = b.createdAt ?? DateTime.fromMillisecondsSinceEpoch(0);
        return bTime.compareTo(aTime);
      });

      for (var i = 1; i < group.length; i++) {
        if (toDelete.add(group[i].ref)) {
          duplicatesRemoved++;
        }
      }
    }

    await _batchDeleteNotifications(toDelete.toList());

    debugPrint(
      'NotificationService.cleanupSocialNotifications: done '
      'totalScanned=$totalScanned invalidRemoved=$invalidRemoved '
      'duplicatesRemoved=$duplicatesRemoved',
    );

    return NotificationCleanupResult(
      invalidRemoved: invalidRemoved,
      duplicatesRemoved: duplicatesRemoved,
      totalScanned: totalScanned,
    );
  }

  static Future<void> _batchDeleteNotifications(
    List<DocumentReference<Map<String, dynamic>>> refs,
  ) async {
    const batchLimit = 500;
    for (var i = 0; i < refs.length; i += batchLimit) {
      final batch = FirebaseFirestore.instance.batch();
      for (final ref in refs.skip(i).take(batchLimit)) {
        batch.delete(ref);
      }
      await batch.commit();
    }
  }
}

class NotificationCleanupResult {
  final int invalidRemoved;
  final int duplicatesRemoved;
  final int totalScanned;

  const NotificationCleanupResult({
    required this.invalidRemoved,
    required this.duplicatesRemoved,
    required this.totalScanned,
  });

  int get totalRemoved => invalidRemoved + duplicatesRemoved;
}
