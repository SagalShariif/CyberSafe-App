import 'dart:async';



import 'package:cloud_firestore/cloud_firestore.dart';

import 'package:flutter/foundation.dart';



import '../utils/firestore_debug.dart';

import 'bullying_service.dart';



class ChatService {

  static String conversationId(String userA, String userB) {

    final sorted = [userA, userB]..sort();

    return "${sorted[0]}_${sorted[1]}";

  }



  static final CollectionReference<Map<String, dynamic>> _conversations =

      FirebaseFirestore.instance.collection("conversations");

  static final Map<String, Stream<QuerySnapshot<Map<String, dynamic>>>> _conversationsStreams =
      {};



  /// Clears cached conversation stream so a fresh query can be created.
  static void resetConversationsStream(String userId) {
    if (userId.isEmpty) return;
    _conversationsStreams.remove(userId);
    debugPrint('ChatService.resetConversationsStream: userId=$userId');
  }

  static Stream<QuerySnapshot<Map<String, dynamic>>> conversationsStream(String userId) {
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

        final unread = doc.data()["unreadCounts"] as Map<String, dynamic>? ?? {};

        total += (unread[userId] as num?)?.toInt() ?? 0;

      }

      return total;

    });

  }



  static Stream<QuerySnapshot<Map<String, dynamic>>> messagesStream(String conversationDocId) {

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

      debugPrint('ChatService.getOrCreateConversation: blocked self-message for $currentUserId');

      throw StateError('Cannot message yourself');

    }



    final stopwatch = Stopwatch()..start();

    final id = conversationId(currentUserId, otherUserId);

    final path = 'conversations/$id';

    debugPrint(

      'ChatService.getOrCreateConversation: currentUserId=$currentUserId, '

      'otherUserId=$otherUserId, conversationId=$id, path=$path',

    );



    final ref = _conversations.doc(id);

    try {

      final snap = await ref.get();



      if (!snap.exists) {

        await ref.set({

          "participantIds": [currentUserId, otherUserId],

          "participantNames": {

            currentUserId: currentUserName,

            otherUserId: otherUserName,

          },

          "lastMessage": "",

          "lastMessageSenderId": "",

          "lastMessageAt": FieldValue.serverTimestamp(),

          "unreadCounts": {

            currentUserId: 0,

            otherUserId: 0,

          },

        });

        debugPrint('ChatService.getOrCreateConversation: created $path');

      } else {

        debugPrint('ChatService.getOrCreateConversation: found existing $path');

      }

    } catch (e, st) {

      debugPrint('ChatService.getOrCreateConversation ERROR path=$path error=$e');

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

      debugPrint('ChatService.sendMessage: blocked self-message senderId=$senderId');

      return '';

    }



    final stopwatch = Stopwatch()..start();

    final db = FirebaseFirestore.instance;

    final convRef = _conversations.doc(conversationDocId);

    final messageRef = convRef.collection("messages").doc();

    final messagePath = 'conversations/$conversationDocId/messages/${messageRef.id}';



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



  static Future<void> finalizeMessageBullyingCheck({

    required String conversationDocId,

    required String messageId,

    required String text,

  }) async {

    final stopwatch = Stopwatch()..start();

    try {

      final result = await BullyingService.predict(text);

      await _conversations

          .doc(conversationDocId)

          .collection("messages")

          .doc(messageId)

          .update({

        "isBullying": result["is_bullying"] == true,

        "pendingAiCheck": false,

      });

      logOperationTiming('ChatService.finalizeMessageBullyingCheck', stopwatch);

    } catch (e) {

      debugPrint('ChatService.finalizeMessageBullyingCheck error: $e');

      await _conversations

          .doc(conversationDocId)

          .collection("messages")

          .doc(messageId)

          .update({"pendingAiCheck": false});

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

      final snap = await convRef.collection("messages")

          .where("receiverId", isEqualTo: currentUserId)

          .where("isRead", isEqualTo: false)

          .limit(50)

          .get();



      if (snap.docs.isEmpty) {

        await convRef.update({

          "unreadCounts.$currentUserId": 0,

        });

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

      debugPrint('ChatService.markMessagesRead ERROR conversationId=$conversationDocId error=$e');

      debugPrint('$st');

      rethrow;

    }

  }

}


