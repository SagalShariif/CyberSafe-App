import 'package:flutter/material.dart';

import '../theme/app_theme.dart';
import 'sidebar.dart';

/// Breakpoint below which the app uses a drawer instead of a permanent sidebar.
class ResponsiveAppShell extends StatelessWidget {
  static const double desktopBreakpoint = 800;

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
          appBar: AppBar(
            title: Text(title),
            backgroundColor: AppTheme.sidebarColor,
            foregroundColor: Colors.white,
            actions: actions,
          ),
          drawer: Drawer(
            child: SideBar(activeRoute: activeRoute, inDrawer: true),
          ),
          body: child,
        );
      },
    );
  }
}
