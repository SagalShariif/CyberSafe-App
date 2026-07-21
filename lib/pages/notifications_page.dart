import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:cloud_firestore/cloud_firestore.dart';

import '../services/notification_service.dart';
import '../services/user_service.dart';
import '../utils/firestore_debug.dart';
import '../utils/media_helpers.dart';
import '../utils/post_navigation.dart';
import '../widgets/mobile_bottom_nav.dart';
import '../widgets/notification_post_preview.dart';
import '../widgets/responsive_app_shell.dart';
import 'profile_page.dart';

String _formatTime(dynamic timestamp) {
  if (timestamp == null) return "Just now";
  final date = timestamp.toDate();
  final now = DateTime.now();
  final diff = now.difference(date);
  if (diff.inMinutes < 1) return "Just now";
  if (diff.inMinutes < 60) return "${diff.inMinutes}m ago";
  if (diff.inHours < 24) return "${diff.inHours}h ago";
  return "${date.day}/${date.month}/${date.year}";
}

void _showNotificationSnackBar(BuildContext context, String message) {
  final bottomInset = MediaQuery.paddingOf(context).bottom;
  final navOffset = MobileBottomNav.contentHeight + bottomInset + 12;

  ScaffoldMessenger.of(context).showSnackBar(
    SnackBar(
      content: Text(message, maxLines: 1, overflow: TextOverflow.ellipsis),
      behavior: SnackBarBehavior.floating,
      duration: const Duration(seconds: 2),
      margin: EdgeInsets.fromLTRB(16, 0, 16, navOffset),
    ),
  );
}

String _cleanupResultMessage(NotificationCleanupResult result) {
  final totalRemoved = result.totalRemoved;
  if (totalRemoved == 0) {
    return 'Cleanup complete: no notifications removed.';
  }
  if (totalRemoved == 1) {
    return 'Cleanup complete: 1 invalid notification removed.';
  }
  return 'Cleanup complete: $totalRemoved notifications removed.';
}

// REMOVE AFTER TESTING — debug-only trigger for notification cleanup.
Future<void> _runDebugNotificationCleanup(
  BuildContext context,
  String userId,
) async {
  final navigator = Navigator.of(context);

  showDialog<void>(
    context: context,
    barrierDismissible: false,
    builder: (_) => const Center(
      child: CircularProgressIndicator(color: Color(0xFF5548F5)),
    ),
  );

  try {
    final result = await NotificationService.cleanupSocialNotifications(userId);
    if (!context.mounted) return;
    navigator.pop();
    if (kDebugMode) {
      debugPrint(
        'Notification cleanup: ${result.invalidRemoved} invalid, '
        '${result.duplicatesRemoved} duplicates removed '
        '(${result.totalScanned} scanned)',
      );
    }
    _showNotificationSnackBar(context, _cleanupResultMessage(result));
  } catch (e) {
    if (!context.mounted) return;
    navigator.pop();
    if (kDebugMode) {
      debugPrint('Notification cleanup failed: $e');
    }
    _showNotificationSnackBar(context, 'Cleanup failed.');
  }
}

class NotificationsPage extends StatelessWidget {
  const NotificationsPage({super.key});

