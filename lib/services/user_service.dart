import 'package:cloud_firestore/cloud_firestore.dart';

import '../models/app_user.dart';

/// Public safety summary safe to show on incoming friend-request cards.
///
/// Includes only risk counters / status — never suspension reasons, admin
/// notes, warning message text, reporter identity, or violation history.
class PublicUserRiskSummary {
  final String riskLevel;
  final int bullyingViolationCount;
  final int warningCount;
  final bool isSuspended;

  const PublicUserRiskSummary({
    required this.riskLevel,
    required this.bullyingViolationCount,
    required this.warningCount,
    required this.isSuspended,
  });

  static int _asInt(dynamic value) {
    if (value is int) return value;
    if (value is num) return value.toInt();
    return int.tryParse(value?.toString() ?? '') ?? 0;
  }

  /// Builds a summary from a `users/{uid}` map using only public fields.
  factory PublicUserRiskSummary.fromUserData(Map<String, dynamic>? data) {
    final map = data ?? const <String, dynamic>{};
    final storedRisk = map['riskLevel']?.toString().trim() ?? '';
    return PublicUserRiskSummary(
      riskLevel: storedRisk.isNotEmpty ? storedRisk : 'Low',
      bullyingViolationCount: _asInt(
        map['bullyingViolationCount'] ?? map['bullyingCount'] ?? 0,
      ),
      warningCount: _asInt(map['warningCount'] ?? 0),
      isSuspended: map['isSuspended'] == true,
    );
  }

  /// Flagged when High risk, many violations, repeated warnings, or suspended.
  bool get isFlagged =>
      riskLevel == 'High' ||
      bullyingViolationCount >= 3 ||
      warningCount >= 2 ||
      isSuspended;

  /// Primary warning copy when [isFlagged]; null otherwise.
  /// Priority: suspended → High risk → violations → warnings.
  String? get warningMessage {
    if (!isFlagged) return null;
    if (isSuspended) {
      return 'This account is currently suspended.';
    }
    if (riskLevel == 'High') {
      return 'This user is marked as High Risk.';
    }
    if (bullyingViolationCount >= 3) {
      return 'This user has multiple confirmed bullying violations.';
    }
    return 'This user has received repeated safety warnings.';
  }
}

class UserService {
  static CollectionReference<Map<String, dynamic>> get _users =>
      FirebaseFirestore.instance.collection("users");

  static final Map<String, Stream<DocumentSnapshot<Map<String, dynamic>>>>
  _userStreams = {};

  static String deriveUsername(String fullName, String email) {
    final trimmed = fullName.trim().toLowerCase().replaceAll(
      RegExp(r'\s+'),
      '_',
    );
    if (trimmed.isNotEmpty) return trimmed;
    final emailPrefix = email.split("@").first.trim().toLowerCase();
    return emailPrefix.isNotEmpty ? emailPrefix : "user";
  }

  static Future<void> createUserDocIfMissing({
    required String uid,
    required String fullName,
    required String email,
  }) async {
    final ref = _users.doc(uid);
    final snap = await ref.get();
    if (snap.exists) return;

    final username = deriveUsername(fullName, email);
    final user = AppUser(
      uid: uid,
      username: username,
      email: email,
      fullName: fullName,
      bio: "",
      profileImageUrl: "",
      profileImageBase64: "",
    );
    await ref.set(user.toCreateMap());
  }

  /// Live user doc stream, cached per [userId] so tiles reuse one listener.
  static Stream<DocumentSnapshot<Map<String, dynamic>>> userStream(
    String userId,
  ) {
    if (userId.isEmpty) {
      return const Stream<DocumentSnapshot<Map<String, dynamic>>>.empty();
    }
    return _userStreams.putIfAbsent(
      userId,
      () => _users.doc(userId).snapshots(),
    );
  }

  /// Public risk fields only — for friend-request safety UI.
  static PublicUserRiskSummary publicRiskSummaryFromData(
    Map<String, dynamic>? data,
  ) {
    return PublicUserRiskSummary.fromUserData(data);
  }

  static Future<AppUser?> getUser(String userId) async {
    final snap = await _users.doc(userId).get();
    if (!snap.exists) return null;
    return AppUser.fromFirestore(snap);
  }

  static Future<String> getDisplayName(String userId) async {
    final user = await getUser(userId);
    return user?.displayName ?? "Unknown User";
  }

  static Stream<QuerySnapshot<Map<String, dynamic>>> followersStream(
    String userId,
  ) {
    return _users
        .doc(userId)
        .collection("followers")
        .orderBy("createdAt", descending: true)
        .snapshots();
  }

  static Stream<QuerySnapshot<Map<String, dynamic>>> followingStream(
    String userId,
  ) {
    return _users
        .doc(userId)
        .collection("following")
        .orderBy("createdAt", descending: true)
        .snapshots();
  }

  static Future<void> updateSetting(
    String userId,
    String key,
    dynamic value,
  ) async {
    await _users.doc(userId).update({'settings.$key': value});
  }

  static bool isSuspendedFromData(Map<String, dynamic>? data) {
    return data?['isSuspended'] == true;
  }

  static CollectionReference<Map<String, dynamic>> hiddenPosts(String userId) {
    return _users.doc(userId).collection("hiddenPosts");
  }
}
