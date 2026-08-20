/// Session-only Public Live chat message (LiveKit data topic `cybersafe.chat`).
///
/// Never persisted to Firestore.
class LiveChatMessage {
  final String senderUid;
  final String senderName;
  final String? senderAvatar;
  final String text;
  final DateTime timestamp;
  final String? localId;

  const LiveChatMessage({
    required this.senderUid,
    required this.senderName,
    this.senderAvatar,
    required this.text,
    required this.timestamp,
    this.localId,
  });

  factory LiveChatMessage.fromJson(Map<String, dynamic> json) {
    final rawTs = json['timestamp']?.toString().trim() ?? '';
    DateTime ts;
    try {
      ts = DateTime.parse(rawTs).toLocal();
    } catch (_) {
      ts = DateTime.now();
    }

    final avatar = json['sender_avatar']?.toString().trim();
    final name = json['sender_name']?.toString().trim() ?? '';
    return LiveChatMessage(
      senderUid: json['sender_uid']?.toString().trim() ?? '',
      senderName: name.isNotEmpty ? name : 'Viewer',
      senderAvatar: (avatar != null && avatar.isNotEmpty) ? avatar : null,
      text: json['text']?.toString() ?? '',
      timestamp: ts,
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'type': 'live_chat',
      'sender_uid': senderUid,
      'sender_name': senderName,
      if (senderAvatar != null && senderAvatar!.isNotEmpty)
        'sender_avatar': senderAvatar,
      'text': text,
      'timestamp': timestamp.toUtc().toIso8601String(),
    };
  }

  String get fingerprint =>
      '$senderUid|${timestamp.toUtc().millisecondsSinceEpoch}|$text';
}
