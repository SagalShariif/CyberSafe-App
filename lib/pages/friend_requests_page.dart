import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';

import '../services/friend_request_service.dart';
import '../services/user_service.dart';
import '../utils/firestore_debug.dart';
import '../utils/media_helpers.dart';
import '../utils/messaging_gate.dart';
import '../utils/public_safety.dart';
import '../widgets/public_safety_badge.dart';
import '../widgets/responsive_app_shell.dart';
import 'profile_page.dart';

/// Shows the real Firebase/Firestore error for this page (not a generic mask).
String _friendRequestsTabError(Object error, String tabLabel) {
  if (error is FirebaseException) {
    debugPrint(
      'FriendRequests[$tabLabel] FirebaseException '
      'code=${error.code} message=${error.message} plugin=${error.plugin}',
    );
    final code = error.code;
    final message = error.message?.trim();
    if (message != null && message.isNotEmpty) {
      return '[$tabLabel] [$code] $message';
    }
    return '[$tabLabel] [$code] Something went wrong. Please try again.';
  }
  debugPrint('FriendRequests[$tabLabel] error: $error');
  return '[$tabLabel] $error';
}

class FriendRequestsPage extends StatelessWidget {
  const FriendRequestsPage({super.key});

  @override
  Widget build(BuildContext context) {
    final user = FirebaseAuth.instance.currentUser;
    if (user == null) {
      Future.microtask(() => Navigator.pushReplacementNamed(context, '/login'));
      return const Scaffold(body: Center(child: CircularProgressIndicator()));
    }

    final theme = Theme.of(context);

    return ResponsiveAppShell(
      activeRoute: '/friend-requests',
      title: 'Friend Requests',
      backgroundColor: theme.scaffoldBackgroundColor,
      child: DefaultTabController(
        length: 3,
        child: Column(
          children: [
            Material(
              color: theme.colorScheme.surface,
              child: TabBar(
                labelColor: const Color(0xFF5548F5),
                unselectedLabelColor: theme.colorScheme.onSurfaceVariant,
                indicatorColor: const Color(0xFF5548F5),
                tabs: const [
                  Tab(text: 'Incoming'),
                  Tab(text: 'Sent'),
                  Tab(text: 'Friends'),
                ],
              ),
            ),
            Expanded(
              child: TabBarView(
                children: [
                  _IncomingTab(userId: user.uid),
                  _SentTab(userId: user.uid),
                  _FriendsTab(userId: user.uid),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _IncomingTab extends StatefulWidget {
  final String userId;

  const _IncomingTab({required this.userId});

  @override
  State<_IncomingTab> createState() => _IncomingTabState();
}

class _IncomingTabState extends State<_IncomingTab>
    with AutomaticKeepAliveClientMixin {
  late final Stream<List<QueryDocumentSnapshot<Map<String, dynamic>>>>
  _incomingStream;

  @override
  bool get wantKeepAlive => true;

  @override
  void initState() {
    super.initState();
    _incomingStream = FriendRequestService.incomingPendingStream(widget.userId);
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    return StreamBuilder<List<QueryDocumentSnapshot<Map<String, dynamic>>>>(
      stream: _incomingStream,
      builder: (context, snapshot) {
        if (snapshot.hasError) {
          logFirestoreStreamError(
            'friend requests incoming',
            snapshot.error!,
            snapshot.stackTrace,
          );
          return _ErrorState(
            message: _friendRequestsTabError(snapshot.error!, 'Incoming'),
          );
        }
        if (snapshot.connectionState == ConnectionState.waiting &&
            !snapshot.hasData) {
          return const Center(
            child: CircularProgressIndicator(color: Color(0xFF5548F5)),
          );
        }

        final docs = snapshot.data ?? const [];
        if (docs.isEmpty) {
          return const _EmptyState(message: 'No incoming friend requests.');
        }

        return ListView.separated(
          padding: EdgeInsets.all(
            MediaQuery.sizeOf(context).width <
                    ResponsiveAppShell.desktopBreakpoint
                ? 12
                : 16,
          ),
          itemCount: docs.length,
          separatorBuilder: (_, __) => const SizedBox(height: 10),
          itemBuilder: (context, index) {
            final data = docs[index].data();
            final senderId = data['senderId']?.toString() ?? '';
            if (senderId.isEmpty) return const SizedBox.shrink();

            return _IncomingFriendRequestTile(
              key: ValueKey(senderId),
              senderId: senderId,
              currentUserId: widget.userId,
            );
          },
        );
      },
    );
  }
}

class _SentTab extends StatefulWidget {
  final String userId;

  const _SentTab({required this.userId});

  @override
  State<_SentTab> createState() => _SentTabState();
}

class _SentTabState extends State<_SentTab> with AutomaticKeepAliveClientMixin {
  String? _busyUserId;
  late final Stream<List<QueryDocumentSnapshot<Map<String, dynamic>>>>
  _outgoingStream;

  @override
  bool get wantKeepAlive => true;

  @override
  void initState() {
    super.initState();
    _outgoingStream = FriendRequestService.outgoingPendingStream(widget.userId);
  }

  Future<void> _cancel(String otherUserId) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Cancel Request'),
        content: const Text('Cancel this friend request?'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Keep'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Cancel Request'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    if (_busyUserId != null) return;

    setState(() => _busyUserId = otherUserId);
    try {
      await FriendRequestService.cancelRequest(
        currentUserId: widget.userId,
        otherUserId: otherUserId,
      );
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
      if (mounted) setState(() => _busyUserId = null);
    }
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    return StreamBuilder<List<QueryDocumentSnapshot<Map<String, dynamic>>>>(
      stream: _outgoingStream,
      builder: (context, snapshot) {
        if (snapshot.hasError) {
          logFirestoreStreamError(
            'friend requests sent',
            snapshot.error!,
            snapshot.stackTrace,
          );
          return _ErrorState(
            message: _friendRequestsTabError(snapshot.error!, 'Sent'),
          );
        }
        if (snapshot.connectionState == ConnectionState.waiting &&
            !snapshot.hasData) {
          return const Center(
            child: CircularProgressIndicator(color: Color(0xFF5548F5)),
          );
        }

        final docs = snapshot.data ?? const [];
        if (docs.isEmpty) {
          return const _EmptyState(message: 'No sent friend requests.');
        }

        return ListView.separated(
          padding: const EdgeInsets.all(16),
          itemCount: docs.length,
          separatorBuilder: (_, __) => const SizedBox(height: 10),
          itemBuilder: (context, index) {
            final data = docs[index].data();
            final receiverId = data['receiverId']?.toString() ?? '';
            if (receiverId.isEmpty) return const SizedBox.shrink();
            final busy = _busyUserId == receiverId;

            return _FriendUserTile(
              key: ValueKey('sent-$receiverId'),
              otherUserId: receiverId,
              subtitleOverride: 'Request Sent',
              showPublicSafety: true,
              actions: busy
                  ? const Padding(
                      padding: EdgeInsets.all(8),
                      child: SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      ),
                    )
                  : _SentActions(
                      onCancel: () => _cancel(receiverId),
                      onViewProfile: () {
                        Navigator.of(context).push(
                          MaterialPageRoute(
                            builder: (_) => ProfilePage(userId: receiverId),
                          ),
                        );
                      },
                    ),
            );
          },
        );
      },
    );
  }
}

class _FriendsTab extends StatefulWidget {
  final String userId;

  const _FriendsTab({required this.userId});

  @override
  State<_FriendsTab> createState() => _FriendsTabState();
}

class _FriendsTabState extends State<_FriendsTab>
    with AutomaticKeepAliveClientMixin {
  late final Stream<QuerySnapshot<Map<String, dynamic>>> _friendshipsStream;
  final Set<String> _locallyRemovedFriendshipIds = <String>{};

  @override
  bool get wantKeepAlive => true;

  @override
  void initState() {
    super.initState();
    _friendshipsStream = FriendRequestService.friendshipsStream(widget.userId);
  }

  String _otherUserId(Map<String, dynamic> data) {
    final userIds = data['userIds'];
    if (userIds is List) {
      for (final id in userIds) {
        final value = id?.toString() ?? '';
        if (value.isNotEmpty && value != widget.userId) return value;
      }
    }
    return '';
  }

  void _onFriendRemoved(String friendshipId) {
    if (!mounted) return;
    setState(() => _locallyRemovedFriendshipIds.add(friendshipId));
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    return StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
      stream: _friendshipsStream,
      builder: (context, snapshot) {
        if (snapshot.hasError) {
          logFirestoreStreamError(
            'friendships list',
            snapshot.error!,
            snapshot.stackTrace,
          );
          return _ErrorState(
            message: _friendRequestsTabError(snapshot.error!, 'Friends'),
          );
        }
        if (snapshot.connectionState == ConnectionState.waiting &&
            !snapshot.hasData) {
          return const Center(
            child: CircularProgressIndicator(color: Color(0xFF5548F5)),
          );
        }

        final docs = [...(snapshot.data?.docs ?? const [])];
        docs.removeWhere(
          (doc) => _locallyRemovedFriendshipIds.contains(doc.id),
        );
        docs.sort((a, b) {
          final aTs = a.data()['createdAt'];
          final bTs = b.data()['createdAt'];
          if (aTs is Timestamp && bTs is Timestamp) {
            return bTs.compareTo(aTs);
          }
          return 0;
        });

        if (docs.isEmpty) {
          return const _EmptyState(message: 'You have no friends yet.');
        }

        return ListView.separated(
          padding: const EdgeInsets.all(16),
          itemCount: docs.length,
          separatorBuilder: (_, __) => const SizedBox(height: 10),
          itemBuilder: (context, index) {
            final friendshipDoc = docs[index];
            final otherUserId = _otherUserId(friendshipDoc.data());
            if (otherUserId.isEmpty) return const SizedBox.shrink();

            return _AcceptedFriendTile(
              key: ValueKey('friend-${friendshipDoc.id}'),
              currentUserId: widget.userId,
              otherUserId: otherUserId,
              friendshipDocId: friendshipDoc.id,
              onRemoved: () => _onFriendRemoved(friendshipDoc.id),
            );
          },
        );
      },
    );
  }
}

/// Accepted friend card with View Profile, Message, and Unfriend.
class _AcceptedFriendTile extends StatefulWidget {
  final String currentUserId;
  final String otherUserId;
  final String friendshipDocId;
  final VoidCallback onRemoved;

  const _AcceptedFriendTile({
    super.key,
    required this.currentUserId,
    required this.otherUserId,
    required this.friendshipDocId,
    required this.onRemoved,
  });

  @override
  State<_AcceptedFriendTile> createState() => _AcceptedFriendTileState();
}

class _AcceptedFriendTileState extends State<_AcceptedFriendTile> {
  late final Stream<DocumentSnapshot<Map<String, dynamic>>> _userStream;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _userStream = UserService.userStream(widget.otherUserId);
  }

  String _errorMessage(Object e) {
    if (e is StateError) return e.message;
    if (e is FirebaseException) {
      final code = e.code;
      final message = e.message?.trim();
      if (code == 'permission-denied') {
        return 'Permission denied while unfriending. '
            'Deploy the updated Firestore rules, then try again.'
            '${message != null && message.isNotEmpty ? ' ($message)' : ''}';
      }
      if (message != null && message.isNotEmpty) {
        return '[$code] $message';
      }
      return 'Unfriend failed [$code].';
    }
    return e.toString();
  }

  Future<void> _confirmUnfriend(String displayName) async {
    if (_busy) return;

    debugPrint(
      'Unfriend button tapped currentUserId=${widget.currentUserId} '
      'friendUserId=${widget.otherUserId} '
      'friendshipDocId=${widget.friendshipDocId}',
    );

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Unfriend $displayName?'),
        content: const Text(
          'You will no longer appear in each other’s friends lists. '
          'You can send a new request later.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            style: FilledButton.styleFrom(
              backgroundColor: const Color(0xFFB91C1C),
              foregroundColor: Colors.white,
            ),
            child: const Text('Unfriend'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) {
      debugPrint('Unfriend cancelled or widget unmounted');
      return;
    }

    setState(() => _busy = true);
    try {
      await FriendRequestService.unfriend(
        currentUserId: widget.currentUserId,
        otherUserId: widget.otherUserId,
        friendshipDocId: widget.friendshipDocId,
      );
      if (!mounted) return;
      widget.onRemoved();
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Friend removed.')),
      );
    } catch (e, st) {
      debugPrint('Unfriend UI caught exception: $e');
      debugPrint('Unfriend UI stack: $st');
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(_errorMessage(e))),
      );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _openProfile() {
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => ProfilePage(userId: widget.otherUserId),
      ),
    );
  }

  Future<void> _openMessage(String displayName) async {
    await MessagingGate.openPrivateMessage(
      context: context,
      otherUserId: widget.otherUserId,
      otherUserName: displayName,
    );
  }

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final isNarrow =
        MediaQuery.sizeOf(context).width < ResponsiveAppShell.desktopBreakpoint;

    return Material(
      color: colorScheme.surface,
      elevation: 1.5,
      shadowColor: Colors.black.withValues(alpha: 0.08),
      borderRadius: BorderRadius.circular(16),
      child: Container(
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(16),
          border: Border.all(
            color: const Color(0xFF5548F5).withValues(alpha: 0.12),
          ),
        ),
        padding: EdgeInsets.symmetric(
          horizontal: isNarrow ? 14 : 16,
          vertical: isNarrow ? 12 : 14,
        ),
        child: StreamBuilder<DocumentSnapshot<Map<String, dynamic>>>(
          stream: _userStream,
          builder: (context, userSnap) {
            final userData = userSnap.data?.data();
            final missing =
                userSnap.hasData && !(userSnap.data?.exists ?? false);
            final fullName = userData?['fullName']?.toString() ?? '';
            final username = userData?['username']?.toString() ?? '';
            final email = userData?['email']?.toString() ?? '';
            final displayName = missing
                ? 'Deleted user'
                : (fullName.isNotEmpty
                    ? fullName
                    : (username.isNotEmpty ? username : 'User'));
            final subtitle = username.isNotEmpty
                ? '@$username'
                : (email.isNotEmpty ? email : '');
            final avatarImage = profileImageProvider(
              profileImageUrl: userData?['profileImageUrl']?.toString(),
              profileImageBase64: userData?['profileImageBase64']?.toString(),
            );

            final avatar = GestureDetector(
              onTap: _openProfile,
              child: CircleAvatar(
                radius: isNarrow ? 26 : 28,
                backgroundColor: const Color(0xFF5548F5),
                backgroundImage: avatarImage,
                child: avatarImage == null
                    ? Text(
                        displayName.isNotEmpty
                            ? displayName[0].toUpperCase()
                            : '?',
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 16,
                          fontWeight: FontWeight.w700,
                        ),
                      )
                    : null,
              ),
            );

            final nameBlock = Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  displayName,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontWeight: FontWeight.w700,
                    fontSize: isNarrow ? 15.5 : 16.5,
                    color: colorScheme.onSurface,
                  ),
                ),
                if (subtitle.isNotEmpty) ...[
                  const SizedBox(height: 3),
                  Text(
                    subtitle,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 12.5,
                      color: colorScheme.onSurfaceVariant,
                    ),
                  ),
                ],
                if (isPubliclyFlagged(userData)) ...[
                  const SizedBox(height: 8),
                  PublicSafetyBadge.fromData(userData),
                ],
              ],
            );

