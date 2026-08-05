import 'package:flutter/material.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:cloud_firestore/cloud_firestore.dart';

import '../services/hidden_posts_service.dart';
import '../services/post_service.dart';
import '../widgets/responsive_app_shell.dart';
import '../widgets/create_post_box.dart';
import '../widgets/post_card.dart';

class FeedPage extends StatefulWidget {
  const FeedPage({super.key});

  @override
  State<FeedPage> createState() => _FeedPageState();
}

class _FeedPageState extends State<FeedPage> {
  final ScrollController _scrollController = ScrollController();
  late final Stream<QuerySnapshot<Map<String, dynamic>>> _postsStream;
  final HiddenPostsService _hiddenPosts = HiddenPostsService.instance;

  @override
  void initState() {
    super.initState();
    _postsStream = PostService.feedPostsStream();
    final uid = FirebaseAuth.instance.currentUser?.uid;
    if (uid != null) {
      _hiddenPosts.ensureListening(uid);
    }
  }

  @override
  void dispose() {
    _scrollController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final user = FirebaseAuth.instance.currentUser;
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    if (user == null) {
      Future.microtask(() {
        if (!context.mounted) return;
        Navigator.pushReplacementNamed(context, '/login');
      });

      return const Scaffold(body: Center(child: CircularProgressIndicator()));
    }

    return ResponsiveAppShell(
      activeRoute: "/feed",
      title: "Feed",
      backgroundColor: theme.scaffoldBackgroundColor,
      child: Container(
        color: theme.scaffoldBackgroundColor,
        child: StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
          stream: _postsStream,
          builder: (context, snapshot) {
            if (snapshot.hasError) {
              return Center(
                child: Text(
                  'Unable to load feed. Please try again.',
                  style: TextStyle(color: colorScheme.onSurfaceVariant),
                ),
              );
            }

            if (snapshot.connectionState == ConnectionState.waiting &&
                !snapshot.hasData) {
              return const Center(
                child: CircularProgressIndicator(
                  color: Color(0xFF5548F5),
                  strokeWidth: 2,
                ),
              );
            }

            if (!snapshot.hasData || snapshot.data!.docs.isEmpty) {
              return Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 520),
                  child: Padding(
                    padding: const EdgeInsets.all(32),
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Container(
                          width: 72,
                          height: 72,
                          decoration: BoxDecoration(
                            color: colorScheme.primaryContainer.withValues(
                              alpha: 0.35,
                            ),
                            shape: BoxShape.circle,
                          ),
                          child: Icon(
                            Icons.dynamic_feed_outlined,
                            size: 34,
                            color: colorScheme.primary,
                          ),
                        ),
                        const SizedBox(height: 20),
                        Text(
                          "Your feed is empty",
                          textAlign: TextAlign.center,
                          softWrap: true,
                          style: TextStyle(
                            fontSize: 22,
                            fontWeight: FontWeight.w700,
                            color: colorScheme.onSurface,
                          ),
                        ),
                        const SizedBox(height: 8),
                        Text(
                          "No posts yet. Create the first post.",
                          textAlign: TextAlign.center,
                          softWrap: true,
                          style: TextStyle(
                            color: colorScheme.onSurfaceVariant,
                            fontSize: 15,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              );
            }

            return ListenableBuilder(
              listenable: _hiddenPosts,
              builder: (context, _) {
                final hiddenIds = _hiddenPosts.hiddenIds;
                final posts = snapshot.data!.docs
                    .where((doc) => !hiddenIds.contains(doc.id))
                    .toList();

                final isMobile =
                    MediaQuery.sizeOf(context).width <
                    ResponsiveAppShell.desktopBreakpoint;

                return SingleChildScrollView(
                  controller: _scrollController,
                  child: Align(
                    alignment: Alignment.topCenter,
                    child: ConstrainedBox(
                      constraints: BoxConstraints(
                        maxWidth: isMobile ? double.infinity : 600,
                      ),
                      child: Padding(
                        padding: EdgeInsets.symmetric(
                          horizontal: isMobile ? 16 : 24,
                          vertical: isMobile ? 16 : 28,
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Text(
                              "Feed",
                              softWrap: true,
                              style: TextStyle(
                                fontSize: 24,
                                fontWeight: FontWeight.w700,
                                color: colorScheme.onSurface,
                                letterSpacing: -0.5,
                              ),
                            ),
                            const SizedBox(height: 4),
                            Text(
                              "See what everyone is sharing",
                              softWrap: true,
                              style: TextStyle(
                                color: colorScheme.onSurfaceVariant,
                                fontSize: 14,
                              ),
                            ),
                            const SizedBox(height: 20),
                            const CreatePostBox(),
                            const SizedBox(height: 16),
                            if (posts.isEmpty)
                              Padding(
                                padding: const EdgeInsets.symmetric(
                                  vertical: 32,
                                ),
                                child: Text(
                                  "No posts to show",
                                  textAlign: TextAlign.center,
                                  style: TextStyle(
                                    color: colorScheme.onSurfaceVariant,
                                    fontSize: 15,
                                  ),
                                ),
                              )
                            else
                              ListView.builder(
                                shrinkWrap: true,
                                physics: const NeverScrollableScrollPhysics(),
                                itemCount: posts.length,
                                itemBuilder: (context, index) {
                                  final doc = posts[index];
                                  return PostCard(
                                    key: ValueKey(doc.id),
                                    postId: doc.id,
                                    post: doc.data(),
                                    canManage: false,
                                  );
                                },
                              ),
                            const SizedBox(height: 24),
                          ],
                        ),
                      ),
                    ),
                  ),
                );
              },
            );
          },
        ),
      ),
    );
  }
}
