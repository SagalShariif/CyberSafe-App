import 'package:flutter/material.dart';
import 'package:firebase_auth/firebase_auth.dart';

import '../services/admin_service.dart';
import '../services/auth_service.dart';
import '../services/chat_service.dart';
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
              StreamBuilder(
                stream: UserService.userStream(userId),
                builder: (context, snapshot) {
                  if (snapshot.connectionState == ConnectionState.waiting &&
                      !snapshot.hasData) {
                    return const _SidebarProfileLoading();
                  }

                  final data = snapshot.data?.data();
                  final fullName = data?['fullName']?.toString() ?? '';
                  final username = data?['username']?.toString() ?? '';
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
                    avatarImage: avatarImage,
                    onTap: () => _openProfile(context),
                  );
                },
              ),
            const SizedBox(height: 18),
            Expanded(
              child: SingleChildScrollView(
                padding: const EdgeInsets.only(bottom: 12),
                child: Column(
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
                        stream: NotificationService.unreadCountStream(userId),
                        builder: (context, snap) => SidebarItem(
                          icon: Icons.notifications_outlined,
                          title: "Notifications",
                          route: "/notifications",
                          activeRoute: activeRoute,
                          inDrawer: inDrawer,
                          badgeCount: snap.data,
                        ),
                      ),
                    SidebarItem(
                      icon: Icons.history,
                      title: "Activity",
                      route: "/activity",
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
                    StreamBuilder<bool>(
                      stream: FirebaseAuth.instance.currentUser == null
                          ? Stream.value(false)
                          : AdminService.isAdminStream(
                              FirebaseAuth.instance.currentUser!.uid,
                            ),
                      builder: (context, adminSnap) {
                        if (adminSnap.data != true) {
                          return const SizedBox.shrink();
                        }

                        return Column(
                          children: [
                            const Padding(
                              padding: EdgeInsets.symmetric(
                                horizontal: 24,
                                vertical: 10,
                              ),
                              child: Divider(color: Color(0xFF334155)),
                            ),
                            SidebarItem(
                              icon: Icons.admin_panel_settings_outlined,
                              title: "Admin",
                              route: "/admin",
                              activeRoute: activeRoute,
                              inDrawer: inDrawer,
                            ),
                          ],
                        );
                      },
                    ),
                  ],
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

class _SidebarProfileLoading extends StatelessWidget {
  const _SidebarProfileLoading();

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 24),
      child: Column(
        children: [
          CircleAvatar(
            radius: 32,
            backgroundColor: const Color(0xFF1E293B),
            child: SizedBox(
              width: 22,
              height: 22,
              child: CircularProgressIndicator(
                strokeWidth: 2,
                color: Theme.of(context).colorScheme.primary,
              ),
            ),
          ),
          const SizedBox(height: 12),
          Container(
            width: 120,
            height: 14,
            decoration: BoxDecoration(
              color: const Color(0xFF1E293B),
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
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 24),
      child: Column(
        children: [
          const CircleAvatar(
            radius: 32,
            backgroundColor: Color(0xFF5548F5),
            child: Icon(Icons.person, color: Colors.white),
          ),
          const SizedBox(height: 12),
          const Text(
            'Guest',
            style: TextStyle(
              color: Colors.white,
              fontSize: 18,
              fontWeight: FontWeight.bold,
            ),
          ),
        ],
      ),
    );
  }
}

class _SidebarProfileHeader extends StatelessWidget {
  final String displayName;
  final String username;
  final ImageProvider? avatarImage;
  final VoidCallback onTap;

  const _SidebarProfileHeader({
    required this.displayName,
    required this.username,
    required this.avatarImage,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final showUsername = username.trim().isNotEmpty;

    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(16),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 8),
          child: Column(
            children: [
              CircleAvatar(
                radius: 32,
                backgroundColor: const Color(0xFF5548F5),
                backgroundImage: avatarImage,
                child: avatarImage == null
                    ? Text(
                        userInitials(displayName),
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 21,
                          fontWeight: FontWeight.bold,
                        ),
                      )
                    : null,
              ),
              const SizedBox(height: 12),
              Text(
                displayName,
                textAlign: TextAlign.center,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 17,
                  fontWeight: FontWeight.bold,
                ),
              ),
              if (showUsername) ...[
                const SizedBox(height: 4),
                Text(
                  '@$username',
                  textAlign: TextAlign.center,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    color: Color(0xFF94A3B8),
                    fontSize: 13,
                  ),
                ),
              ],
              const SizedBox(height: 8),
              const Text(
                'View Profile',
                style: TextStyle(
                  color: Color(0xFF5548F5),
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