            final actions = _FriendActions(
              busy: _busy,
              onViewProfile: _openProfile,
              onMessage: () => _openMessage(displayName),
              onUnfriend: () => _confirmUnfriend(displayName),
            );

            if (isNarrow) {
              return Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  avatar,
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        nameBlock,
                        const SizedBox(height: 12),
                        actions,
                      ],
                    ),
                  ),
                ],
              );
            }

            return Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                avatar,
                const SizedBox(width: 14),
                Expanded(child: nameBlock),
                const SizedBox(width: 12),
                actions,
              ],
            );
          },
        ),
      ),
    );
  }
}

class _FriendActions extends StatelessWidget {
  final bool busy;
  final VoidCallback onViewProfile;
  final VoidCallback onMessage;
  final VoidCallback onUnfriend;

  const _FriendActions({
    required this.busy,
    required this.onViewProfile,
    required this.onMessage,
    required this.onUnfriend,
  });

  @override
  Widget build(BuildContext context) {
    final isNarrow =
        MediaQuery.sizeOf(context).width < ResponsiveAppShell.desktopBreakpoint;

    return Wrap(
      spacing: 8,
      runSpacing: 8,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        TextButton(
          onPressed: busy ? null : onViewProfile,
          style: TextButton.styleFrom(
            foregroundColor: const Color(0xFF5548F5),
            padding: const EdgeInsets.symmetric(horizontal: 10),
            minimumSize: const Size(0, 36),
            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
          ),
          child: const Text(
            'View Profile',
            style: TextStyle(fontWeight: FontWeight.w600, fontSize: 12.5),
          ),
        ),
        OutlinedButton.icon(
          onPressed: busy ? null : onMessage,
          icon: const Icon(Icons.message_outlined, size: 16),
          label: const Text(
            'Message',
            style: TextStyle(fontWeight: FontWeight.w600, fontSize: 12.5),
          ),
          style: OutlinedButton.styleFrom(
            foregroundColor: const Color(0xFF5548F5),
            side: const BorderSide(color: Color(0xFF5548F5)),
            padding: EdgeInsets.symmetric(
              horizontal: isNarrow ? 12 : 14,
              vertical: 10,
            ),
            minimumSize: const Size(0, 36),
            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(10),
            ),
          ),
        ),
        OutlinedButton.icon(
          onPressed: busy ? null : onUnfriend,
          icon: busy
              ? const SizedBox(
                  width: 14,
                  height: 14,
                  child: CircularProgressIndicator(
                    strokeWidth: 2,
                    color: Color(0xFFB91C1C),
                  ),
                )
              : const Icon(Icons.person_remove_outlined, size: 16),
          label: Text(
            busy ? 'Removing…' : 'Unfriend',
            style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 12.5),
          ),
          style: OutlinedButton.styleFrom(
            foregroundColor: const Color(0xFFB91C1C),
            side: const BorderSide(color: Color(0xFFB91C1C)),
            padding: EdgeInsets.symmetric(
              horizontal: isNarrow ? 12 : 14,
              vertical: 10,
            ),
            minimumSize: const Size(0, 36),
            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(10),
            ),
          ),
        ),
      ],
    );
  }
}

