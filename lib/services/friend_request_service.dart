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
  /// Shared Firestore listener with last-value replay (no extra reads).
  static Stream<List<QueryDocumentSnapshot<Map<String, dynamic>>>>
  incomingPendingStream(String userId) {
    if (userId.isEmpty) {
      return const Stream<
        List<QueryDocumentSnapshot<Map<String, dynamic>>>
      >.empty();
    }
    return _sharedMappedQueryStream(
      key: 'incoming:$userId',
      query: _requests.where('receiverId', isEqualTo: userId),
      map: _pendingDocsNewestFirst,
    );
  }

  /// Outgoing pending requests for [userId] (client-filters status).
  static Stream<List<QueryDocumentSnapshot<Map<String, dynamic>>>>
  outgoingPendingStream(String userId) {
    if (userId.isEmpty) {
      return const Stream<
        List<QueryDocumentSnapshot<Map<String, dynamic>>>
      >.empty();
    }
    return _sharedMappedQueryStream(
      key: 'outgoing:$userId',
      query: _requests.where('senderId', isEqualTo: userId),
      map: _pendingDocsNewestFirst,
    );
  }

  static List<QueryDocumentSnapshot<Map<String, dynamic>>>
  _pendingDocsNewestFirst(QuerySnapshot<Map<String, dynamic>> snap) {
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
  }

  static final Map<String, _SharedMappedQueryStream<Object?>> _mappedStreams =
      {};

  static Stream<T> _sharedMappedQueryStream<T>({
    required String key,
    required Query<Map<String, dynamic>> query,
    required T Function(QuerySnapshot<Map<String, dynamic>>) map,
  }) {
    final existing = _mappedStreams[key];
    if (existing is _SharedMappedQueryStream<T>) {
      return existing.stream;
    }
    final created = _SharedMappedQueryStream<T>(query: query, map: map);
    _mappedStreams[key] = created;
    return created.stream;
  }

  /// Friendships that include [userId].
  /// Shared listener with last-value replay so Friends tab updates after unfriend.
  static Stream<QuerySnapshot<Map<String, dynamic>>> friendshipsStream(
    String userId,
  ) {
    if (userId.isEmpty) {
      return const Stream<QuerySnapshot<Map<String, dynamic>>>.empty();
    }
    return _sharedMappedQueryStream(
      key: 'friendships:$userId',
      query: _friendships.where('userIds', arrayContains: userId),
      map: (snap) => snap,
    );
  }

  static final Map<String, _SharedMappedQueryStream<int>>
  _pendingIncomingCountStreams = {};

  /// Live count of pending incoming friend requests for [userId].
  /// Shared listener with last-value replay so sidebar rebuilds stay instant.
  static Stream<int> pendingIncomingCountStream(String userId) {
    if (userId.isEmpty) return Stream.value(0);
    final existing = _pendingIncomingCountStreams[userId];
    if (existing != null) return existing.stream;
    final created = _SharedMappedQueryStream<int>(
      query: _requests.where('receiverId', isEqualTo: userId),
      map: (snap) => snap.docs
          .where((doc) => doc.data()['status']?.toString() == 'pending')
          .length,
    );
    _pendingIncomingCountStreams[userId] = created;
    return created.stream;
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

  /// Removes an accepted friendship for both users.
  ///
  /// Deletes `friendships/{pairId}` and the matching `friendRequests/{pairId}`
  /// (if present) in one batch so either user can send a fresh request later.
  /// Does not delete conversations, messages, users, or content.
  /// Idempotent when the friendship is already missing.
  ///
  /// Prefer [friendshipDocId] from the Friends-tab query doc when available;
  /// otherwise computes the deterministic `pairId(currentUserId, otherUserId)`.
  static Future<void> unfriend({
    required String currentUserId,
    required String otherUserId,
    String? friendshipDocId,
  }) async {
    if (currentUserId.isEmpty || otherUserId.isEmpty) {
      throw StateError('Missing user id.');
    }
    if (currentUserId == otherUserId) {
      throw StateError('Invalid request.');
    }

    final computedPairId = pairId(currentUserId, otherUserId);
    final friendshipId =
        (friendshipDocId != null && friendshipDocId.trim().isNotEmpty)
        ? friendshipDocId.trim()
        : computedPairId;
    // Friend-request docs use the same deterministic pair id as friendships.
    final friendRequestId = computedPairId;

    final friendship = _friendships.doc(friendshipId);
    final request = _requests.doc(friendRequestId);

    debugPrint(
      'FriendRequestService.unfriend START '
      'currentUserId=$currentUserId '
      'friendUserId=$otherUserId '
      'computedFriendshipId=$computedPairId '
      'friendshipDocIdArg=$friendshipDocId '
      'friendshipPath=${friendship.path} '
      'friendRequestPath=${request.path}',
    );

    try {
      final friendshipSnap = await friendship.get();
      final requestSnap = await request.get();

      debugPrint(
        'FriendRequestService.unfriend READ '
        'friendshipExists=${friendshipSnap.exists} '
        'requestExists=${requestSnap.exists} '
        'requestStatus=${requestSnap.data()?['status']}',
      );

      if (friendshipSnap.exists) {
        final userIds = friendshipSnap.data()?['userIds'];
        var isMember = false;
        if (userIds is List) {
          for (final value in userIds) {
            if (value?.toString() == currentUserId) {
              isMember = true;
              break;
            }
          }
        }
        if (!isMember) {
          throw StateError('You are not part of this friendship.');
        }
      }

      final shouldDeleteFriendship = friendshipSnap.exists;
      final shouldDeleteAcceptedRequest = requestSnap.exists &&
          requestSnap.data()?['status']?.toString() == 'accepted';

      if (!shouldDeleteFriendship && !shouldDeleteAcceptedRequest) {
        // Legacy: friendship gone but request may still be accepted under
        // a mismatched id — also try deleting request at friendshipId.
        if (friendshipId != friendRequestId) {
          final altRequest = _requests.doc(friendshipId);
          final altSnap = await altRequest.get();
          if (altSnap.exists &&
              altSnap.data()?['status']?.toString() == 'accepted') {
            debugPrint(
              'FriendRequestService.unfriend deleting alt request ${altRequest.path}',
            );
            await altRequest.delete();
          }
        }
        debugPrint(
          'FriendRequestService.unfriend: already removed '
          '$currentUserId / $otherUserId',
        );
        return;
      }

      if (requestSnap.exists) {
        final status = requestSnap.data()?['status']?.toString();
        final senderId = requestSnap.data()?['senderId']?.toString();
        final receiverId = requestSnap.data()?['receiverId']?.toString();
        final isParticipant =
            currentUserId == senderId || currentUserId == receiverId;
        if (!isParticipant) {
          throw StateError('You cannot modify this friend request.');
        }
        if (status == 'pending') {
          throw StateError(
            'This friend request is still pending. Decline or cancel it instead.',
          );
        }
      }

      final batch = _db.batch();
      if (shouldDeleteFriendship) {
        debugPrint(
          'FriendRequestService.unfriend batch.delete ${friendship.path}',
        );
        batch.delete(friendship);
      }
      if (shouldDeleteAcceptedRequest) {
        debugPrint(
          'FriendRequestService.unfriend batch.delete ${request.path}',
        );
        batch.delete(request);
      }
      await batch.commit();

      debugPrint(
        'FriendRequestService.unfriend SUCCESS '
        'currentUserId=$currentUserId friendUserId=$otherUserId '
        'deletedFriendship=$shouldDeleteFriendship '
        'deletedAcceptedRequest=$shouldDeleteAcceptedRequest',
      );
    } catch (e, st) {
      debugPrint(
        'FriendRequestService.unfriend FAILED '
        'currentUserId=$currentUserId friendUserId=$otherUserId '
        'friendshipPath=${friendship.path} friendRequestPath=${request.path} '
        'error=$e',
      );
      debugPrint('FriendRequestService.unfriend stack: $st');
      rethrow;
    }
  }
}

