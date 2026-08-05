import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart';

import 'hidden_posts_service.dart';

class AuthService {
  static User? get currentUser => FirebaseAuth.instance.currentUser;

  static String? get currentUserId => currentUser?.uid;

  static Future<void> signOut() async {
    debugPrint(
      'AuthService.signOut: signing out ${currentUserId ?? "no user"}',
    );
    HiddenPostsService.instance.clear();
    await FirebaseAuth.instance.signOut();
    debugPrint(
      'AuthService.signOut: complete, currentUser=${currentUser?.uid}',
    );
  }
}
