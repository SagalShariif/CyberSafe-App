import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/foundation.dart';

import '../models/friend_relation_status.dart';

class FriendRequestService {
  static final _db = FirebaseFirestore.instance;

  static CollectionReference<Map<String, dynamic>> get _requests =>
      _db.collection('friendRequests');

  static CollectionReference<Map<String, dynamic>> get _friendships =>
      _db.collection('friendships');

  static CollectionReference<Map<String, dynamic>> get _blocks =>
      _db.collection('blocks');

  /// Deterministic ID for a pair of user IDs (sorted).
  static String pairId(String userIdA, String userIdB) {
    final ids = [userIdA, userIdB]..sort();
    return '${ids[0]}_${ids[1]}';
  }

  static DocumentReference<Map<String, dynamic>> requestRef(
    String userIdA,
    String userIdB,
  ) => _requests.doc(pairId(userIdA, userIdB));

  static DocumentReference<Map<String, dynamic>> friendshipRef(
    String userIdA,
    String userIdB,
  ) => _friendships.doc(pairId(userIdA, userIdB));

  static DocumentReference<Map<String, dynamic>> blockRef(
    String userIdA,
    String userIdB,
  ) => _blocks.doc(pairId(userIdA, userIdB));

  /// One-shot check: true only when `friendships/{pairId}` exists.
  static Future<bool> areFriends(String userIdA, String userIdB) async {
    if (userIdA.isEmpty || userIdB.isEmpty || userIdA == userIdB) {
      return false;
    }
    final snap = await friendshipRef(userIdA, userIdB).get();
    return snap.exists;
  }

  /// Like [areFriends], but rethrows Firestore failures as [StateError]
  /// so callers fail closed (do not assume users are friends).
  static Future<bool> checkFriendshipOrThrow(
    String userIdA,
    String userIdB,
  ) async {
    try {
      return await areFriends(userIdA, userIdB);
    } on StateError {
      rethrow;
    } catch (_) {
      throw StateError('Could not verify friendship. Please try again.');
    }
  }

  /// Live snapshots of the friendship document for [userIdA] and [userIdB].
  static Stream<DocumentSnapshot<Map<String, dynamic>>> friendshipStream(
    String userIdA,
    String userIdB,
  ) {
    return friendshipRef(userIdA, userIdB).snapshots();
  }

  /// Live relationship status between [currentUserId] and [otherUserId].
  static Stream<FriendRelationStatus> relationStream(
    String currentUserId,
    String otherUserId,
  ) {
    if (currentUserId.isEmpty ||
        otherUserId.isEmpty ||
        currentUserId == otherUserId) {
      return Stream.value(FriendRelationStatus.none);
    }

    final id = pairId(currentUserId, otherUserId);
    late StreamController<FriendRelationStatus> controller;
    DocumentSnapshot<Map<String, dynamic>>? reqSnap;
    DocumentSnapshot<Map<String, dynamic>>? friendshipSnap;
    DocumentSnapshot<Map<String, dynamic>>? blockSnap;
    var reqReady = false;
    var friendshipReady = false;
    var blockReady = false;

    void emit() {
      if (!reqReady || !friendshipReady || !blockReady) return;
      if (controller.isClosed) return;

      if (blockSnap?.exists == true) {
        controller.add(FriendRelationStatus.blocked);
        return;
      }
      if (friendshipSnap?.exists == true) {
        controller.add(FriendRelationStatus.friends);
        return;
      }

      if (reqSnap?.exists == true) {
        final data = reqSnap!.data();
        final status = data?['status']?.toString();
        if (status == 'pending') {
          final senderId = data?['senderId']?.toString();
          final receiverId = data?['receiverId']?.toString();
          if (senderId == currentUserId) {
            controller.add(FriendRelationStatus.outgoingPending);
            return;
          }
          if (receiverId == currentUserId) {
            controller.add(FriendRelationStatus.incomingPending);
            return;
          }
        }
        if (status == 'accepted') {
          controller.add(FriendRelationStatus.friends);
          return;
        }
      }

      controller.add(FriendRelationStatus.none);
    }

    final subs = <StreamSubscription<DocumentSnapshot<Map<String, dynamic>>>>[];

    controller = StreamController<FriendRelationStatus>.broadcast(
      onListen: () {
        if (subs.isNotEmpty) return;
        subs.add(
          _blocks.doc(id).snapshots().listen((snap) {
            blockSnap = snap;
            blockReady = true;
            emit();
          }),
        );
        subs.add(
          _friendships.doc(id).snapshots().listen((snap) {
            friendshipSnap = snap;
            friendshipReady = true;
            emit();
          }),
        );
        subs.add(
          _requests.doc(id).snapshots().listen((snap) {
            reqSnap = snap;
            reqReady = true;
            emit();
          }),
        );
      },
      onCancel: () {
        if (controller.hasListener) return;
        for (final sub in subs) {
          sub.cancel();
        }
        subs.clear();
        reqReady = false;
        friendshipReady = false;
        blockReady = false;
        reqSnap = null;
        friendshipSnap = null;
        blockSnap = null;
      },
    );

    return controller.stream;
  }

