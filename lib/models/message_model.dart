import 'package:cloud_firestore/cloud_firestore.dart';

enum MessageType { text, voice, sharedPost }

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
  final String? postId;
  final String? sharedBy;
  final String? textPreview;
  final String? mediaUrl;
  final String? mediaType;
  final String? authorId;
  final String? authorName;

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
    this.postId,
    this.sharedBy,
    this.textPreview,
    this.mediaUrl,
    this.mediaType,
    this.authorId,
    this.authorName,
  });

  bool get isVoice => type == MessageType.voice;

  bool get isSharedPost => type == MessageType.sharedPost;

  int get durationSeconds =>
      durationMs != null ? (durationMs! / 1000).ceil().clamp(1, 9999) : 0;

  static MessageType _typeFromRaw(String typeRaw) {
    switch (typeRaw) {
      case 'voice':
        return MessageType.voice;
      case 'shared_post':
        return MessageType.sharedPost;
      default:
        return MessageType.text;
    }
  }

  factory MessageModel.fromFirestore(DocumentSnapshot doc) {
    final data = doc.data() as Map<String, dynamic>? ?? {};
    final createdAt = data['createdAt'];
    final typeRaw = data['type']?.toString() ?? 'text';

    return MessageModel(
      id: doc.id,
      senderId: data['senderId']?.toString() ?? '',
      receiverId: data['receiverId']?.toString() ?? '',
      conversationId: data['conversationId']?.toString() ?? '',
      type: _typeFromRaw(typeRaw),
      text: data['text']?.toString() ?? '',
      audioUrl: data['audioUrl']?.toString(),
      audioStoragePath: data['audioStoragePath']?.toString(),
      durationMs: (data['durationMs'] as num?)?.toInt(),
      isRead: data['isRead'] == true,
      isBullying: data['isBullying'] == true,
      createdAt: createdAt is Timestamp ? createdAt.toDate() : null,
      postId: data['postId']?.toString(),
      sharedBy: data['sharedBy']?.toString(),
      textPreview: data['textPreview']?.toString(),
      mediaUrl: data['mediaUrl']?.toString(),
      mediaType: data['mediaType']?.toString(),
      authorId: data['authorId']?.toString(),
      authorName: data['authorName']?.toString(),
    );
  }
}
