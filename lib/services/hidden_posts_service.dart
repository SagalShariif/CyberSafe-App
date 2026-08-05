import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart';

/// App-wide hidden-post IDs for the signed-in user.
///
/// Survives FeedPage dispose/navigation so "Not interested" stays applied
/// after scrolling, route changes, and rebuilds. Firestore remains source of
/// truth; pending local hides/unhides bridge write latency.
class HiddenPostsService extends ChangeNotifier {
  HiddenPostsService._();

  static final HiddenPostsService instance = HiddenPostsService._();

  final Set<String> _hiddenIds = <String>{};
  final Set<String> _pendingHides = <String>{};
  final Set<String> _pendingUnhides = <String>{};

  StreamSubscription<QuerySnapshot<Map<String, dynamic>>>? _subscription;
  String? _uid;
  Object? lastError;
  bool _loadedOnce = false;

  Set<String> get hiddenIds => Set<String>.unmodifiable(_hiddenIds);

  bool get hasLoadedOnce => _loadedOnce;

  bool isHidden(String postId) => _hiddenIds.contains(postId);

  /// Starts (or reuses) one Firestore listener for [userId].
  void ensureListening([String? userId]) {
    final uid = userId ?? FirebaseAuth.instance.currentUser?.uid;
    if (uid == null || uid.isEmpty) {
      clear();
      return;
    }
    if (_uid == uid && _subscription != null) return;

    _subscription?.cancel();
    _uid = uid;
    _hiddenIds.clear();
    _pendingHides.clear();
    _pendingUnhides.clear();
    _loadedOnce = false;
    lastError = null;
    notifyListeners();

    _subscription = FirebaseFirestore.instance
        .collection('users')
        .doc(uid)
        .collection('hiddenPosts')
        .snapshots()
        .listen(
          _onSnapshot,
          onError: (Object e, StackTrace st) {
            lastError = e;
            _loadedOnce = true;
            debugPrint('HiddenPostsService listen error: $e\n$st');
            notifyListeners();
          },
        );
  }

  void _onSnapshot(QuerySnapshot<Map<String, dynamic>> snap) {
    lastError = null;
    _loadedOnce = true;
    final fromFs = <String>{for (final doc in snap.docs) doc.id};

    // Drop pending flags once the server confirms them.
    _pendingHides.removeWhere(fromFs.contains);
    _pendingUnhides.removeWhere((id) => !fromFs.contains(id));

    final next = <String>{...fromFs, ..._pendingHides}
      ..removeAll(_pendingUnhides);

    if (setEquals(_hiddenIds, next)) return;

    _hiddenIds
      ..clear()
      ..addAll(next);
    notifyListeners();
  }

  Future<void> hidePost({
    required String postId,
    String? postAuthorId,
  }) async {
    final uid = FirebaseAuth.instance.currentUser?.uid;
    if (uid == null) {
      throw StateError('Not signed in');
    }
    ensureListening(uid);

    _pendingUnhides.remove(postId);
    _pendingHides.add(postId);
    if (_hiddenIds.add(postId)) {
      notifyListeners();
    }

    try {
      final data = <String, dynamic>{
        'postId': postId,
        'hiddenAt': FieldValue.serverTimestamp(),
      };
      final authorId = postAuthorId?.trim() ?? '';
      if (authorId.isNotEmpty) {
        data['postAuthorId'] = authorId;
      }

      await FirebaseFirestore.instance
          .collection('users')
          .doc(uid)
          .collection('hiddenPosts')
          .doc(postId)
          .set(data);
    } catch (e) {
      _pendingHides.remove(postId);
      _hiddenIds.remove(postId);
      notifyListeners();
      rethrow;
    }
  }

  Future<void> unhidePost({required String postId}) async {
    final uid = FirebaseAuth.instance.currentUser?.uid;
    if (uid == null) {
      throw StateError('Not signed in');
    }
    ensureListening(uid);

    _pendingHides.remove(postId);
    _pendingUnhides.add(postId);
    if (_hiddenIds.remove(postId)) {
      notifyListeners();
    }

    try {
      await FirebaseFirestore.instance
          .collection('users')
          .doc(uid)
          .collection('hiddenPosts')
          .doc(postId)
          .delete();
    } catch (e) {
      _pendingUnhides.remove(postId);
      _hiddenIds.add(postId);
      notifyListeners();
      rethrow;
    }
  }

  void clear() {
    _subscription?.cancel();
    _subscription = null;
    _uid = null;
    _hiddenIds.clear();
    _pendingHides.clear();
    _pendingUnhides.clear();
    _loadedOnce = false;
    lastError = null;
    notifyListeners();
  }
}