  @override
  Widget build(BuildContext context) {
    final user = FirebaseAuth.instance.currentUser;
    if (user == null) {
      Future.microtask(() => Navigator.pushReplacementNamed(context, "/login"));
      return const Scaffold(body: Center(child: CircularProgressIndicator()));
    }

    final theme = Theme.of(context);

    return ResponsiveAppShell(
      activeRoute: "/notifications",
      title: "Notifications",
      backgroundColor: theme.scaffoldBackgroundColor,
      actions: [
        // REMOVE AFTER TESTING — debug-only cleanup button.
        if (kDebugMode)
          TextButton(
            onPressed: () => _runDebugNotificationCleanup(context, user.uid),
            child: const Text(
              'Cleanup notifications',
              style: TextStyle(
                color: Color(0xFF64748B),
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        TextButton(
          onPressed: () => NotificationService.markAllAsRead(user.uid),
          child: const Text(
            "Mark all read",
            style: TextStyle(
              color: Color(0xFF5548F5),
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
      ],
      child: _NotificationsList(userId: user.uid),
    );
  }
}

class _NotificationsList extends StatefulWidget {
  final String userId;

  const _NotificationsList({required this.userId});

  @override
  State<_NotificationsList> createState() => _NotificationsListState();
}

class _NotificationsListState extends State<_NotificationsList> {
  late Stream<QuerySnapshot<Map<String, dynamic>>> _stream;
  int _streamGeneration = 0;

  @override
  void initState() {
    super.initState();
    _resetStream();
  }

  void _resetStream() {
    _stream = NotificationService.notificationsStream(widget.userId);
  }

  void _retry() {
    setState(() {
      _streamGeneration += 1;
      _resetStream();
    });
  }

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
      key: ValueKey(_streamGeneration),
      stream: _stream,
      builder: (context, snapshot) {
        if (snapshot.hasError) {
          logFirestoreStreamError(
            'notifications query (userId=${widget.userId})',
            snapshot.error!,
            snapshot.stackTrace,
          );
          return Center(
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    formatFirestoreErrorForUi(snapshot.error!),
                    style: const TextStyle(
                      color: Color(0xFF64748B),
                      fontSize: 16,
                      fontWeight: FontWeight.w600,
                    ),
                    textAlign: TextAlign.center,
                  ),
                  const SizedBox(height: 16),
                  FilledButton(
                    onPressed: _retry,
                    style: FilledButton.styleFrom(
                      backgroundColor: const Color(0xFF5548F5),
                    ),
                    child: const Text('Retry'),
                  ),
                ],
              ),
            ),
          );
        }

        if (snapshot.connectionState == ConnectionState.waiting &&
            !snapshot.hasData) {
          return const Center(
            child: CircularProgressIndicator(color: Color(0xFF5548F5)),
          );
        }

        if (!snapshot.hasData) {
          return const Center(
            child: Text(
              "No notifications yet",
              style: TextStyle(color: Color(0xFF64748B), fontSize: 16),
            ),
          );
        }

        final notifications = NotificationService.filterAndDedupeNotifications(
          snapshot.data!.docs,
          widget.userId,
        );

        if (notifications.isEmpty) {
          return const Center(
            child: Text(
              "No notifications yet",
              style: TextStyle(color: Color(0xFF64748B), fontSize: 16),
            ),
          );
        }

        return ListView.separated(
          padding: const EdgeInsets.all(16),
          itemCount: notifications.length,
          separatorBuilder: (_, __) => const SizedBox(height: 8),
          itemBuilder: (context, index) {
            final doc = notifications[index];
            final data = doc.data();
            return _NotificationTile(
              userId: widget.userId,
              notificationId: doc.id,
              data: data,
            );
          },
        );
      },
    );
  }
}

class _NotificationTile extends StatelessWidget {
  final String userId;
  final String notificationId;
  final Map<String, dynamic> data;

  const _NotificationTile({
    required this.userId,
    required this.notificationId,
    required this.data,
  });

  IconData _iconForType(String type) {
    switch (type) {
      case "like":
        return Icons.favorite;
      case "comment":
        return Icons.chat_bubble_outline;
      case "follow":
        return Icons.person_add_outlined;
      default:
        return Icons.notifications_outlined;
    }
  }

  Widget? _buildPostPreview() {
    final postId = data['postId']?.toString();
    if (postId == null || postId.isEmpty) return null;

    return NotificationPostPreview(
      postId: postId,
      legacyFileUrl: data['postFileUrl']?.toString(),
      legacyFileType: data['postFileType']?.toString(),
      legacyPostText: data['postText']?.toString(),
    );
  }

