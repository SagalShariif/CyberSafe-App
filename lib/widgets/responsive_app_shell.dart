import 'package:flutter/material.dart';

import '../theme/app_theme.dart';
import 'mobile_bottom_nav.dart';
import 'sidebar.dart';

/// Breakpoint below which the app uses a drawer instead of a permanent sidebar.
class ResponsiveAppShell extends StatelessWidget {
  static const double desktopBreakpoint = 800;

  static const Set<String> mobileBottomNavRoutes = {
    '/feed',
    '/create-post',
    '/messages',
    '/calls',
    '/notifications',
    '/profile',
  };

  final String activeRoute;
  final String title;
  final Widget child;
  final Color? backgroundColor;
  final List<Widget>? actions;

  const ResponsiveAppShell({
    super.key,
    required this.activeRoute,
    required this.title,
    required this.child,
    this.backgroundColor,
    this.actions,
  });

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final isDesktop = constraints.maxWidth >= desktopBreakpoint;

        if (isDesktop) {
          return Scaffold(
            body: Row(
              children: [
                SideBar(activeRoute: activeRoute),
                Expanded(child: child),
              ],
            ),
          );
        }

        return Scaffold(
          backgroundColor:
              backgroundColor ?? Theme.of(context).scaffoldBackgroundColor,
          resizeToAvoidBottomInset: true,
          appBar: AppBar(
            title: Text(title),
            backgroundColor: AppTheme.sidebarColor,
            foregroundColor: Colors.white,
            actions: actions,
          ),
          drawer: Drawer(
            child: SideBar(activeRoute: activeRoute, inDrawer: true),
          ),
          body: SafeArea(bottom: false, child: child),
          bottomNavigationBar: mobileBottomNavRoutes.contains(activeRoute)
              ? MobileBottomNav(activeRoute: activeRoute)
              : null,
        );
      },
    );
  }
}
