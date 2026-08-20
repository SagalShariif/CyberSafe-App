import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';

import 'package:flutter/foundation.dart';

import '../utils/firestore_debug.dart';
import '../utils/local_file_helper.dart';

import 'bullying_service.dart';
import 'friend_request_service.dart';
import 'supabase_storage_service.dart';

class ChatService {
  static String conversationId(String userA, String userB) {
    final sorted = [userA, userB]..sort();

    return "${sorted[0]}_${sorted[1]}";
  }

  /// Requires an accepted friendship before creating or sending messages.
  static Future<void> _requireFriendship(
    String userIdA,
    String userIdB,
  ) async {
    final friends = await FriendRequestService.checkFriendshipOrThrow(
      userIdA,
      userIdB,
    );
    if (!friends) {
      throw StateError(
        'You must be friends before you can message this user.',
      );
    }
  }

  static final CollectionReference<Map<String, dynamic>> _conversations =
      FirebaseFirestore.instance.collection("conversations");

  static final Map<String, Stream<QuerySnapshot<Map<String, dynamic>>>>
  _conversationsStreams = {};

  /// Clears cached conversation stream so a fresh query can be created.
  static void resetConversationsStream(String userId) {
    if (userId.isEmpty) return;
    _conversationsStreams.remove(userId);
    debugPrint('ChatService.resetConversationsStream: userId=$userId');
  }

  static Stream<QuerySnapshot<Map<String, dynamic>>> conversationsStream(
    String userId,
  ) {
    if (userId.isEmpty) {
      debugPrint('ChatService.conversationsStream: rejected empty userId');
      return const Stream<QuerySnapshot<Map<String, dynamic>>>.empty();
    }

    return _conversationsStreams.putIfAbsent(userId, () {
      debugPrint(
        'ChatService.conversationsStream: creating fresh query for userId=$userId',
      );

      return _conversations
          .where("participantIds", arrayContains: userId)
          .orderBy("lastMessageAt", descending: true)
          .limit(50)
          .snapshots();
    });
  }

  static Stream<int> totalUnreadStream(String userId) {
    return conversationsStream(userId).map((snap) {
      var total = 0;

      for (final doc in snap.docs) {
        final unread =
            doc.data()["unreadCounts"] as Map<String, dynamic>? ?? {};

        total += (unread[userId] as num?)?.toInt() ?? 0;
      }

      return total;
    });
  }

  static Stream<QuerySnapshot<Map<String, dynamic>>> messagesStream(
    String conversationDocId,
  ) {
    debugPrint('ChatService.messagesStream: conversationId=$conversationDocId');

    return _conversations
        .doc(conversationDocId)
        .collection("messages")
        .orderBy("createdAt", descending: false)
        .limit(200)
        .snapshots();
  }

  static Future<String> getOrCreateConversation({
    required String currentUserId,

    required String otherUserId,

    required String currentUserName,

    required String otherUserName,
  }) async {
    if (currentUserId == otherUserId) {
      debugPrint(
        'ChatService.getOrCreateConversation: blocked self-message for $currentUserId',
      );

      throw StateError('Cannot message yourself');
    }

    final stopwatch = Stopwatch()..start();

    final id = conversationId(currentUserId, otherUserId);
    final friendshipId = FriendRequestService.pairId(currentUserId, otherUserId);
    final path = 'conversations/$id';
    final friendshipPath = 'friendships/$friendshipId';

    debugPrint(
      'ChatService.getOrCreateConversation: currentUserId=$currentUserId, '
      'otherUserId=$otherUserId, conversationId=$id, path=$path, '
      'friendshipId=$friendshipId, friendshipPath=$friendshipPath',
    );

    final ref = _conversations.doc(id);

    try {
      // Confirm friendship first (fail closed). Do NOT get() a possibly
      // nonexistent conversation — that read is denied when resource is null.
      final friendshipSnap =
          await FriendRequestService.friendshipRef(currentUserId, otherUserId)
              .get();
      debugPrint(
        'ChatService.getOrCreateConversation: friendshipExists=${friendshipSnap.exists} '
        'friendshipPath=$friendshipPath',
      );
      if (!friendshipSnap.exists) {
        throw StateError(
          'You must be friends before you can message this user.',
        );
      }

      // Create shell if missing, or refresh participant fields if present.
      // Merge ONLY identity fields so lastMessage / lastMessageAt / unreadCounts
      // on existing conversations are never overwritten.
      debugPrint(
        'ChatService.getOrCreateConversation: operation=conversations.set(merge) '
        'path=$path',
      );
      await ref.set(
        {
          'participantIds': [currentUserId, otherUserId],
          'participantNames': {
            currentUserId: currentUserName,
            otherUserId: otherUserName,
          },
        },
        SetOptions(merge: true),
      );

      debugPrint(
        'ChatService.getOrCreateConversation: ensured conversation $path',
      );
    } catch (e, st) {
      debugPrint(
        'ChatService.getOrCreateConversation ERROR path=$path '
        'friendshipPath=$friendshipPath error=$e',
      );

      debugPrint('$st');

      rethrow;
    }

    logOperationTiming('ChatService.getOrCreateConversation', stopwatch);

    return id;
  }

