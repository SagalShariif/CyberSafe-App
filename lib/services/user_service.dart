import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';

import '../models/app_user.dart';
import '../utils/public_safety.dart';

/// Public safety summary for peer-facing UI.
///
/// Only [riskLevel] and [isSuspended] are meaningful for display.
/// Never expose counts, rates, reasons, reporters, or admin notes.
class PublicUserRiskSummary {
  final String riskLevel;
  final bool isSuspended;

  const PublicUserRiskSummary({
    required this.riskLevel,
    required this.isSuspended,
  });

  factory PublicUserRiskSummary.fromUserData(Map<String, dynamic>? data) {
    return PublicUserRiskSummary(
      riskLevel: publicRiskLevel(data),
      isSuspended: isPubliclySuspended(data),
    );
  }

  bool get isFlagged => isPubliclyFlagged({
        'riskLevel': riskLevel,
        'isSuspended': isSuspended,
      });

  String? get warningMessage => publicSafetyWarningMessage({
        'riskLevel': riskLevel,
        'isSuspended': isSuspended,
      });
}

/// Shared user-doc stream that keeps one Firestore listener and replays the
/// latest snapshot to new subscribers (avoids endless StreamBuilder waiting).
class _SharedUserDocStream {
  _SharedUserDocStream(this.userId)
    : _controller =
          StreamController<DocumentSnapshot<Map<String, dynamic>>>.broadcast(
            sync: true,
          );

  final String userId;
  final StreamController<DocumentSnapshot<Map<String, dynamic>>> _controller;
  StreamSubscription<DocumentSnapshot<Map<String, dynamic>>>? _subscription;
  DocumentSnapshot<Map<String, dynamic>>? _latest;
  Object? _latestError;
  StackTrace? _latestStackTrace;
  int _listenerCount = 0;

  Stream<DocumentSnapshot<Map<String, dynamic>>> get stream {
    return Stream<DocumentSnapshot<Map<String, dynamic>>>.multi((listener) {
      _listenerCount++;
      _ensureListening();

      if (_latestError != null) {
        listener.addError(_latestError!, _latestStackTrace);
      } else if (_latest != null) {
        listener.add(_latest!);
      }

      final sub = _controller.stream.listen(
        listener.add,
        onError: listener.addError,
        onDone: listener.close,
      );

      listener.onCancel = () {
        sub.cancel();
        _listenerCount--;
        if (_listenerCount <= 0) {
          _subscription?.cancel();
          _subscription = null;
        }
      };
    });
  }

  void _ensureListening() {
    if (_subscription != null) return;
    _subscription = FirebaseFirestore.instance
        .collection('users')
        .doc(userId)
        .snapshots()
        .listen(
          (snap) {
            _latest = snap;
            _latestError = null;
            _latestStackTrace = null;
            if (!_controller.isClosed) {
              _controller.add(snap);
            }
          },
          onError: (Object error, StackTrace stackTrace) {
            _latestError = error;
            _latestStackTrace = stackTrace;
            if (!_controller.isClosed) {
              _controller.addError(error, stackTrace);
            }
          },
        );
  }
}

class UserService {
  static CollectionReference<Map<String, dynamic>> get _users =>
      FirebaseFirestore.instance.collection("users");

  static final Map<String, _SharedUserDocStream> _userStreams = {};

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

  /// Live user doc stream, cached per [userId] with last-value replay.
  static Stream<DocumentSnapshot<Map<String, dynamic>>> userStream(
    String userId,
  ) {
    if (userId.isEmpty) {
      return const Stream<DocumentSnapshot<Map<String, dynamic>>>.empty();
    }
    return _userStreams
        .putIfAbsent(userId, () => _SharedUserDocStream(userId))
        .stream;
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