/// Incoming request card with optional flagged-user safety warning.
class _IncomingFriendRequestTile extends StatefulWidget {
  final String senderId;
  final String currentUserId;

  const _IncomingFriendRequestTile({
    super.key,
    required this.senderId,
    required this.currentUserId,
  });

  @override
  State<_IncomingFriendRequestTile> createState() =>
      _IncomingFriendRequestTileState();
}

class _IncomingFriendRequestTileState extends State<_IncomingFriendRequestTile> {
  late final Stream<DocumentSnapshot<Map<String, dynamic>>> _userStream;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _userStream = UserService.userStream(widget.senderId);
  }

  Future<void> _runAction(Future<void> Function() action) async {
    if (_busy) return;
    setState(() => _busy = true);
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
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _handleAccept(PublicUserRiskSummary risk) async {
    if (risk.isFlagged) {
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('Accept friend request?'),
          content: const Text(
            'This user has safety warnings or confirmed violations. '
            'Do you still want to accept this request?',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              style: FilledButton.styleFrom(
                backgroundColor: const Color(0xFF5548F5),
                foregroundColor: Colors.white,
              ),
              child: const Text('Accept Anyway'),
            ),
          ],
        ),
      );
      if (confirmed != true || !mounted) return;
    }

    await _runAction(
      () => FriendRequestService.acceptRequest(
        currentUserId: widget.currentUserId,
        otherUserId: widget.senderId,
      ),
    );
  }

  void _openProfile() {
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => ProfilePage(userId: widget.senderId),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final isNarrow =
        MediaQuery.sizeOf(context).width < ResponsiveAppShell.desktopBreakpoint;

    return Material(
      color: colorScheme.surface,
      elevation: 1.5,
      shadowColor: Colors.black.withValues(alpha: 0.08),
      borderRadius: BorderRadius.circular(16),
      child: Container(
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(16),
          border: Border.all(
            color: const Color(0xFF5548F5).withValues(alpha: 0.12),
          ),
        ),
        padding: EdgeInsets.fromLTRB(
          isNarrow ? 14 : 16,
          isNarrow ? 14 : 16,
          isNarrow ? 14 : 16,
          isNarrow ? 14 : 16,
        ),
        child: StreamBuilder<DocumentSnapshot<Map<String, dynamic>>>(
          stream: _userStream,
          builder: (context, userSnap) {
            final userData = userSnap.data?.data();
            final missing =
                userSnap.hasData && !(userSnap.data?.exists ?? false);
            final risk = UserService.publicRiskSummaryFromData(userData);
            final fullName = userData?['fullName']?.toString() ?? '';
            final username = userData?['username']?.toString() ?? '';
            final email = userData?['email']?.toString() ?? '';
            final displayName = missing
                ? 'Deleted user'
                : (fullName.isNotEmpty
                    ? fullName
                    : (username.isNotEmpty ? username : 'User'));
            final subtitle = username.isNotEmpty
                ? '@$username'
                : (email.isNotEmpty ? email : '');
            final avatarImage = profileImageProvider(
              profileImageUrl: userData?['profileImageUrl']?.toString(),
              profileImageBase64: userData?['profileImageBase64']?.toString(),
            );

            final avatarRadius = isNarrow ? 26.0 : 28.0;
            final avatar = GestureDetector(
              onTap: _openProfile,
              child: CircleAvatar(
                radius: avatarRadius,
                backgroundColor: const Color(0xFF5548F5),
                backgroundImage: avatarImage,
                child: avatarImage == null
                    ? Text(
                        displayName.isNotEmpty
                            ? displayName[0].toUpperCase()
                            : '?',
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 16,
                          fontWeight: FontWeight.w700,
                        ),
                      )
                    : null,
              ),
            );

            final nameBlock = Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  displayName,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontWeight: FontWeight.w700,
                    fontSize: isNarrow ? 15.5 : 16.5,
                    color: colorScheme.onSurface,
                  ),
                ),
                if (subtitle.isNotEmpty) ...[
                  const SizedBox(height: 3),
                  Text(
                    subtitle,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 12.5,
                      color: colorScheme.onSurfaceVariant,
                    ),
                  ),
                ],
                if (isPubliclyFlagged(userData)) ...[
                  const SizedBox(height: 8),
                  PublicSafetyBadge.fromData(userData, compact: false),
                ],
              ],
            );

            final actions = _busy
                ? const Padding(
                    padding: EdgeInsets.all(8),
                    child: SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    ),
                  )
                : _IncomingActions(
                    onAccept: () => _handleAccept(risk),
                    onDecline: () => _runAction(
                      () => FriendRequestService.declineRequest(
                        currentUserId: widget.currentUserId,
                        otherUserId: widget.senderId,
                      ),
                    ),
                    onViewProfile: _openProfile,
                  );

            final header = isNarrow
                ? Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      avatar,
                      const SizedBox(width: 14),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            nameBlock,
                            const SizedBox(height: 12),
                            actions,
                          ],
                        ),
                      ),
                    ],
                  )
                : Row(
                    crossAxisAlignment: CrossAxisAlignment.center,
                    children: [
                      avatar,
                      const SizedBox(width: 14),
                      Expanded(child: nameBlock),
                      const SizedBox(width: 12),
                      actions,
                    ],
                  );

            if (!isPubliclyFlagged(userData)) {
              return header;
            }

            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                header,
                const SizedBox(height: 12),
                PublicSafetyBanner(userData: userData),
              ],
            );
          },
        ),
      ),
    );
  }
}

