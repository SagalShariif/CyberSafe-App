import 'package:cloud_firestore/cloud_firestore.dart';

import 'call_model.dart';

/// Per-user call log entry (`users/{uid}/callHistory/{callId}`).
///
/// Separate from signaling docs in `calls/` so history can be deleted
/// without touching live call state.
class CallHistoryEntry {
  static const String directionIncoming = 'incoming';
  static const String directionOutgoing = 'outgoing';

  static const String outcomeAnswered = 'answered';
  static const String outcomeMissed = 'missed';
  static const String outcomeDeclined = 'declined';
  static const String outcomeCancelled = 'cancelled';

  final String id;
  final String callId;
  final String ownerId;
  final String peerUserId;
  final String direction;
  final String outcome;
  final String type;
  final String status;
  final DateTime? createdAt;
  final DateTime? answeredAt;
  final DateTime? endedAt;
  final int? durationSeconds;

  const CallHistoryEntry({
    required this.id,
    required this.callId,
    required this.ownerId,
    required this.peerUserId,
    required this.direction,
    required this.outcome,
    required this.type,
    required this.status,
    this.createdAt,
    this.answeredAt,
    this.endedAt,
    this.durationSeconds,
  });

  bool get isVoice => type == CallModel.typeVoice;
  bool get isVideo => type == CallModel.typeVideo;
  bool get isOutgoing => direction == directionOutgoing;
  bool get isIncoming => direction == directionIncoming;
  bool get isMissed =>
      outcome == outcomeMissed ||
      (isIncoming && answeredAt == null && outcome != outcomeAnswered);

  factory CallHistoryEntry.fromCall({
    required String ownerId,
    required CallModel call,
  }) {
    final direction =
        call.callerId == ownerId ? directionOutgoing : directionIncoming;

    String outcome;
    if (call.answeredAt != null) {
      outcome = outcomeAnswered;
    } else if (call.status == CallModel.statusDeclined) {
      outcome = call.receiverId == ownerId
          ? outcomeDeclined
          : outcomeMissed;
    } else if (call.receiverId == ownerId) {
      outcome = outcomeMissed;
    } else {
      outcome = outcomeCancelled;
    }

    int? durationSeconds;
    if (call.answeredAt != null && call.endedAt != null) {
      final seconds = call.endedAt!.difference(call.answeredAt!).inSeconds;
      durationSeconds = seconds < 0 ? 0 : seconds;
    }

    return CallHistoryEntry(
      id: call.id,
      callId: call.id,
      ownerId: ownerId,
      peerUserId: call.otherUserId(ownerId),
      direction: direction,
      outcome: outcome,
      type: call.type,
      status: call.status,
      createdAt: call.createdAt,
      answeredAt: call.answeredAt,
      endedAt: call.endedAt ?? call.createdAt,
      durationSeconds: durationSeconds,
    );
  }

  factory CallHistoryEntry.fromFirestore(
    DocumentSnapshot<Map<String, dynamic>> doc,
  ) {
    final data = doc.data() ?? {};
    return CallHistoryEntry(
      id: doc.id,
      callId: data['callId']?.toString() ?? doc.id,
      ownerId: data['ownerId']?.toString() ?? '',
      peerUserId: data['peerUserId']?.toString() ?? '',
      direction: data['direction']?.toString() ?? directionIncoming,
      outcome: data['outcome']?.toString() ?? outcomeMissed,
      type: data['type']?.toString() ?? CallModel.typeVoice,
      status: data['status']?.toString() ?? CallModel.statusEnded,
      createdAt: _asDateTime(data['createdAt']),
      answeredAt: _asDateTime(data['answeredAt']),
      endedAt: _asDateTime(data['endedAt']),
      durationSeconds: _asInt(data['durationSeconds']),
    );
  }

  Map<String, dynamic> toFirestore() {
    return {
      'callId': callId,
      'ownerId': ownerId,
      'peerUserId': peerUserId,
      'direction': direction,
      'outcome': outcome,
      'type': type,
      'status': status,
      'createdAt': createdAt != null
          ? Timestamp.fromDate(createdAt!)
          : FieldValue.serverTimestamp(),
      'answeredAt':
          answeredAt != null ? Timestamp.fromDate(answeredAt!) : null,
      'endedAt': endedAt != null
          ? Timestamp.fromDate(endedAt!)
          : FieldValue.serverTimestamp(),
      'durationSeconds': durationSeconds,
      'recordedAt': FieldValue.serverTimestamp(),
    };
  }

  static DateTime? _asDateTime(dynamic value) {
    if (value is Timestamp) return value.toDate();
    return null;
  }

  static int? _asInt(dynamic value) {
    if (value is int) return value;
    if (value is num) return value.toInt();
    return null;
  }
}
