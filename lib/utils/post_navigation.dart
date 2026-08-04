import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';

import '../widgets/profile_post_card.dart';

/// Shareable web URL for a post (Flutter Web hash routing).
String buildPostShareUrl(String postId) {
  final base = Uri.base;
  final path = base.path.isEmpty ? '/' : base.path;
  final normalizedPath = path.endsWith('/') ? path : '$path/';
  return '${base.origin}$normalizedPath#/post/${Uri.encodeComponent(postId)}';
}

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

/// Handles `/post/{postId}` deep links without changing feed navigation.
class PostDeepLinkPage extends StatefulWidget {
  final String postId;

  const PostDeepLinkPage({super.key, required this.postId});

  @override
  State<PostDeepLinkPage> createState() => _PostDeepLinkPageState();
}

class _PostDeepLinkPageState extends State<PostDeepLinkPage> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _open());
  }

  Future<void> _open() async {
    if (!mounted) return;

    if (FirebaseAuth.instance.currentUser == null) {
      Navigator.of(context).pushReplacementNamed('/login');
      return;
    }

    await openPostById(context, widget.postId);
    if (!mounted) return;
    Navigator.of(context).pushReplacementNamed('/feed');
  }

  @override
  Widget build(BuildContext context) {
    return const Scaffold(body: Center(child: CircularProgressIndicator()));
  }
}
