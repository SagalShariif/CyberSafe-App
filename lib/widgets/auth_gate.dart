import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';

import '../pages/feed_page.dart';
import '../pages/login_page.dart';
import '../services/hidden_posts_service.dart';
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
          final uid = snapshot.data!.uid;
          WidgetsBinding.instance.addPostFrameCallback((_) {
            HiddenPostsService.instance.ensureListening(uid);
          });
          return const FeedPage();
        }

        WidgetsBinding.instance.addPostFrameCallback((_) {
          HiddenPostsService.instance.clear();
        });
        return const LoginPage();
      },
    );
  }
}