class _FriendUserTile extends StatelessWidget {
  final String otherUserId;
  final Widget actions;
  final String? subtitleOverride;
  final bool showPublicSafety;

  const _FriendUserTile({
    super.key,
    required this.otherUserId,
    required this.actions,
    this.subtitleOverride,
    this.showPublicSafety = false,
  });

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final isNarrow =
        MediaQuery.sizeOf(context).width < ResponsiveAppShell.desktopBreakpoint;

    return Material(
      color: colorScheme.surface,
      elevation: 1.5,
      shadowColor: Colors.black.withValues(alpha: 0.08),
      borderRadius: BorderRadius.circular(16),
      child: Container(
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(16),
          border: Border.all(
            color: const Color(0xFF5548F5).withValues(alpha: 0.12),
          ),
        ),
        padding: EdgeInsets.symmetric(
          horizontal: isNarrow ? 14 : 16,
          vertical: isNarrow ? 12 : 14,
        ),
        child: StreamBuilder<DocumentSnapshot<Map<String, dynamic>>>(
          stream: UserService.userStream(otherUserId),
          builder: (context, userSnap) {
            final userData = userSnap.data?.data();
            final missing =
                userSnap.hasData && !(userSnap.data?.exists ?? false);
            final fullName = userData?['fullName']?.toString() ?? '';
            final username = userData?['username']?.toString() ?? '';
            final email = userData?['email']?.toString() ?? '';
            final displayName = missing
                ? 'Deleted user'
                : (fullName.isNotEmpty
                    ? fullName
                    : (username.isNotEmpty ? username : 'User'));
            final subtitle = subtitleOverride ??
                (username.isNotEmpty
                    ? '@$username'
                    : (email.isNotEmpty ? email : ''));
            final avatarImage = profileImageProvider(
              profileImageUrl: userData?['profileImageUrl']?.toString(),
              profileImageBase64: userData?['profileImageBase64']?.toString(),
            );

            final avatar = GestureDetector(
              onTap: () {
                Navigator.of(context).push(
                  MaterialPageRoute(
                    builder: (_) => ProfilePage(userId: otherUserId),
                  ),
                );
              },
              child: CircleAvatar(
                radius: isNarrow ? 26 : 28,
                backgroundColor: const Color(0xFF5548F5),
                backgroundImage: avatarImage,
                child: avatarImage == null
                    ? Text(
                        displayName.isNotEmpty
                            ? displayName[0].toUpperCase()
                            : '?',
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 16,
                          fontWeight: FontWeight.w700,
                        ),
                      )
                    : null,
              ),
            );

            final nameBlock = Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  displayName,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontWeight: FontWeight.w700,
                    fontSize: isNarrow ? 15.5 : 16.5,
                    color: colorScheme.onSurface,
                  ),
                ),
                if (subtitle.isNotEmpty) ...[
                  const SizedBox(height: 3),
                  Text(
                    subtitle,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 12.5,
                      color: colorScheme.onSurfaceVariant,
                    ),
                  ),
                ],
                if (showPublicSafety && isPubliclyFlagged(userData)) ...[
                  const SizedBox(height: 8),
                  PublicSafetyBadge.fromData(userData, compact: false),
                ],
              ],
            );

            final header = isNarrow
                ? Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      avatar,
                      const SizedBox(width: 14),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            nameBlock,
                            const SizedBox(height: 12),
                            actions,
                          ],
                        ),
                      ),
                    ],
                  )
                : Row(
                    crossAxisAlignment: CrossAxisAlignment.center,
                    children: [
                      avatar,
                      const SizedBox(width: 14),
                      Expanded(child: nameBlock),
                      const SizedBox(width: 12),
                      actions,
                    ],
                  );

            if (!(showPublicSafety && isPubliclyFlagged(userData))) {
              return header;
            }

            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                header,
                const SizedBox(height: 12),
                PublicSafetyBanner(userData: userData),
              ],
            );
          },
        ),
      ),
    );
  }
}