/// One Firestore query listener shared across subscribers, with last-value replay.
class _SharedMappedQueryStream<T> {
  _SharedMappedQueryStream({
    required Query<Map<String, dynamic>> query,
    required T Function(QuerySnapshot<Map<String, dynamic>>) map,
  }) : _query = query,
       _map = map,
       _controller = StreamController<T>.broadcast(sync: true);

  final Query<Map<String, dynamic>> _query;
  final T Function(QuerySnapshot<Map<String, dynamic>>) _map;
  final StreamController<T> _controller;
  StreamSubscription<QuerySnapshot<Map<String, dynamic>>>? _subscription;
  T? _latest;
  bool _hasLatest = false;
  Object? _latestError;
  StackTrace? _latestStackTrace;
  int _listenerCount = 0;

  Stream<T> get stream {
    return Stream<T>.multi((listener) {
      _listenerCount++;
      _ensureListening();

      if (_latestError != null) {
        listener.addError(_latestError!, _latestStackTrace);
      } else if (_hasLatest) {
        listener.add(_latest as T);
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
    _subscription = _query.snapshots().listen(
      (snap) {
        final value = _map(snap);
        _latest = value;
        _hasLatest = true;
        _latestError = null;
        _latestStackTrace = null;
        if (!_controller.isClosed) {
          _controller.add(value);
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
