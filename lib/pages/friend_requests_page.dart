import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';

import '../services/friend_request_service.dart';
import '../services/user_service.dart';
import '../utils/firestore_debug.dart';
import '../utils/media_helpers.dart';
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

class _IncomingTabState extends State<_IncomingTab> {
  String? _busyUserId;

  Future<void> _runAction({
    required String otherUserId,
    required Future<void> Function() action,
  }) async {
    if (_busyUserId != null) return;
    setState(() => _busyUserId = otherUserId);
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
      if (mounted) setState(() => _busyUserId = null);
    }
  }

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<List<QueryDocumentSnapshot<Map<String, dynamic>>>>(
      stream: FriendRequestService.incomingPendingStream(widget.userId),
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
          separatorBuilder: (_, __) => const SizedBox(height: 8),
          itemBuilder: (context, index) {
            final data = docs[index].data();
            final senderId = data['senderId']?.toString() ?? '';
            if (senderId.isEmpty) return const SizedBox.shrink();
            final busy = _busyUserId == senderId;

            return _IncomingFriendRequestTile(
              senderId: senderId,
              busy: busy,
              onAccept: () => _runAction(
                otherUserId: senderId,
                action: () => FriendRequestService.acceptRequest(
                  currentUserId: widget.userId,
                  otherUserId: senderId,
                ),
              ),
              onDecline: () => _runAction(
                otherUserId: senderId,
                action: () => FriendRequestService.declineRequest(
                  currentUserId: widget.userId,
                  otherUserId: senderId,
                ),
              ),
              onViewProfile: () {
                Navigator.of(context).push(
                  MaterialPageRoute(
                    builder: (_) => ProfilePage(userId: senderId),
                  ),
                );
              },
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

class _SentTabState extends State<_SentTab> {
  String? _busyUserId;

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
    return StreamBuilder<List<QueryDocumentSnapshot<Map<String, dynamic>>>>(
      stream: FriendRequestService.outgoingPendingStream(widget.userId),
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
          separatorBuilder: (_, __) => const SizedBox(height: 8),
          itemBuilder: (context, index) {
            final data = docs[index].data();
            final receiverId = data['receiverId']?.toString() ?? '';
            if (receiverId.isEmpty) return const SizedBox.shrink();
            final busy = _busyUserId == receiverId;

            return _FriendUserTile(
              otherUserId: receiverId,
              subtitleOverride: 'Request Sent',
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

class _FriendsTab extends StatelessWidget {
  final String userId;

  const _FriendsTab({required this.userId});

  String _otherUserId(Map<String, dynamic> data) {
    final userIds = data['userIds'];
    if (userIds is List) {
      for (final id in userIds) {
        final value = id?.toString() ?? '';
        if (value.isNotEmpty && value != userId) return value;
      }
    }
    return '';
  }

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
      stream: FriendRequestService.friendshipsStream(userId),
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
          separatorBuilder: (_, __) => const SizedBox(height: 8),
          itemBuilder: (context, index) {
            final otherUserId = _otherUserId(docs[index].data());
            if (otherUserId.isEmpty) return const SizedBox.shrink();

            return _FriendUserTile(
              otherUserId: otherUserId,
              actions: _ViewProfileAction(
                onViewProfile: () {
                  Navigator.of(context).push(
                    MaterialPageRoute(
                      builder: (_) => ProfilePage(userId: otherUserId),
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

/// Incoming request card with optional flagged-user safety warning.
class _IncomingFriendRequestTile extends StatelessWidget {
  final String senderId;
  final bool busy;
  final Future<void> Function() onAccept;
  final Future<void> Function() onDecline;
  final VoidCallback onViewProfile;

  const _IncomingFriendRequestTile({
    required this.senderId,
    required this.busy,
    required this.onAccept,
    required this.onDecline,
    required this.onViewProfile,
  });

  Future<void> _handleAccept(
    BuildContext context,
    PublicUserRiskSummary risk,
  ) async {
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
      if (confirmed != true) return;
    }
    await onAccept();
  }

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final isNarrow =
        MediaQuery.sizeOf(context).width < ResponsiveAppShell.desktopBreakpoint;

    return Material(
      color: colorScheme.surface,
      borderRadius: BorderRadius.circular(12),
      child: Container(
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(12),
          border: Border.all(
            color: const Color(0xFF5548F5).withValues(alpha: 0.18),
          ),
          color: colorScheme.surface,
        ),
        padding: EdgeInsets.symmetric(
          horizontal: isNarrow ? 12 : 14,
          vertical: isNarrow ? 10 : 12,
        ),
        child: StreamBuilder<DocumentSnapshot<Map<String, dynamic>>>(
          stream: UserService.userStream(senderId),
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

            final avatar = GestureDetector(
              onTap: onViewProfile,
              child: CircleAvatar(
                radius: isNarrow ? 22 : 24,
                backgroundColor: const Color(0xFF5548F5),
                backgroundImage: avatarImage,
                child: avatarImage == null
                    ? Text(
                        displayName.isNotEmpty
                            ? displayName[0].toUpperCase()
                            : '?',
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 14,
                        ),
                      )
                    : null,
              ),
            );

            final nameBlock = Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        displayName,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontWeight: FontWeight.w700,
                          fontSize: isNarrow ? 15 : 16,
                          color: colorScheme.onSurface,
                        ),
                      ),
                    ),
                    if (risk.isSuspended) ...[
                      const SizedBox(width: 6),
                      const _SuspendedBadge(),
                    ],
                  ],
                ),
                if (subtitle.isNotEmpty) ...[
                  const SizedBox(height: 2),
                  Text(
                    subtitle,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 12,
                      color: colorScheme.onSurfaceVariant,
                    ),
                  ),
                ],
              ],
            );

            final actions = busy
                ? const Padding(
                    padding: EdgeInsets.all(8),
                    child: SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    ),
                  )
                : _IncomingActions(
                    onAccept: () {
                      _handleAccept(context, risk);
                    },
                    onDecline: () {
                      onDecline();
                    },
                    onViewProfile: onViewProfile,
                  );

            final header = isNarrow
                ? Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      avatar,
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            nameBlock,
                            const SizedBox(height: 8),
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
                      const SizedBox(width: 12),
                      Expanded(child: nameBlock),
                      const SizedBox(width: 8),
                      actions,
                    ],
                  );

            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                header,
                const SizedBox(height: 10),
                if (risk.isFlagged) ...[
                  _FlaggedUserWarningBanner(risk: risk),
                  const SizedBox(height: 8),
                ],
                _PublicRiskSummaryRow(risk: risk),
              ],
            );
          },
        ),
      ),
    );
  }
}

