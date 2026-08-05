import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart';
import 'package:image_picker/image_picker.dart';

import 'supabase_storage_service.dart';
import 'user_service.dart';

class PostSuspendedException implements Exception {
  final String message;
  const PostSuspendedException(this.message);

  @override
  String toString() => message;
}

class PostService {
  final posts = FirebaseFirestore.instance.collection("posts");
  final users = FirebaseFirestore.instance.collection("users");
  final _storage = SupabaseStorageService.instance;

  Future<Uint8List> _readMediaBytes(XFile selectedFile) async {
    const maxAttempts = 3;

    for (var attempt = 1; attempt <= maxAttempts; attempt++) {
      try {
        final bytes = await selectedFile.readAsBytes();
        debugPrint(
          'upload: read ${bytes.length} bytes from XFile (attempt $attempt)',
        );
        if (bytes.isNotEmpty) {
          return bytes;
        }
        debugPrint('upload: XFile returned 0 bytes on attempt $attempt');
      } catch (e) {
        debugPrint('upload: readAsBytes attempt $attempt failed: $e');
        if (attempt == maxAttempts) {
          rethrow;
        }
      }

      if (attempt < maxAttempts) {
        await Future<void>.delayed(Duration(milliseconds: 150 * attempt));
      }
    }

    throw StorageUploadException(
      'Could not read media file. The selected file is empty or unreadable on this device.',
      code: 'invalid-argument',
    );
  }

  Future<String?> _uploadPostMedia({
    required XFile selectedFile,
    required String userId,
    required String fileName,
    String? fileType,
    void Function(double progress)? onProgress,
  }) async {
    final bytes = await _readMediaBytes(selectedFile);

    return _storage.uploadPostMedia(
      bytes: bytes,
      fileName: fileName,
      fileType: fileType,
      firebaseUserId: userId,
      onProgress: onProgress,
    );
  }

  Future<void> createPost(
    String text, {
    XFile? mediaFile,
    String? fileName,
    String? fileType,
    void Function(double progress)? onUploadProgress,
  }) async {
    final currentUser = FirebaseAuth.instance.currentUser;

    if (currentUser == null) {
      throw Exception("User not logged in");
    }

    final userDoc = await users.doc(currentUser.uid).get();
    final userData = userDoc.data();

    if (UserService.isSuspendedFromData(userData)) {
      throw const PostSuspendedException(
        'Your account is suspended. You cannot create posts.',
      );
    }

    String? fileUrl;
    if (mediaFile != null && fileName != null) {
      fileUrl = await _uploadPostMedia(
        selectedFile: mediaFile,
        userId: currentUser.uid,
        fileName: fileName,
        fileType: fileType,
        onProgress: onUploadProgress,
      );
    }

    await posts.add({
      "userId": currentUser.uid,
      "userName": userData?["fullName"] ?? "Unknown User",
      "userEmail": currentUser.email,
      "text": text,
      "fileName": fileName,
      "fileType": fileType,
      "fileUrl": fileUrl,
      "likes": 0,
      "likesCount": 0,
      "likedBy": <String>[],
      "commentsCount": 0,
      "createdAt": FieldValue.serverTimestamp(),
    });

    await users.doc(currentUser.uid).update({
      "postsCount": FieldValue.increment(1),
    });
  }

  Future<void> deletePost(String postId) async {
    final doc = await posts.doc(postId).get();
    if (!doc.exists) return;

    final data = doc.data();
    final fileUrl = data?["fileUrl"]?.toString();

    await _storage.deleteByPublicUrl(fileUrl);
    await posts.doc(postId).delete();
  }

  static const int feedLimit = 50;
  static const int profilePostsLimit = 100;

  static Stream<QuerySnapshot<Map<String, dynamic>>>? _feedPostsStream;

  /// Cached feed stream so FeedPage rebuilds do not resubscribe.
  static Stream<QuerySnapshot<Map<String, dynamic>>> feedPostsStream() {
    return _feedPostsStream ??= FirebaseFirestore.instance
        .collection("posts")
        .orderBy("createdAt", descending: true)
        .limit(feedLimit)
        .snapshots();
  }

  Stream<QuerySnapshot<Map<String, dynamic>>> getPosts() => feedPostsStream();

  static final Map<String, Stream<QuerySnapshot<Map<String, dynamic>>>>
  _userPostsStreams = {};

  /// Resolves the author UID from a post document, supporting legacy field names.
  static String? authorIdFromPost(Map<String, dynamic> post) {
    for (final key in ['userId', 'uid', 'authorId', 'ownerId']) {
      final value = post[key]?.toString();
      if (value != null && value.isNotEmpty) return value;
    }
    return null;
  }

  static final Map<String, Future<Map<String, dynamic>?>> _postFetchCache = {};

  /// One-shot cached fetch for notification previews and deep links.
  static Future<Map<String, dynamic>?> fetchPostOnce(String postId) {
    if (postId.isEmpty) {
      return Future.value(null);
    }
    return _postFetchCache.putIfAbsent(postId, () async {
      try {
        final snap = await FirebaseFirestore.instance
            .collection('posts')
            .doc(postId)
            .get();
        if (!snap.exists) return null;
        return snap.data();
      } catch (e) {
        _postFetchCache.remove(postId);
        rethrow;
      }
    });
  }

  static Stream<QuerySnapshot<Map<String, dynamic>>> userPostsStream(
    String userId,
  ) {
    return _userPostsStreams.putIfAbsent(userId, () {
      debugPrint('PostService.userPostsStream: userId=$userId');
      return FirebaseFirestore.instance
          .collection("posts")
          .where(
            Filter.or(
              Filter('userId', isEqualTo: userId),
              Filter('uid', isEqualTo: userId),
              Filter('authorId', isEqualTo: userId),
              Filter('ownerId', isEqualTo: userId),
            ),
          )
          .orderBy("createdAt", descending: true)
          .limit(profilePostsLimit)
          .snapshots();
    });
  }
}