class _IncomingActions extends StatelessWidget {
  final VoidCallback onAccept;
  final VoidCallback onDecline;
  final VoidCallback onViewProfile;

  const _IncomingActions({
    required this.onAccept,
    required this.onDecline,
    required this.onViewProfile,
  });

  @override
  Widget build(BuildContext context) {
    final isNarrow =
        MediaQuery.sizeOf(context).width < ResponsiveAppShell.desktopBreakpoint;

    return Wrap(
      spacing: 10,
      runSpacing: 8,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        FilledButton(
          onPressed: onAccept,
          style: FilledButton.styleFrom(
            backgroundColor: const Color(0xFF5548F5),
            foregroundColor: Colors.white,
            padding: EdgeInsets.symmetric(
              horizontal: isNarrow ? 16 : 18,
              vertical: isNarrow ? 10 : 11,
            ),
            minimumSize: const Size(0, 36),
            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(10),
            ),
          ),
          child: const Text(
            'Accept',
            style: TextStyle(fontWeight: FontWeight.w700, fontSize: 13),
          ),
        ),
        OutlinedButton(
          onPressed: onDecline,
          style: OutlinedButton.styleFrom(
            foregroundColor: Theme.of(context).colorScheme.onSurface,
            side: BorderSide(
              color: Theme.of(context).colorScheme.outlineVariant,
            ),
            padding: EdgeInsets.symmetric(
              horizontal: isNarrow ? 16 : 18,
              vertical: isNarrow ? 10 : 11,
            ),
            minimumSize: const Size(0, 36),
            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(10),
            ),
          ),
          child: const Text(
            'Decline',
            style: TextStyle(fontWeight: FontWeight.w600, fontSize: 13),
          ),
        ),
        TextButton(
          onPressed: onViewProfile,
          style: TextButton.styleFrom(
            foregroundColor: const Color(0xFF5548F5),
            padding: const EdgeInsets.symmetric(horizontal: 10),
            minimumSize: const Size(0, 36),
            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
          ),
          child: const Text(
            'View Profile',
            style: TextStyle(fontWeight: FontWeight.w600, fontSize: 12.5),
          ),
        ),
      ],
    );
  }
}

