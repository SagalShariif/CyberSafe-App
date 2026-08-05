import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';

import '../models/friend_relation_status.dart';
import '../pages/messages_page.dart';
import '../services/friend_request_service.dart';
import '../services/user_service.dart';
import 'public_safety.dart';

/// Gates private messaging behind an accepted friendship.
class MessagingGate {
  static bool _busy = false;

  /// Opens a private chat only when users are friends.
  ///
  /// If not friends and [allowViewExistingChat] is false, shows the friendship
  /// warning dialog and does not create or open a conversation.
  ///
  /// When [existingChatId] is set and [allowViewExistingChat] is true (old
  /// conversations), opens the chat even without friendship so history can be
  /// viewed with a locked composer.
  static Future<void> openPrivateMessage({
    required BuildContext context,
    required String otherUserId,
    required String otherUserName,
    String? existingChatId,
    bool allowViewExistingChat = false,
  }) async {
    if (_busy) return;

    final currentUser = FirebaseAuth.instance.currentUser;
    if (currentUser == null) return;
    if (currentUser.uid == otherUserId) {
      _showSnack(context, 'You cannot message yourself.');
      return;
    }

    _busy = true;
    try {
      final friends = await FriendRequestService.checkFriendshipOrThrow(
        currentUser.uid,
        otherUserId,
      );

      if (!context.mounted) return;

      if (friends) {
        await _pushChat(
          context,
          chatId: existingChatId,
          otherUserId: otherUserId,
          otherUserName: otherUserName,
        );
        return;
      }

      if (allowViewExistingChat &&
          existingChatId != null &&
          existingChatId.isNotEmpty) {
        await _pushChat(
          context,
          chatId: existingChatId,
          otherUserId: otherUserId,
          otherUserName: otherUserName,
        );
        return;
      }

      await showMustBeFriendsDialog(
        context: context,
        otherUserId: otherUserId,
        otherUserName: otherUserName,
      );
    } on StateError catch (e) {
      if (context.mounted) {
        _showSnack(context, e.message);
      }
    } catch (_) {
      if (context.mounted) {
        _showSnack(
          context,
          'Could not verify friendship. Please try again.',
        );
      }
    } finally {
      _busy = false;
    }
  }

  /// Warning dialog with friend-request actions (no conversation created).
  static Future<void> showMustBeFriendsDialog({
    required BuildContext context,
    required String otherUserId,
    required String otherUserName,
  }) async {
    final currentUser = FirebaseAuth.instance.currentUser;
    if (currentUser == null) return;

    await showDialog<void>(
      context: context,
      barrierDismissible: true,
      builder: (dialogContext) {
        return _MustBeFriendsDialog(
          currentUserId: currentUser.uid,
          otherUserId: otherUserId,
          otherUserName: otherUserName,
        );
      },
    );
  }

  static Future<void> _pushChat(
    BuildContext context, {
    String? chatId,
    required String otherUserId,
    required String otherUserName,
  }) async {
    if (!context.mounted) return;
    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => ChatPage(
          chatId: chatId,
          otherUserId: otherUserId,
          otherUserName: otherUserName,
        ),
      ),
    );
  }

  static void _showSnack(BuildContext context, String message) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(message)),
    );
  }
}

class _MustBeFriendsDialog extends StatefulWidget {
  final String currentUserId;
  final String otherUserId;
  final String otherUserName;

  const _MustBeFriendsDialog({
    required this.currentUserId,
    required this.otherUserId,
    required this.otherUserName,
  });

  @override
  State<_MustBeFriendsDialog> createState() => _MustBeFriendsDialogState();
}

class _MustBeFriendsDialogState extends State<_MustBeFriendsDialog> {
  bool _actionBusy = false;
  bool _openedAfterAccept = false;
  late final Stream<FriendRelationStatus> _relationStream;

  @override
  void initState() {
    super.initState();
    _relationStream = FriendRequestService.relationStream(
      widget.currentUserId,
      widget.otherUserId,
    );
  }

  Future<void> _runPrimary(Future<void> Function() action) async {
    if (_actionBusy) return;
    setState(() => _actionBusy = true);
    try {
      await action();
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            e is StateError
                ? e.message
                : 'Something went wrong. Please try again.',
          ),
        ),
      );
    } finally {
      if (mounted) setState(() => _actionBusy = false);
    }
  }

  void _openChatAfterFriends() {
    if (_openedAfterAccept || !mounted) return;
    _openedAfterAccept = true;
    Navigator.of(context).pop();
    MessagingGate._pushChat(
      context,
      otherUserId: widget.otherUserId,
      otherUserName: widget.otherUserName,
    );
  }

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<FriendRelationStatus>(
      stream: _relationStream,
      builder: (context, snap) {
        if (!snap.hasData) {
          return const AlertDialog(
            content: SizedBox(
              height: 72,
              child: Center(
                child: CircularProgressIndicator(strokeWidth: 2),
              ),
            ),
          );
        }

        final status = snap.data!;

        if (status == FriendRelationStatus.friends) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            _openChatAfterFriends();
          });
          return const AlertDialog(
            content: SizedBox(
              height: 72,
              child: Center(
                child: CircularProgressIndicator(strokeWidth: 2),
              ),
            ),
          );
        }

        final String primaryLabel;
        final Future<void> Function()? primaryAction;

        if (status == FriendRelationStatus.outgoingPending) {
          primaryLabel = 'Request Sent';
          primaryAction = null;
        } else if (status == FriendRelationStatus.incomingPending) {
          primaryLabel = 'Accept Request';
          primaryAction = () => FriendRequestService.acceptRequest(
            currentUserId: widget.currentUserId,
            otherUserId: widget.otherUserId,
          );
        } else if (status == FriendRelationStatus.blocked) {
          primaryLabel = 'Send Friend Request';
          primaryAction = null;
        } else {
          primaryLabel = 'Send Friend Request';
          primaryAction = () async {
            final userSnap =
                await UserService.userStream(widget.otherUserId).first;
            if (!context.mounted) return;
            final ok = await confirmSendFriendRequestIfFlagged(
              context: context,
              userData: userSnap.data(),
            );
            if (!ok) return;
            await FriendRequestService.sendRequest(
              senderId: widget.currentUserId,
              receiverId: widget.otherUserId,
            );
          };
        }

        return AlertDialog(
          title: const Text('Friends only'),
          content: const Text(
            'You must be friends before you can message this user.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(context).pop(),
              child: const Text('Cancel'),
            ),
            TextButton(
              onPressed: primaryAction == null || _actionBusy
                  ? null
                  : () => _runPrimary(primaryAction!),
              child: _actionBusy
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : Text(primaryLabel),
            ),
          ],
        );
      },
    );
  }
}
