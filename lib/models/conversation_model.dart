import 'package:cloud_firestore/cloud_firestore.dart';

class ConversationModel {
  final String id;
  final List<String> participantIds;
  final Map<String, String> participantNames;
  final String lastMessage;
  final DateTime? lastMessageAt;
  final Map<String, int> unreadCounts;
  final bool lastMessageIsBullying;

  const ConversationModel({
    required this.id,
    required this.participantIds,
    this.participantNames = const {},
    this.lastMessage = "",
    this.lastMessageAt,
    this.unreadCounts = const {},
    this.lastMessageIsBullying = false,
  });

  factory ConversationModel.fromFirestore(DocumentSnapshot doc) {
    final data = doc.data() as Map<String, dynamic>? ?? {};
    final lastMessageAt = data["lastMessageAt"];
    final namesRaw = data["participantNames"] as Map<String, dynamic>? ?? {};
    final unreadRaw = data["unreadCounts"] as Map<String, dynamic>? ?? {};

    return ConversationModel(
      id: doc.id,
      participantIds: List<String>.from(data["participantIds"] ?? []),
      participantNames: namesRaw.map((k, v) => MapEntry(k, v.toString())),
      lastMessage: data["lastMessage"]?.toString() ?? "",
      lastMessageAt: lastMessageAt is Timestamp ? lastMessageAt.toDate() : null,
      unreadCounts: unreadRaw.map((k, v) => MapEntry(k, (v as num).toInt())),
      lastMessageIsBullying: data["lastMessageIsBullying"] == true,
    );
  }

  int unreadFor(String userId) => unreadCounts[userId] ?? 0;

  String otherParticipantId(String currentUserId) {
    return participantIds.firstWhere(
      (id) => id != currentUserId,
      orElse: () => "",
    );
  }
}