class _SuspendedBadge extends StatelessWidget {
  const _SuspendedBadge();

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: const Color(0xFFB91C1C).withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(6),
        border: Border.all(
          color: const Color(0xFFB91C1C).withValues(alpha: 0.35),
        ),
      ),
      child: const Text(
        'Suspended',
        style: TextStyle(
          color: Color(0xFFB91C1C),
          fontSize: 11,
          fontWeight: FontWeight.w700,
        ),
      ),
    );
  }
}

class _FlaggedUserWarningBanner extends StatelessWidget {
  final PublicUserRiskSummary risk;

  const _FlaggedUserWarningBanner({required this.risk});

  @override
  Widget build(BuildContext context) {
    final message = risk.warningMessage ??
        'Warning: This user has repeated confirmed bullying violations.';

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
      decoration: BoxDecoration(
        color: const Color(0xFFB45309).withValues(alpha: 0.10),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(
          color: const Color(0xFFB45309).withValues(alpha: 0.35),
        ),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Icon(
            Icons.warning_amber_rounded,
            size: 18,
            color: Color(0xFFB45309),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              'Warning: $message',
              style: const TextStyle(
                color: Color(0xFF92400E),
                fontSize: 12.5,
                fontWeight: FontWeight.w600,
                height: 1.35,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _PublicRiskSummaryRow extends StatelessWidget {
  final PublicUserRiskSummary risk;

  const _PublicRiskSummaryRow({required this.risk});

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final muted = colorScheme.onSurfaceVariant;

    Widget chip(String label, String value) {
      return Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
        decoration: BoxDecoration(
          color: colorScheme.surfaceContainerHighest.withValues(alpha: 0.55),
          borderRadius: BorderRadius.circular(6),
        ),
        child: Text.rich(
          TextSpan(
            children: [
              TextSpan(
                text: '$label: ',
                style: TextStyle(
                  fontSize: 11,
                  color: muted,
                  fontWeight: FontWeight.w500,
                ),
              ),
              TextSpan(
                text: value,
                style: TextStyle(
                  fontSize: 11,
                  color: colorScheme.onSurface,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ],
          ),
        ),
      );
    }

    return Wrap(
      spacing: 6,
      runSpacing: 6,
      children: [
        chip('Risk', risk.riskLevel),
        chip('Violations', '${risk.bullyingViolationCount}'),
        chip('Warnings', '${risk.warningCount}'),
        chip('Status', risk.isSuspended ? 'Suspended' : 'Active'),
      ],
    );
  }
}

class _FriendUserTile extends StatelessWidget {
  final String otherUserId;
  final Widget actions;
  final String? subtitleOverride;

  const _FriendUserTile({
    required this.otherUserId,
    required this.actions,
    this.subtitleOverride,
  });

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final isNarrow =
        MediaQuery.sizeOf(context).width < ResponsiveAppShell.desktopBreakpoint;

    return Material(
      color: colorScheme.surface,
      elevation: isNarrow ? 0 : 0,
      borderRadius: BorderRadius.circular(12),
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: null,
        child: Container(
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(12),
            border: Border.all(
              color: const Color(0xFF5548F5).withValues(alpha: 0.18),
            ),
            color: colorScheme.surface,
          ),
          padding: EdgeInsets.symmetric(
            horizontal: isNarrow ? 12 : 14,
            vertical: isNarrow ? 10 : 12,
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
                  radius: isNarrow ? 22 : 24,
                  backgroundColor: const Color(0xFF5548F5),
                  backgroundImage: avatarImage,
                  child: avatarImage == null
                      ? Text(
                          displayName.isNotEmpty
                              ? displayName[0].toUpperCase()
                              : '?',
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 14,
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
                      fontSize: isNarrow ? 15 : 16,
                      color: colorScheme.onSurface,
                    ),
                  ),
                  if (subtitle.isNotEmpty) ...[
                    const SizedBox(height: 2),
                    Text(
                      subtitle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 12,
                        color: colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                ],
              );

              if (isNarrow) {
                return Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    avatar,
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          nameBlock,
                          const SizedBox(height: 8),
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
                  const SizedBox(width: 12),
                  Expanded(child: nameBlock),
                  const SizedBox(width: 8),
                  actions,
                ],
              );
            },
          ),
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
      spacing: 8,
      runSpacing: 6,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        FilledButton(
          onPressed: onAccept,
          style: FilledButton.styleFrom(
            backgroundColor: const Color(0xFF5548F5),
            foregroundColor: Colors.white,
            padding: EdgeInsets.symmetric(
              horizontal: isNarrow ? 14 : 16,
              vertical: isNarrow ? 8 : 10,
            ),
            minimumSize: const Size(0, 34),
            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(8),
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
              horizontal: isNarrow ? 14 : 16,
              vertical: isNarrow ? 8 : 10,
            ),
            minimumSize: const Size(0, 34),
            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(8),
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

class _ViewProfileAction extends StatelessWidget {
  final VoidCallback onViewProfile;

  const _ViewProfileAction({required this.onViewProfile});

  @override
  Widget build(BuildContext context) {
    return TextButton(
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