  /// Saves message to Firestore immediately; AI check runs in background.

  static Future<String> sendMessage({
    required String conversationDocId,

    required String senderId,

    required String receiverId,

    required String text,

    bool isBullying = false,

    bool pendingAiCheck = false,

    String? senderName,
  }) async {
    if (senderId == receiverId) {
      debugPrint(
        'ChatService.sendMessage: blocked self-message senderId=$senderId',
      );

      return '';
    }

    await _requireFriendship(senderId, receiverId);

    final stopwatch = Stopwatch()..start();

    final db = FirebaseFirestore.instance;

    final convRef = _conversations.doc(conversationDocId);

    final messageRef = convRef.collection("messages").doc();

    final messagePath =
        'conversations/$conversationDocId/messages/${messageRef.id}';

    debugPrint(
      'ChatService.sendMessage: currentUserId=$senderId, receiverId=$receiverId, '
      'conversationId=$conversationDocId, path=$messagePath',
    );

    try {
      await db.runTransaction((transaction) async {
        final convSnap = await transaction.get(convRef);

        final unread = Map<String, dynamic>.from(
          convSnap.data()?["unreadCounts"] as Map<String, dynamic>? ?? {},
        );

        unread[receiverId] = ((unread[receiverId] as num?)?.toInt() ?? 0) + 1;

        transaction.set(messageRef, {
          "conversationId": conversationDocId,

          "type": "text",

          "senderId": senderId,

          "receiverId": receiverId,

          "text": text,

          "createdAt": FieldValue.serverTimestamp(),

          "isRead": false,

          "isBullying": isBullying,

          "pendingAiCheck": pendingAiCheck,
        });

        transaction.update(convRef, {
          "lastMessage": text,

          "lastMessageSenderId": senderId,

          "lastMessageAt": FieldValue.serverTimestamp(),

          "lastMessageId": messageRef.id,

          "lastMessageIsBullying": false,

          "unreadCounts": unread,
        });
      });

      debugPrint('ChatService.sendMessage: success path=$messagePath');
    } catch (e, st) {
      debugPrint('ChatService.sendMessage ERROR path=$messagePath error=$e');

      debugPrint('$st');

      rethrow;
    }

    logOperationTiming('ChatService.sendMessage transaction', stopwatch);

    return messageRef.id;
  }

