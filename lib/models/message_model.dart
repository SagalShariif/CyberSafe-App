import 'package:cloud_firestore/cloud_firestore.dart';

class MessageModel {
  final String id;
  final String senderId;
  final String receiverId;
  final String text;
  final bool isRead;
  final bool isBullying;
  final DateTime? createdAt;

  const MessageModel({
    required this.id,
    required this.senderId,
    required this.receiverId,
    required this.text,
    this.isRead = false,
    this.isBullying = false,
    this.createdAt,
  });

  factory MessageModel.fromFirestore(DocumentSnapshot doc) {
    final data = doc.data() as Map<String, dynamic>? ?? {};
    final createdAt = data["createdAt"];
    return MessageModel(
      id: doc.id,
      senderId: data["senderId"]?.toString() ?? "",
      receiverId: data["receiverId"]?.toString() ?? "",
      text: data["text"]?.toString() ?? "",
      isRead: data["isRead"] == true,
      isBullying: data["isBullying"] == true,
      createdAt: createdAt is Timestamp ? createdAt.toDate() : null,
    );
  }
}
