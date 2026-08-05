import 'package:cloud_firestore/cloud_firestore.dart';

/// Stage 1 call signaling document (`calls/{callId}`).
class CallModel {
  static const String statusRinging = 'ringing';
  static const String statusAccepted = 'accepted';
  static const String statusDeclined = 'declined';
  static const String statusEnded = 'ended';

  static const String typeVoice = 'voice';
  static const String typeVideo = 'video';

  static const Set<String> activeStatuses = {
    statusRinging,
    statusAccepted,
  };

  final String id;
  final String callerId;
  final String receiverId;
  final List<String> participantIds;
  final String type;
  final String roomName;
  final String status;
  final DateTime? createdAt;
  final DateTime? answeredAt;
  final DateTime? endedAt;
  final String? endedBy;

  const CallModel({
    required this.id,
    required this.callerId,
    required this.receiverId,
    required this.participantIds,
    required this.type,
    required this.roomName,
    required this.status,
    this.createdAt,
    this.answeredAt,
    this.endedAt,
    this.endedBy,
  });

  bool get isVoice => type == typeVoice;
  bool get isVideo => type == typeVideo;
  bool get isRinging => status == statusRinging;
  bool get isAccepted => status == statusAccepted;
  bool get isTerminal =>
      status == statusDeclined || status == statusEnded;

  String otherUserId(String currentUserId) {
    if (currentUserId == callerId) return receiverId;
    if (currentUserId == receiverId) return callerId;
    return receiverId;
  }

  factory CallModel.fromFirestore(
    DocumentSnapshot<Map<String, dynamic>> doc,
  ) {
    final data = doc.data() ?? {};
    final rawIds = data['participantIds'];
    final participantIds = <String>[];
    if (rawIds is List) {
      for (final item in rawIds) {
        final id = item?.toString() ?? '';
        if (id.isNotEmpty) participantIds.add(id);
      }
    }

    return CallModel(
      id: doc.id,
      callerId: data['callerId']?.toString() ?? '',
      receiverId: data['receiverId']?.toString() ?? '',
      participantIds: participantIds,
      type: data['type']?.toString() ?? typeVoice,
      roomName: data['roomName']?.toString() ?? '',
      status: data['status']?.toString() ?? statusEnded,
      createdAt: _asDateTime(data['createdAt']),
      answeredAt: _asDateTime(data['answeredAt']),
      endedAt: _asDateTime(data['endedAt']),
      endedBy: data['endedBy']?.toString(),
    );
  }

  static DateTime? _asDateTime(dynamic value) {
    if (value is Timestamp) return value.toDate();
    return null;
  }
}
