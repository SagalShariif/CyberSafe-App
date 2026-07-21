import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';

import '../pages/feed_page.dart';
import '../pages/login_page.dart';
import '../theme/app_theme.dart';

/// Routes the app based on [FirebaseAuth.instance.authStateChanges] so a
/// persisted Firebase session survives app restarts.
class AuthGate extends StatelessWidget {
  const AuthGate({super.key});

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<User?>(
      stream: FirebaseAuth.instance.authStateChanges(),
      builder: (context, snapshot) {
        if (snapshot.connectionState == ConnectionState.waiting) {
          return const Scaffold(
            body: Center(
              child: CircularProgressIndicator(color: AppTheme.seedColor),
            ),
          );
        }

        if (snapshot.hasData) {
          return const FeedPage();
        }

        return const LoginPage();
      },
    );
  }
}
