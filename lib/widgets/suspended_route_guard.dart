import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';

import '../services/user_service.dart';

/// Routes blocked for suspended accounts (pages remain registered).
const Set<String> suspendedBlockedRoutes = {
  '/feed',
  '/create-post',
  '/messages',
  '/live',
  '/live-moderation',
  '/friend-requests',
  '/live-host',
  '/live-viewer',
};

/// Redirects suspended users away from social / posting surfaces.
class SuspendedRouteGuard extends StatelessWidget {
  final Widget child;
  final String routeName;

  const SuspendedRouteGuard({
    super.key,
    required this.child,
    required this.routeName,
  });

  static bool isBlockedRoute(String route) {
    if (suspendedBlockedRoutes.contains(route)) return true;
    if (route.startsWith('/live')) return true;
    return false;
  }

  @override
  Widget build(BuildContext context) {
    final user = FirebaseAuth.instance.currentUser;
    if (user == null) return child;
    if (!isBlockedRoute(routeName)) return child;

    return StreamBuilder(
      stream: UserService.userStream(user.uid),
      builder: (context, snapshot) {
        if (snapshot.connectionState == ConnectionState.waiting &&
            !snapshot.hasData) {
          return const Scaffold(
            body: Center(child: CircularProgressIndicator()),
          );
        }

        final suspended =
            UserService.isSuspendedFromData(snapshot.data?.data());
        if (!suspended) return child;

        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!context.mounted) return;
          Navigator.of(context).pushReplacementNamed('/safety-warnings');
        });

        return const Scaffold(
          body: Center(child: CircularProgressIndicator()),
        );
      },
    );
  }
}
