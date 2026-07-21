import 'package:cloud_firestore/cloud_firestore.dart';

enum MessageType { text, voice }

class MessageModel {
  final String id;
  final String senderId;
  final String receiverId;
  final String conversationId;
  final MessageType type;
  final String text;
  final String? audioUrl;
  final String? audioStoragePath;
  final int? durationMs;
  final bool isRead;
  final bool isBullying;
  final DateTime? createdAt;

  const MessageModel({
    required this.id,
    required this.senderId,
    required this.receiverId,
    this.conversationId = '',
    this.type = MessageType.text,
    required this.text,
    this.audioUrl,
    this.audioStoragePath,
    this.durationMs,
    this.isRead = false,
    this.isBullying = false,
    this.createdAt,
  });

  bool get isVoice => type == MessageType.voice;

  int get durationSeconds =>
      durationMs != null ? (durationMs! / 1000).ceil().clamp(1, 9999) : 0;

  factory MessageModel.fromFirestore(DocumentSnapshot doc) {
    final data = doc.data() as Map<String, dynamic>? ?? {};
    final createdAt = data['createdAt'];
    final typeRaw = data['type']?.toString() ?? 'text';

    return MessageModel(
      id: doc.id,
      senderId: data['senderId']?.toString() ?? '',
      receiverId: data['receiverId']?.toString() ?? '',
      conversationId: data['conversationId']?.toString() ?? '',
      type: typeRaw == 'voice' ? MessageType.voice : MessageType.text,
      text: data['text']?.toString() ?? '',
      audioUrl: data['audioUrl']?.toString(),
      audioStoragePath: data['audioStoragePath']?.toString(),
      durationMs: (data['durationMs'] as num?)?.toInt(),
      isRead: data['isRead'] == true,
      isBullying: data['isBullying'] == true,
      createdAt: createdAt is Timestamp ? createdAt.toDate() : null,
    );
  }
}
