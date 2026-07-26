import 'package:cloud_firestore/cloud_firestore.dart';

/// Firestore document for a social Live Lobby session (Phase 1 — no streaming yet).
class LiveSessionModel {
  static const String statusLive = 'live';
  static const String statusEnded = 'ended';

  final String id;
  final String hostId;
  final String hostName;
  final String title;
  final String status;
  final DateTime? startedAt;
  final DateTime? endedAt;
  final DateTime? heartbeatAt;
  final int warningCount;
  final int viewerCount;

  const LiveSessionModel({
    required this.id,
    required this.hostId,
    required this.hostName,
    required this.title,
    required this.status,
    this.startedAt,
    this.endedAt,
    this.heartbeatAt,
    this.warningCount = 0,
    this.viewerCount = 0,
  });

  bool get isLive => status == statusLive;

  factory LiveSessionModel.fromFirestore(
    DocumentSnapshot<Map<String, dynamic>> doc,
  ) {
    final data = doc.data() ?? {};
    return LiveSessionModel(
      id: doc.id,
      hostId: data['hostId']?.toString() ?? '',
      hostName: data['hostName']?.toString() ?? 'Host',
      title: data['title']?.toString() ?? 'Live',
      status: data['status']?.toString() ?? statusEnded,
      startedAt: _asDateTime(data['startedAt']),
      endedAt: _asDateTime(data['endedAt']),
      heartbeatAt: _asDateTime(data['heartbeatAt']),
      warningCount: (data['warningCount'] as num?)?.toInt() ?? 0,
      viewerCount: (data['viewerCount'] as num?)?.toInt() ?? 0,
    );
  }

  static DateTime? _asDateTime(dynamic value) {
    if (value is Timestamp) return value.toDate();
    return null;
  }
}
