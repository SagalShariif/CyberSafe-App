import 'package:cloud_firestore/cloud_firestore.dart';

import 'user_settings.dart';

class AppUser {
  final String uid;
  final String username;
  final String email;
  final String profileImageUrl;
  final String bio;
  final int followersCount;
  final int followingCount;
  final int postsCount;
  final DateTime? createdAt;

  /// Legacy fields kept for backward compatibility with existing UI.
  final String fullName;
  final String profileImageBase64;
  final String coverImageUrl;
  final String coverImageBase64;
  final UserSettings settings;

  const AppUser({
    required this.uid,
    required this.username,
    required this.email,
    this.profileImageUrl = "",
    this.bio = "",
    this.followersCount = 0,
    this.followingCount = 0,
    this.postsCount = 0,
    this.createdAt,
    this.fullName = "",
    this.profileImageBase64 = "",
    this.coverImageUrl = "",
    this.coverImageBase64 = "",
    this.settings = const UserSettings(),
  });

  String get displayName => fullName.isNotEmpty
      ? fullName
      : (username.isNotEmpty ? username : "Unknown User");

  factory AppUser.fromFirestore(DocumentSnapshot doc) {
    final data = doc.data() as Map<String, dynamic>? ?? {};
    final createdAt = data["createdAt"];
    return AppUser(
      uid: doc.id,
      username: data["username"]?.toString() ?? "",
      email: data["email"]?.toString() ?? "",
      profileImageUrl: data["profileImageUrl"]?.toString() ?? "",
      bio: data["bio"]?.toString() ?? "",
      followersCount: (data["followersCount"] as num?)?.toInt() ?? 0,
      followingCount: (data["followingCount"] as num?)?.toInt() ?? 0,
      postsCount: (data["postsCount"] as num?)?.toInt() ?? 0,
      createdAt: createdAt is Timestamp ? createdAt.toDate() : null,
      fullName: data["fullName"]?.toString() ?? "",
      profileImageBase64: data["profileImageBase64"]?.toString() ?? "",
      coverImageUrl: data["coverImageUrl"]?.toString() ?? "",
      coverImageBase64: data["coverImageBase64"]?.toString() ?? "",
      settings: UserSettings.fromMap(data["settings"] as Map<String, dynamic>?),
    );
  }

  Map<String, dynamic> toCreateMap() {
    return {
      "uid": uid,
      "username": username,
      "email": email,
      "profileImageUrl": profileImageUrl,
      "bio": bio,
      "followersCount": followersCount,
      "followingCount": followingCount,
      "postsCount": postsCount,
      "createdAt": FieldValue.serverTimestamp(),
      "fullName": fullName,
      "profileImageBase64": profileImageBase64,
      "role": "user",
    };
  }
}
