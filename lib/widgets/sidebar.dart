import 'package:flutter/material.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:cloud_firestore/cloud_firestore.dart';

import '../services/admin_service.dart';
import '../services/auth_service.dart';
import '../services/chat_service.dart';
import '../services/friend_request_service.dart';
import '../services/notification_service.dart';
import '../services/user_service.dart';
import '../theme/app_theme.dart';
import '../utils/media_helpers.dart';
import 'sidebar_item.dart';

class SideBar extends StatelessWidget {
  final String activeRoute;
  final bool inDrawer;

  const SideBar({super.key, required this.activeRoute, this.inDrawer = false});

  Future<void> _logout(BuildContext context) async {
    await AuthService.signOut();

    if (!context.mounted) return;
    Navigator.of(context).pushNamedAndRemoveUntil('/login', (route) => false);
  }

  void _openProfile(BuildContext context) {
    if (inDrawer) Navigator.pop(context);
    Navigator.pushReplacementNamed(context, '/profile');
  }

  void _openEditProfile(BuildContext context) {
    if (inDrawer) Navigator.pop(context);
    Navigator.pushReplacementNamed(context, '/profile');
  }

  @override
  Widget build(BuildContext context) {
    final userId = FirebaseAuth.instance.currentUser?.uid;

    return Container(
      width: inDrawer ? double.infinity : 280,
      color: AppTheme.sidebarColor,
      child: SafeArea(
        child: Column(
          children: [
            const SizedBox(height: 18),
            if (userId == null)
              const _SidebarProfilePlaceholder()
            else
              _SidebarProfileSection(
                userId: userId,
                onTap: () => _openProfile(context),
                onCameraTap: () => _openEditProfile(context),
              ),
            const SizedBox(height: 18),
            Expanded(
              child: SingleChildScrollView(
                padding: const EdgeInsets.only(bottom: 12),
                child: StreamBuilder<bool>(
                  stream: userId == null
                      ? Stream.value(false)
                      : AdminService.isAdminStream(userId),
                  builder: (context, adminSnap) {
                    final isAdmin = adminSnap.data == true;

                    // Admin sidebar: Feed, Admin Dashboard, Live Moderation, Profile.
                    // Settings + Logout remain in the footer for everyone.
                    if (isAdmin) {
                      return Column(
                        children: [
                          SidebarItem(
                            icon: Icons.home,
                            title: "Feed",
                            route: "/feed",
                            activeRoute: activeRoute,
                            inDrawer: inDrawer,
                          ),
                          SidebarItem(
                            icon: Icons.admin_panel_settings_outlined,
                            title: "Admin Dashboard",
                            route: "/admin",
                            activeRoute: activeRoute,
                            inDrawer: inDrawer,
                          ),
                          SidebarItem(
                            icon: Icons.record_voice_over_outlined,
                            title: "Live Moderation",
                            route: "/live-moderation",
                            activeRoute: activeRoute,
                            inDrawer: inDrawer,
                          ),
                          SidebarItem(
                            icon: Icons.person_outline,
                            title: "Profile",
                            route: "/profile",
                            activeRoute: activeRoute,
                            inDrawer: inDrawer,
                          ),
                        ],
                      );
                    }

                    // Normal-user sidebar — Live Moderation is admin-only.
                    return Column(
                      children: [
                        SidebarItem(
                          icon: Icons.home,
                          title: "Feed",
                          route: "/feed",
                          activeRoute: activeRoute,
                          inDrawer: inDrawer,
                        ),
                        SidebarItem(
                          icon: Icons.add_box_outlined,
                          title: "Create Post",
                          route: "/create-post",
                          activeRoute: activeRoute,
                          inDrawer: inDrawer,
                        ),
                        if (userId == null)
                          SidebarItem(
                            icon: Icons.message_outlined,
                            title: "Messages",
                            route: "/messages",
                            activeRoute: activeRoute,
                            inDrawer: inDrawer,
                          )
                        else
                          StreamBuilder<int>(
                            stream: ChatService.totalUnreadStream(userId),
                            builder: (context, snap) => SidebarItem(
                              icon: Icons.message_outlined,
                              title: "Messages",
                              route: "/messages",
                              activeRoute: activeRoute,
                              inDrawer: inDrawer,
                              badgeCount: snap.data,
                            ),
                          ),
                        SidebarItem(
                          icon: Icons.call_outlined,
                          title: "Calls",
                          route: "/calls",
                          activeRoute: activeRoute,
                          inDrawer: inDrawer,
                        ),
                        if (userId == null)
                          SidebarItem(
                            icon: Icons.notifications_outlined,
                            title: "Notifications",
                            route: "/notifications",
                            activeRoute: activeRoute,
                            inDrawer: inDrawer,
                          )
                        else
                          StreamBuilder<int>(
                            stream:
                                NotificationService.unreadCountStream(userId),
                            builder: (context, snap) => SidebarItem(
                              icon: Icons.notifications_outlined,
                              title: "Notifications",
                              route: "/notifications",
                              activeRoute: activeRoute,
                              inDrawer: inDrawer,
                              badgeCount: snap.data,
                            ),
                          ),
                        if (userId == null)
                          SidebarItem(
                            icon: Icons.person_add_alt_1_outlined,
                            title: "Friend Requests",
                            route: "/friend-requests",
                            activeRoute: activeRoute,
                            inDrawer: inDrawer,
                          )
                        else
                          StreamBuilder<int>(
                            stream: FriendRequestService
                                .pendingIncomingCountStream(userId),
                            builder: (context, snap) {
                              final count =
                                  snap.hasError ? 0 : (snap.data ?? 0);
                              return SidebarItem(
                                icon: Icons.person_add_alt_1_outlined,
                                title: "Friend Requests",
                                route: "/friend-requests",
                                activeRoute: activeRoute,
                                inDrawer: inDrawer,
                                badgeCount: count,
                              );
                            },
                          ),
                        SidebarItem(
                          icon: Icons.history,
                          title: "Activity",
                          route: "/activity",
                          activeRoute: activeRoute,
                          inDrawer: inDrawer,
                        ),
                        if (userId == null)
                          SidebarItem(
                            icon: Icons.shield_outlined,
                            title: "Safety & Warnings",
                            route: "/safety-warnings",
                            activeRoute: activeRoute,
                            inDrawer: inDrawer,
                          )
                        else
                          StreamBuilder<int>(
                            stream:
                                AdminService.unreadWarningsCountStream(userId),
                            builder: (context, snap) => SidebarItem(
                              icon: Icons.shield_outlined,
                              title: "Safety & Warnings",
                              route: "/safety-warnings",
                              activeRoute: activeRoute,
                              inDrawer: inDrawer,
                              badgeCount: snap.data,
                            ),
                          ),
                        SidebarItem(
                          icon: Icons.podcasts_outlined,
                          title: "Live",
                          route: "/live",
                          activeRoute: activeRoute,
                          inDrawer: inDrawer,
                        ),
                        SidebarItem(
                          icon: Icons.person_outline,
                          title: "Profile",
                          route: "/profile",
                          activeRoute: activeRoute,
                          inDrawer: inDrawer,
                        ),
                      ],
                    );
                  },
                ),
              ),
            ),
            Container(
              padding: const EdgeInsets.fromLTRB(0, 8, 0, 8),
              decoration: const BoxDecoration(
                border: Border(top: BorderSide(color: Color(0xFF334155))),
              ),
              child: Column(
                children: [
                  SidebarItem(
                    icon: Icons.settings_outlined,
                    title: "Settings",
                    route: "/settings",
                    activeRoute: activeRoute,
                    inDrawer: inDrawer,
                  ),
                  SidebarItem(
                    icon: Icons.logout,
                    title: "Logout",
                    route: "/logout",
                    activeRoute: activeRoute,
                    inDrawer: inDrawer,
                    onTap: () {
                      if (inDrawer) Navigator.pop(context);
                      _logout(context);
                    },
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Keeps a stable user-stream subscription so route changes don't spin forever.
class _SidebarProfileSection extends StatefulWidget {
  final String userId;
  final VoidCallback onTap;
  final VoidCallback onCameraTap;

  const _SidebarProfileSection({
    required this.userId,
    required this.onTap,
    required this.onCameraTap,
  });

  @override
  State<_SidebarProfileSection> createState() => _SidebarProfileSectionState();
}

class _SidebarProfileSectionState extends State<_SidebarProfileSection> {
  late final Stream<DocumentSnapshot<Map<String, dynamic>>> _userStream;

  @override
  void initState() {
    super.initState();
    _userStream = UserService.userStream(widget.userId);
  }

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<DocumentSnapshot<Map<String, dynamic>>>(
      stream: _userStream,
      builder: (context, snapshot) {
        // Prefer last data over a waiting spinner (shared stream replays).
        if (!snapshot.hasData &&
            snapshot.connectionState == ConnectionState.waiting) {
          return const _SidebarProfileLoading();
        }

        final data = snapshot.data?.data();
        final fullName = data?['fullName']?.toString() ?? '';
        final username = data?['username']?.toString() ?? '';
        final email =
            data?['email']?.toString() ??
            FirebaseAuth.instance.currentUser?.email ??
            '';
        final displayName = fullName.isNotEmpty
            ? fullName
            : (username.isNotEmpty ? username : 'User');
        final avatarImage = profileImageProvider(
          profileImageUrl: data?['profileImageUrl']?.toString(),
          profileImageBase64: data?['profileImageBase64']?.toString(),
        );

        return _SidebarProfileHeader(
          displayName: displayName,
          username: username,
          email: email,
          avatarImage: avatarImage,
          onTap: widget.onTap,
          onCameraTap: widget.onCameraTap,
        );
      },
    );
  }
}

class _SidebarProfileLoading extends StatelessWidget {
  const _SidebarProfileLoading();

  static const double _avatarSize = 88;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final skeletonColor = colorScheme.surfaceContainerHighest;

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 8),
      child: Column(
        children: [
          Container(
            width: _avatarSize,
            height: _avatarSize,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: skeletonColor,
            ),
            child: Center(
              child: SizedBox(
                width: 22,
                height: 22,
                child: CircularProgressIndicator(
                  strokeWidth: 2,
                  color: colorScheme.primary,
                ),
              ),
            ),
          ),
          const SizedBox(height: 14),
          Container(
            width: 140,
            height: 16,
            decoration: BoxDecoration(
              color: skeletonColor,
              borderRadius: BorderRadius.circular(8),
            ),
          ),
          const SizedBox(height: 8),
          Container(
            width: 100,
            height: 12,
            decoration: BoxDecoration(
              color: skeletonColor,
              borderRadius: BorderRadius.circular(8),
            ),
          ),
        ],
      ),
    );
  }
}

class _SidebarProfilePlaceholder extends StatelessWidget {
  const _SidebarProfilePlaceholder();

  @override
  Widget build(BuildContext context) {
    final titleColor = _SidebarProfileColors.primaryText(context);

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 8),
      child: Column(
        children: [
          _SidebarProfileAvatar(size: 88, avatarImage: null),
          const SizedBox(height: 14),
          Text(
            'Guest',
            textAlign: TextAlign.center,
            style: TextStyle(
              color: titleColor,
              fontSize: 18,
              fontWeight: FontWeight.w700,
            ),
          ),
        ],
      ),
    );
  }
}

class _SidebarProfileColors {
  static Color primaryText(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    return Theme.of(context).brightness == Brightness.light
        ? colorScheme.onInverseSurface
        : colorScheme.onSurface;
  }

  static Color mutedText(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    return Theme.of(context).brightness == Brightness.light
        ? colorScheme.onInverseSurface.withValues(alpha: 0.68)
        : colorScheme.onSurfaceVariant;
  }
}

class _SidebarProfileAvatar extends StatelessWidget {
  final double size;
  final ImageProvider? avatarImage;

  const _SidebarProfileAvatar({required this.size, required this.avatarImage});

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;

    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        border: Border.all(
          color: colorScheme.outlineVariant.withValues(alpha: 0.45),
          width: 2,
        ),
      ),
      child: ClipOval(
        child: avatarImage != null
            ? Image(
                image: avatarImage!,
                fit: BoxFit.cover,
                width: size,
                height: size,
              )
            : ColoredBox(
                color: colorScheme.primary,
                child: Icon(
                  Icons.person,
                  size: size * 0.44,
                  color: colorScheme.onPrimary,
                ),
              ),
      ),
    );
  }
}