  /// Sends a structured shared-post message; reuses [conversationDocId].
  static Future<String> sendSharedPostMessage({
    required String conversationDocId,
    required String senderId,
    required String receiverId,
    required String postId,
    required String sharedBy,
    String? textPreview,
    String? mediaUrl,
    String? mediaType,
    String? authorId,
    String? authorName,
  }) async {
    if (senderId == receiverId) {
      debugPrint(
        'ChatService.sendSharedPostMessage: blocked self-message senderId=$senderId',
      );
      return '';
    }

    await _requireFriendship(senderId, receiverId);

    final stopwatch = Stopwatch()..start();
    final db = FirebaseFirestore.instance;
    final convRef = _conversations.doc(conversationDocId);
    final messageRef = convRef.collection("messages").doc();
    final previewText = (textPreview ?? '').trim();
    final lastMessage = previewText.isNotEmpty
        ? (previewText.length > 80
              ? 'Shared a post: ${previewText.substring(0, 80)}…'
              : 'Shared a post: $previewText')
        : 'Shared a post';

    try {
      await db.runTransaction((transaction) async {
        final convSnap = await transaction.get(convRef);
        final unread = Map<String, dynamic>.from(
          convSnap.data()?["unreadCounts"] as Map<String, dynamic>? ?? {},
        );
        unread[receiverId] = ((unread[receiverId] as num?)?.toInt() ?? 0) + 1;

        transaction.set(messageRef, {
          "conversationId": conversationDocId,
          "type": "shared_post",
          "senderId": senderId,
          "receiverId": receiverId,
          "postId": postId,
          "sharedBy": sharedBy,
          "text": lastMessage,
          "textPreview": previewText,
          if (mediaUrl != null && mediaUrl.isNotEmpty) "mediaUrl": mediaUrl,
          if (mediaType != null && mediaType.isNotEmpty) "mediaType": mediaType,
          if (authorId != null && authorId.isNotEmpty) "authorId": authorId,
          if (authorName != null && authorName.isNotEmpty)
            "authorName": authorName,
          "createdAt": FieldValue.serverTimestamp(),
          "isRead": false,
        });

        transaction.update(convRef, {
          "lastMessage": lastMessage,
          "lastMessageSenderId": senderId,
          "lastMessageAt": FieldValue.serverTimestamp(),
          "lastMessageId": messageRef.id,
          "lastMessageIsBullying": false,
          "unreadCounts": unread,
        });
      });
    } catch (e, st) {
      debugPrint('ChatService.sendSharedPostMessage ERROR: $e');
      debugPrint('$st');
      rethrow;
    }

    logOperationTiming('ChatService.sendSharedPostMessage', stopwatch);
    return messageRef.id;
  }

  static const String voiceLastMessagePreview = 'Voice message';

  /// Uploads voice audio to Supabase, persists a Firestore voice message,
  /// and updates the conversation preview. Cleans up on failure.
  static Future<String> sendVoiceMessage({
    required String conversationDocId,
    required String senderId,
    required String receiverId,
    required String localAudioPath,
    required int durationMs,
  }) async {
    if (senderId == receiverId) {
      debugPrint(
        'ChatService.sendVoiceMessage: blocked self-message senderId=$senderId',
      );
      return '';
    }

    if (durationMs <= 0) {
      debugPrint('ChatService.sendVoiceMessage: rejected zero-duration audio');
      return '';
    }

    await _requireFriendship(senderId, receiverId);

    final stopwatch = Stopwatch()..start();
    final db = FirebaseFirestore.instance;
    final convRef = _conversations.doc(conversationDocId);
    final messageRef = convRef.collection('messages').doc();
    final messageId = messageRef.id;
    final messagePath = 'conversations/$conversationDocId/messages/$messageId';

    debugPrint(
      'ChatService.sendVoiceMessage: senderId=$senderId receiverId=$receiverId '
      'conversationId=$conversationDocId path=$messagePath durationMs=$durationMs',
    );

    String? uploadedStoragePath;

    try {
      final bytes = await readLocalFileBytes(localAudioPath);
      final upload = await SupabaseStorageService.instance.uploadVoiceMessage(
        conversationId: conversationDocId,
        messageId: messageId,
        bytes: bytes,
        firebaseUserId: senderId,
      );
      uploadedStoragePath = upload.storagePath;

      await db.runTransaction((transaction) async {
        final convSnap = await transaction.get(convRef);

        final unread = Map<String, dynamic>.from(
          convSnap.data()?['unreadCounts'] as Map<String, dynamic>? ?? {},
        );

        unread[receiverId] = ((unread[receiverId] as num?)?.toInt() ?? 0) + 1;

        transaction.set(messageRef, {
          'conversationId': conversationDocId,
          'type': 'voice',
          'senderId': senderId,
          'receiverId': receiverId,
          'text': '',
          'audioUrl': upload.signedUrl,
          'audioStoragePath': upload.storagePath,
          'durationMs': durationMs,
          'createdAt': FieldValue.serverTimestamp(),
          'isRead': false,
        });

        transaction.update(convRef, {
          'lastMessage': voiceLastMessagePreview,
          'lastMessageSenderId': senderId,
          'lastMessageAt': FieldValue.serverTimestamp(),
          'lastMessageId': messageRef.id,
          'lastMessageIsBullying': false,
          'unreadCounts': unread,
        });
      });

      debugPrint('ChatService.sendVoiceMessage: success path=$messagePath');
    } catch (e, st) {
      debugPrint(
        'ChatService.sendVoiceMessage ERROR path=$messagePath error=$e',
      );
      debugPrint('$st');

      if (uploadedStoragePath != null) {
        await SupabaseStorageService.instance.deleteVoiceMessage(
          audioStoragePath: uploadedStoragePath,
        );
      }

      rethrow;
    } finally {
      await deleteLocalFile(localAudioPath);
    }

    logOperationTiming('ChatService.sendVoiceMessage', stopwatch);
    return messageId;
  }

