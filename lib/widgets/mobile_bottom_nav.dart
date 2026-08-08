import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';

import '../services/chat_service.dart';
import '../services/notification_service.dart';
import '../theme/app_theme.dart';

class MobileBottomNav extends StatelessWidget {
  final String activeRoute;

  const MobileBottomNav({super.key, required this.activeRoute});

  /// Content height of the navigation bar (excluding system inset).
  static const double contentHeight = 80;

  static const _destinations = [
    _NavDestination(
      icon: Icons.home_outlined,
      activeIcon: Icons.home,
      label: 'Feed',
      route: '/feed',
    ),
    _NavDestination(
      icon: Icons.add_box_outlined,
      activeIcon: Icons.add_box,
      label: 'Create',
      route: '/create-post',
    ),
    _NavDestination(
      icon: Icons.message_outlined,
      activeIcon: Icons.message,
      label: 'Messages',
      route: '/messages',
    ),
    _NavDestination(
      icon: Icons.call_outlined,
      activeIcon: Icons.call,
      label: 'Calls',
      route: '/calls',
    ),
    _NavDestination(
      icon: Icons.notifications_outlined,
      activeIcon: Icons.notifications,
      label: 'Alerts',
      route: '/notifications',
    ),
    _NavDestination(
      icon: Icons.person_outline,
      activeIcon: Icons.person,
      label: 'Profile',
      route: '/profile',
    ),
  ];

  int get _currentIndex {
    final index = _destinations.indexWhere((d) => d.route == activeRoute);
    return index < 0 ? 0 : index;
  }

  void _onTap(BuildContext context, int index) {
    final route = _destinations[index].route;
    if (route == activeRoute) return;
    Navigator.pushReplacementNamed(context, route);
  }

  @override
  Widget build(BuildContext context) {
    final userId = FirebaseAuth.instance.currentUser?.uid;

    return ColoredBox(
      color: AppTheme.sidebarColor,
      child: SafeArea(
        top: false,
        child: NavigationBarTheme(
          data: NavigationBarThemeData(
            height: contentHeight,
            indicatorColor: AppTheme.seedColor.withValues(alpha: 0.25),
            labelTextStyle: WidgetStateProperty.resolveWith((states) {
              final selected = states.contains(WidgetState.selected);
              return TextStyle(
                fontSize: 11,
                fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                color: selected ? AppTheme.seedColor : const Color(0xFF94A3B8),
              );
            }),
          ),
          child: NavigationBar(
            backgroundColor: AppTheme.sidebarColor,
            surfaceTintColor: Colors.transparent,
            shadowColor: Colors.transparent,
            elevation: 0,
            height: contentHeight,
            labelBehavior: NavigationDestinationLabelBehavior.alwaysShow,
            selectedIndex: _currentIndex,
            onDestinationSelected: (index) => _onTap(context, index),
            destinations: [
              for (final destination in _destinations)
                NavigationDestination(
                  icon: _NavIcon(
                    destination: destination,
                    userId: userId,
                    showBadge: false,
                  ),
                  selectedIcon: _NavIcon(
                    destination: destination,
                    userId: userId,
                    showBadge: true,
                  ),
                  label: destination.label,
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _NavIcon extends StatelessWidget {
  final _NavDestination destination;
  final String? userId;
  final bool showBadge;

  const _NavIcon({
    required this.destination,
    required this.userId,
    required this.showBadge,
  });

  @override
  Widget build(BuildContext context) {
    final icon = Icon(
      showBadge ? destination.activeIcon : destination.icon,
      color: showBadge ? AppTheme.seedColor : const Color(0xFF94A3B8),
    );

    if (userId == null ||
        (destination.route != '/messages' &&
            destination.route != '/notifications')) {
      return icon;
    }

    final stream = destination.route == '/messages'
        ? ChatService.totalUnreadStream(userId!)
        : NotificationService.unreadCountStream(userId!);

    return StreamBuilder<int>(
      stream: stream,
      builder: (context, snapshot) {
        final count = snapshot.data ?? 0;
        if (count <= 0) return icon;

        return Badge(
          label: Text(count > 99 ? '99+' : '$count'),
          backgroundColor: Colors.redAccent,
          child: icon,
        );
      },
    );
  }
}

class _NavDestination {
  final IconData icon;
  final IconData activeIcon;
  final String label;
  final String route;

  const _NavDestination({
    required this.icon,
    required this.activeIcon,
    required this.label,
    required this.route,
  });
}