class _SentActions extends StatelessWidget {
  final VoidCallback onCancel;
  final VoidCallback onViewProfile;

  const _SentActions({
    required this.onCancel,
    required this.onViewProfile,
  });

  @override
  Widget build(BuildContext context) {
    return Wrap(
      spacing: 4,
      runSpacing: 4,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        TextButton(
          onPressed: onCancel,
          style: TextButton.styleFrom(
            foregroundColor: Theme.of(context).colorScheme.onSurfaceVariant,
            padding: const EdgeInsets.symmetric(horizontal: 8),
            minimumSize: const Size(0, 34),
            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
          ),
          child: const Text(
            'Cancel Request',
            style: TextStyle(fontWeight: FontWeight.w600, fontSize: 13),
          ),
        ),
        TextButton(
          onPressed: onViewProfile,
          style: TextButton.styleFrom(
            foregroundColor: const Color(0xFF5548F5),
            padding: const EdgeInsets.symmetric(horizontal: 8),
            minimumSize: const Size(0, 34),
            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
          ),
          child: const Text(
            'View Profile',
            style: TextStyle(fontWeight: FontWeight.w600, fontSize: 12),
          ),
        ),
      ],
    );
  }
}

class _EmptyState extends StatelessWidget {
  final String message;

  const _EmptyState({required this.message});

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Text(
          message,
          textAlign: TextAlign.center,
          style: const TextStyle(color: Color(0xFF64748B), fontSize: 16),
        ),
      ),
    );
  }
}

class _ErrorState extends StatelessWidget {
  final String message;

  const _ErrorState({required this.message});

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Text(
          message,
          textAlign: TextAlign.center,
          style: TextStyle(
            color: Theme.of(context).colorScheme.error,
            fontSize: 14,
            fontWeight: FontWeight.w600,
          ),
        ),
      ),
    );
  }
}