  static Future<void> deleteVoiceMessage({
    required String conversationDocId,
    required String messageId,
    required String currentUserId,
    String? audioUrl,
    String? audioStoragePath,
  }) async {
    final messageRef = _conversations
        .doc(conversationDocId)
        .collection('messages')
        .doc(messageId);

    final snap = await messageRef.get();
    if (!snap.exists) return;

    final data = snap.data() ?? {};
    if (data['senderId']?.toString() != currentUserId) {
      throw StateError('You can only delete your own voice messages.');
    }
    if (data['type']?.toString() != 'voice') {
      throw StateError('Only voice messages can be deleted with this action.');
    }

    await SupabaseStorageService.instance.deleteVoiceMessage(
      audioUrl: audioUrl ?? data['audioUrl']?.toString(),
      audioStoragePath:
          audioStoragePath ?? data['audioStoragePath']?.toString(),
    );

    await messageRef.delete();
    debugPrint(
      'ChatService.deleteVoiceMessage: deleted messageId=$messageId '
      'conversationId=$conversationDocId',
    );
  }

  static bool _isCurrentLastMessage({
    required Map<String, dynamic>? convData,
    required String messageId,
    required String text,
  }) {
    if (convData == null) return false;

    final lastMessageId = convData["lastMessageId"]?.toString() ?? "";
    if (lastMessageId.isNotEmpty) {
      return lastMessageId == messageId;
    }

    // Older conversation docs had no lastMessageId. Only update the preview
    // if the stored lastMessage text still matches this message.
    return convData["lastMessage"]?.toString() == text;
  }

  static Future<void> finalizeMessageBullyingCheck({
    required String conversationDocId,

    required String messageId,

    required String text,
  }) async {
    final stopwatch = Stopwatch()..start();
    final convRef = _conversations.doc(conversationDocId);
    final messageRef = convRef.collection("messages").doc(messageId);

    try {
      final result = await BullyingService.predict(text);
      final isBullying = result["is_bullying"] == true;

      await FirebaseFirestore.instance.runTransaction((transaction) async {
        final convSnap = await transaction.get(convRef);
        final msgSnap = await transaction.get(messageRef);

        if (!msgSnap.exists) return;

        transaction.update(messageRef, {
          "isBullying": isBullying,
          "pendingAiCheck": false,
        });

        if (_isCurrentLastMessage(
          convData: convSnap.data(),
          messageId: messageId,
          text: text,
        )) {
          transaction.update(convRef, {
            "lastMessageIsBullying": isBullying,
          });
        }
      });

      logOperationTiming('ChatService.finalizeMessageBullyingCheck', stopwatch);
    } catch (e) {
      debugPrint('ChatService.finalizeMessageBullyingCheck error: $e');

      await messageRef.update({"pendingAiCheck": false});
    }
  }

  static Future<void> markMessagesRead({
    required String conversationDocId,

    required String currentUserId,
  }) async {
    debugPrint(
      'ChatService.markMessagesRead: currentUserId=$currentUserId, '
      'conversationId=$conversationDocId',
    );

    final stopwatch = Stopwatch()..start();

    final db = FirebaseFirestore.instance;

    final convRef = _conversations.doc(conversationDocId);

    try {
      final snap = await convRef
          .collection("messages")
          .where("receiverId", isEqualTo: currentUserId)
          .where("isRead", isEqualTo: false)
          .limit(50)
          .get();

      if (snap.docs.isEmpty) {
        await convRef.update({"unreadCounts.$currentUserId": 0});

        logOperationTiming('ChatService.markMessagesRead', stopwatch);

        return;
      }

      final batch = db.batch();

      for (final doc in snap.docs) {
        batch.update(doc.reference, {"isRead": true});
      }

      batch.update(convRef, {"unreadCounts.$currentUserId": 0});

      await batch.commit();

      logOperationTiming('ChatService.markMessagesRead', stopwatch);
    } catch (e, st) {
      debugPrint(
        'ChatService.markMessagesRead ERROR conversationId=$conversationDocId error=$e',
      );

      debugPrint('$st');

      rethrow;
    }
  }
}