class _SidebarCameraBadge extends StatelessWidget {
  final VoidCallback onTap;

  const _SidebarCameraBadge({required this.onTap});

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    const badgeSize = 28.0;

    return Material(
      color: colorScheme.primary,
      shape: CircleBorder(
        side: BorderSide(color: colorScheme.surface, width: 2),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        customBorder: const CircleBorder(),
        child: SizedBox(
          width: badgeSize,
          height: badgeSize,
          child: Icon(
            Icons.camera_alt_outlined,
            size: 14,
            color: colorScheme.onPrimary,
          ),
        ),
      ),
    );
  }
}

class _SidebarProfileHeader extends StatelessWidget {
  final String displayName;
  final String username;
  final String email;
  final ImageProvider? avatarImage;
  final VoidCallback onTap;
  final VoidCallback onCameraTap;

  const _SidebarProfileHeader({
    required this.displayName,
    required this.username,
    required this.email,
    required this.avatarImage,
    required this.onTap,
    required this.onCameraTap,
  });

  static const double _avatarSize = 88;

  String get _subtitle {
    final trimmedUsername = username.trim();
    if (trimmedUsername.isNotEmpty) return '@$trimmedUsername';
    final trimmedEmail = email.trim();
    if (trimmedEmail.isNotEmpty) return trimmedEmail;
    return '';
  }