  /// Incoming pending requests for [userId], newest first.
  ///
  /// Uses a single equality filter and client-side status/sort so no
  /// composite index is required (avoids failed-precondition on web).
  static Stream<List<QueryDocumentSnapshot<Map<String, dynamic>>>>
  incomingPendingStream(String userId) {
    return _requests.where('receiverId', isEqualTo: userId).snapshots().map((
      snap,
    ) {
      final docs = snap.docs
          .where((doc) => doc.data()['status']?.toString() == 'pending')
          .toList();
      docs.sort((a, b) {
        final aTs = a.data()['createdAt'];
        final bTs = b.data()['createdAt'];
        if (aTs is Timestamp && bTs is Timestamp) {
          return bTs.compareTo(aTs);
        }
        return 0;
      });
      return docs;
    });
  }

  /// Outgoing pending requests for [userId] (client-filters status).
  static Stream<List<QueryDocumentSnapshot<Map<String, dynamic>>>>
  outgoingPendingStream(String userId) {
    return _requests.where('senderId', isEqualTo: userId).snapshots().map((
      snap,
    ) {
      final docs = snap.docs
          .where((doc) => doc.data()['status']?.toString() == 'pending')
          .toList();
      docs.sort((a, b) {
        final aTs = a.data()['createdAt'];
        final bTs = b.data()['createdAt'];
        if (aTs is Timestamp && bTs is Timestamp) {
          return bTs.compareTo(aTs);
        }
        return 0;
      });
      return docs;
    });
  }

  /// Friendships that include [userId].
  static final Map<String, Stream<QuerySnapshot<Map<String, dynamic>>>>
  _friendshipsStreams = {};

  /// Cached per user so share sheets / friends tabs reuse one listener.
  static Stream<QuerySnapshot<Map<String, dynamic>>> friendshipsStream(
    String userId,
  ) {
    if (userId.isEmpty) {
      return const Stream<QuerySnapshot<Map<String, dynamic>>>.empty();
    }
    return _friendshipsStreams.putIfAbsent(userId, () {
      return _friendships.where('userIds', arrayContains: userId).snapshots();
    });
  }

  static final Map<String, Stream<int>> _pendingIncomingCountStreams = {};

  /// Live count of pending incoming friend requests for [userId].
  /// Cached per user so sidebar rebuilds reuse one listener.
  static Stream<int> pendingIncomingCountStream(String userId) {
    if (userId.isEmpty) return Stream.value(0);
    return _pendingIncomingCountStreams.putIfAbsent(userId, () {
      return _requests.where('receiverId', isEqualTo: userId).snapshots().map((
        snap,
      ) {
        return snap.docs
            .where((doc) => doc.data()['status']?.toString() == 'pending')
            .length;
      });
    });
  }

  /// Send a friend request from [senderId] to [receiverId].
  static Future<void> sendRequest({
    required String senderId,
    required String receiverId,
  }) async {
    if (senderId.isEmpty || receiverId.isEmpty) {
      throw StateError('Missing user id.');
    }
    if (senderId == receiverId) {
      throw StateError('You cannot send a friend request to yourself.');
    }

    final receiverDoc = await _db.collection('users').doc(receiverId).get();
    if (!receiverDoc.exists) {
      throw StateError('This user no longer exists.');
    }

    final id = pairId(senderId, receiverId);
    final reqRef = _requests.doc(id);
    final friendship = friendshipRef(senderId, receiverId);
    final block = blockRef(senderId, receiverId);

    await _db.runTransaction((tx) async {
      final blockSnap = await tx.get(block);
      if (blockSnap.exists) {
        throw StateError('Cannot send a friend request to this user.');
      }

      final friendshipSnap = await tx.get(friendship);
      if (friendshipSnap.exists) {
        throw StateError('You are already friends.');
      }

      final existing = await tx.get(reqRef);
      if (existing.exists) {
        final status = existing.data()?['status']?.toString();
        if (status == 'pending') {
          throw StateError('A friend request is already pending.');
        }
        if (status == 'accepted') {
          throw StateError('You are already friends.');
        }
        // Declined (or other): allow a fresh pending request on the same doc.
        tx.set(reqRef, {
          'senderId': senderId,
          'receiverId': receiverId,
          'status': 'pending',
          'createdAt': FieldValue.serverTimestamp(),
          'updatedAt': FieldValue.serverTimestamp(),
        });
        return;
      }

      tx.set(reqRef, {
        'senderId': senderId,
        'receiverId': receiverId,
        'status': 'pending',
        'createdAt': FieldValue.serverTimestamp(),
        'updatedAt': FieldValue.serverTimestamp(),
      });
    });

    debugPrint(
      'FriendRequestService.sendRequest: $senderId -> $receiverId id=$id',
    );
  }

