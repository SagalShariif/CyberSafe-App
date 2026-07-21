import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';

import '../widgets/profile_post_card.dart';

/// Opens a post detail view by fetching the post document first.
Future<void> openPostById(BuildContext context, String postId) async {
  final stopwatch = Stopwatch()..start();
  try {
    final snap = await FirebaseFirestore.instance
        .collection('posts')
        .doc(postId)
        .get();
    debugPrint(
      '[timing] openPostById fetch: ${stopwatch.elapsedMilliseconds}ms',
    );
    if (!context.mounted) return;

    if (!snap.exists) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('Post unavailable')));
      return;
    }

    final post = snap.data()!;
    ProfilePostCard.showPostDetails(context, postId: postId, post: post);
  } catch (e) {
    debugPrint('openPostById error: $e');
    if (!context.mounted) return;
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(const SnackBar(content: Text('Could not open post')));
  }
}
