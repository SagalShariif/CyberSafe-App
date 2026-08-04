import 'package:cloud_firestore/cloud_firestore.dart';

import '../models/app_user.dart';

class UserService {
  static CollectionReference<Map<String, dynamic>> get _users =>
      FirebaseFirestore.instance.collection("users");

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

  static Stream<DocumentSnapshot<Map<String, dynamic>>> userStream(
    String userId,
  ) {
    return _users.doc(userId).snapshots();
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

  static Stream<QuerySnapshot<Map<String, dynamic>>> hiddenPostsStream(
    String userId,
  ) {
    return hiddenPosts(userId).snapshots();
  }

  static Future<void> hidePost({
    required String userId,
    required String postId,
  }) async {
    await hiddenPosts(userId).doc(postId).set({
      "postId": postId,
      "hiddenAt": FieldValue.serverTimestamp(),
    });
  }
}
