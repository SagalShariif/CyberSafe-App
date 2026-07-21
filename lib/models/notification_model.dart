import 'package:cloud_firestore/cloud_firestore.dart';

class NotificationModel {
  final String id;
  final String recipientId;
  final String senderId;
  final String senderName;
  final String type;
  final String message;
  final bool isRead;
  final String? postId;
  final String? commentId;
  final String? conversationId;
  final DateTime? createdAt;

  const NotificationModel({
    required this.id,
    required this.recipientId,
    required this.senderId,
    required this.senderName,
    required this.type,
    required this.message,
    this.isRead = false,
    this.postId,
    this.commentId,
    this.conversationId,
    this.createdAt,
  });

  factory NotificationModel.fromFirestore(DocumentSnapshot doc) {
    final data = doc.data() as Map<String, dynamic>? ?? {};
    final createdAt = data["createdAt"];
    return NotificationModel(
      id: doc.id,
      recipientId: data["recipientId"]?.toString() ?? "",
      senderId: data["senderId"]?.toString() ?? "",
      senderName: data["senderName"]?.toString() ?? "",
      type: data["type"]?.toString() ?? "",
      message: data["message"]?.toString() ?? "",
      isRead: data["isRead"] == true,
      postId: data["postId"]?.toString(),
      commentId: data["commentId"]?.toString(),
      conversationId: data["conversationId"]?.toString(),
      createdAt: createdAt is Timestamp ? createdAt.toDate() : null,
    );
  }
}