  /// Cancel an outgoing pending request. Only the sender may cancel.
  static Future<void> cancelRequest({
    required String currentUserId,
    required String otherUserId,
  }) async {
    if (currentUserId.isEmpty || otherUserId.isEmpty) {
      throw StateError('Missing user id.');
    }
    if (currentUserId == otherUserId) {
      throw StateError('Invalid request.');
    }

    final reqRef = requestRef(currentUserId, otherUserId);

    await _db.runTransaction((tx) async {
      final snap = await tx.get(reqRef);
      if (!snap.exists) return;

      final data = snap.data();
      final status = data?['status']?.toString();
      final senderId = data?['senderId']?.toString();

      if (status != 'pending') {
        throw StateError('This request is no longer pending.');
      }
      if (senderId != currentUserId) {
        throw StateError('Only the sender can cancel this request.');
      }

      tx.delete(reqRef);
    });

    debugPrint(
      'FriendRequestService.cancelRequest: $currentUserId -> $otherUserId',
    );
  }

  /// Accept an incoming pending request. Creates a friendship for both users.
  static Future<void> acceptRequest({
    required String currentUserId,
    required String otherUserId,
  }) async {
    if (currentUserId.isEmpty || otherUserId.isEmpty) {
      throw StateError('Missing user id.');
    }
    if (currentUserId == otherUserId) {
      throw StateError('Invalid request.');
    }

    final id = pairId(currentUserId, otherUserId);
    final reqRef = _requests.doc(id);
    final friendship = _friendships.doc(id);
    final block = _blocks.doc(id);

    await _db.runTransaction((tx) async {
      final blockSnap = await tx.get(block);
      if (blockSnap.exists) {
        throw StateError('Cannot accept a request while blocked.');
      }

      final snap = await tx.get(reqRef);
      if (!snap.exists) {
        throw StateError('Friend request not found.');
      }

      final data = snap.data();
      final status = data?['status']?.toString();
      final receiverId = data?['receiverId']?.toString();
      final senderId = data?['senderId']?.toString();

      if (status != 'pending') {
        throw StateError('This request is no longer pending.');
      }
      if (receiverId != currentUserId) {
        throw StateError('Only the recipient can accept this request.');
      }
      if (senderId != otherUserId) {
        throw StateError('Friend request does not match this user.');
      }

      final existingFriendship = await tx.get(friendship);
      if (existingFriendship.exists) {
        tx.update(reqRef, {
          'status': 'accepted',
          'updatedAt': FieldValue.serverTimestamp(),
        });
        return;
      }

      final ids = [currentUserId, otherUserId]..sort();
      tx.set(friendship, {
        'userIds': ids,
        'createdAt': FieldValue.serverTimestamp(),
        'updatedAt': FieldValue.serverTimestamp(),
      });
      tx.update(reqRef, {
        'status': 'accepted',
        'updatedAt': FieldValue.serverTimestamp(),
      });
    });

    debugPrint(
      'FriendRequestService.acceptRequest: $currentUserId accepted $otherUserId',
    );
  }

  /// Decline an incoming pending request (marks as declined).
  static Future<void> declineRequest({
    required String currentUserId,
    required String otherUserId,
  }) async {
    if (currentUserId.isEmpty || otherUserId.isEmpty) {
      throw StateError('Missing user id.');
    }
    if (currentUserId == otherUserId) {
      throw StateError('Invalid request.');
    }

    final reqRef = requestRef(currentUserId, otherUserId);

    await _db.runTransaction((tx) async {
      final snap = await tx.get(reqRef);
      if (!snap.exists) return;

      final data = snap.data();
      final status = data?['status']?.toString();
      final receiverId = data?['receiverId']?.toString();

      if (status != 'pending') {
        throw StateError('This request is no longer pending.');
      }
      if (receiverId != currentUserId) {
        throw StateError('Only the recipient can decline this request.');
      }

      tx.update(reqRef, {
        'status': 'declined',
        'updatedAt': FieldValue.serverTimestamp(),
      });
    });

    debugPrint(
      'FriendRequestService.declineRequest: $currentUserId declined $otherUserId',
    );
  }
}