  @override
  Widget build(BuildContext context) {
    final subtitle = _subtitle;
    final titleColor = _SidebarProfileColors.primaryText(context);
    final mutedColor = _SidebarProfileColors.mutedText(context);

    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(16),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 8),
          child: LayoutBuilder(
            builder: (context, constraints) {
              final useHorizontalLayout = constraints.maxWidth >= 300;

              final avatar = Stack(
                clipBehavior: Clip.none,
                alignment: Alignment.bottomRight,
                children: [
                  _SidebarProfileAvatar(
                    size: _avatarSize,
                    avatarImage: avatarImage,
                  ),
                  Positioned(
                    right: 2,
                    bottom: 2,
                    child: _SidebarCameraBadge(onTap: onCameraTap),
                  ),
                ],
              );

              final textColumn = Column(
                crossAxisAlignment: useHorizontalLayout
                    ? CrossAxisAlignment.start
                    : CrossAxisAlignment.center,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    displayName,
                    textAlign: useHorizontalLayout
                        ? TextAlign.start
                        : TextAlign.center,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: titleColor,
                      fontSize: 18,
                      fontWeight: FontWeight.w700,
                      height: 1.2,
                    ),
                  ),
                  if (subtitle.isNotEmpty) ...[
                    const SizedBox(height: 4),
                    Text(
                      subtitle,
                      textAlign: useHorizontalLayout
                          ? TextAlign.start
                          : TextAlign.center,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(color: mutedColor, fontSize: 13),
                    ),
                  ],
                ],
              );

              if (useHorizontalLayout) {
                return Row(
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: [
                    avatar,
                    const SizedBox(width: 14),
                    Expanded(child: textColumn),
                  ],
                );
              }

              return Column(
                children: [avatar, const SizedBox(height: 14), textColumn],
              );
            },
          ),
        ),
      ),
    );
  }
}