  Future<void> _handleTap(BuildContext context) async {
    final isRead = data["isRead"] == true;
    final type = data["type"]?.toString() ?? "";
    final actorId = NotificationService.actorIdFrom(data);
    final postId = data["postId"] as String?;

    if (!isRead) {
      await NotificationService.markAsRead(userId, notificationId);
    }
    if (!context.mounted) return;

    if (type == "follow" && actorId != null) {
      Navigator.of(
        context,
      ).push(MaterialPageRoute(builder: (_) => ProfilePage(userId: actorId)));
    } else if ((type == "like" || type == "comment") && postId != null) {
      await openPostById(context, postId);
    } else if (actorId != null) {
      Navigator.of(
        context,
      ).push(MaterialPageRoute(builder: (_) => ProfilePage(userId: actorId)));
    }
  }

  void _openSenderProfile(BuildContext context) {
    final actorId = NotificationService.actorIdFrom(data);
    if (actorId == null) return;
    Navigator.of(
      context,
    ).push(MaterialPageRoute(builder: (_) => ProfilePage(userId: actorId)));
  }

  @override
  Widget build(BuildContext context) {
    final isRead = data["isRead"] == true;
    final type = data["type"]?.toString() ?? "";
    final actorId = NotificationService.actorIdFrom(data);
    final senderName = data["senderName"]?.toString() ?? "Someone";
    final message = data["message"]?.toString() ?? "";
    final showPreview = type == "like" || type == "comment";
    final preview = showPreview ? _buildPostPreview() : null;
    final colorScheme = Theme.of(context).colorScheme;

    return Material(
      color: isRead
          ? colorScheme.surface
          : colorScheme.primaryContainer.withValues(alpha: 0.35),
      borderRadius: BorderRadius.circular(12),
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: () => _handleTap(context),
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (actorId != null)
                GestureDetector(
                  onTap: () => _openSenderProfile(context),
                  child: StreamBuilder<DocumentSnapshot<Map<String, dynamic>>>(
                    stream: UserService.userStream(actorId),
                    builder: (context, userSnap) {
                      final userData = userSnap.data?.data();
                      final name = userData?["fullName"] ?? senderName;
                      final profileImageUrl =
                          userData?["profileImageUrl"]?.toString() ?? "";
                      final profileImageBase64 =
                          userData?["profileImageBase64"]?.toString() ?? "";
                      final avatarImage = profileImageProvider(
                        profileImageUrl: profileImageUrl,
                        profileImageBase64: profileImageBase64,
                      );

                      return CircleAvatar(
                        radius: 20,
                        backgroundColor: const Color(0xFF5548F5),
                        backgroundImage: avatarImage,
                        child: avatarImage == null
                            ? Text(
                                name.isNotEmpty ? name[0].toUpperCase() : "?",
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontSize: 14,
                                ),
                              )
                            : null,
                      );
                    },
                  ),
                )
              else
                Icon(
                  _iconForType(type),
                  color: const Color(0xFF5548F5),
                  size: 22,
                ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    GestureDetector(
                      onTap: actorId != null
                          ? () => _openSenderProfile(context)
                          : null,
                      child: Text(
                        message,
                        style: TextStyle(
                          fontWeight: isRead
                              ? FontWeight.w400
                              : FontWeight.w600,
                          color: colorScheme.onSurface,
                        ),
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      _formatTime(data["createdAt"]),
                      style: TextStyle(
                        color: colorScheme.onSurfaceVariant,
                        fontSize: 12,
                      ),
                    ),
                  ],
                ),
              ),
              if (preview != null) ...[const SizedBox(width: 10), preview],
              if (!isRead) ...[
                const SizedBox(width: 8),
                Container(
                  width: 8,
                  height: 8,
                  decoration: const BoxDecoration(
                    color: Color(0xFF5548F5),
                    shape: BoxShape.circle,
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
