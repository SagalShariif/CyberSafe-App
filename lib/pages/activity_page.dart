import 'package:cloud_firestore/cloud_firestore.dart';

import 'package:firebase_auth/firebase_auth.dart';

import 'package:flutter/material.dart';

import '../services/comment_service.dart';

import '../services/follow_service.dart';

import '../services/like_service.dart';

import '../utils/firestore_debug.dart';

import '../utils/post_navigation.dart';

import '../widgets/post_card.dart';

import '../widgets/responsive_app_shell.dart';

import 'user_list_page.dart';

class ActivityPage extends StatefulWidget {
  const ActivityPage({super.key});

  @override
  State<ActivityPage> createState() => _ActivityPageState();
}

class _ActivityPageState extends State<ActivityPage>
    with SingleTickerProviderStateMixin {
  late final TabController _tabController;

  Stream<QuerySnapshot<Map<String, dynamic>>>? _likedPostsStream;

  Stream<QuerySnapshot<Map<String, dynamic>>>? _commentsStream;

  Stream<QuerySnapshot<Map<String, dynamic>>>? _followingStream;

  Stream<QuerySnapshot<Map<String, dynamic>>>? _followersStream;

  @override
  void initState() {
    super.initState();

    _tabController = TabController(length: 4, vsync: this);

    _initStreams();
  }

  void _initStreams() {
    final userId = FirebaseAuth.instance.currentUser?.uid;

    if (userId == null) return;

    _likedPostsStream = LikeService.likedPostsStream(userId);

    _commentsStream = CommentService.myCommentsStream(userId);

    _followingStream = FollowService.followingStream(userId);

    _followersStream = FollowService.followersStream(userId);
  }

  @override
  void dispose() {
    _tabController.dispose();

    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final user = FirebaseAuth.instance.currentUser;

    if (user == null) {
      Future.microtask(() => Navigator.pushReplacementNamed(context, "/login"));

      return const Scaffold(body: Center(child: CircularProgressIndicator()));
    }

    return ResponsiveAppShell(
      activeRoute: "/activity",

      title: "Activity",

      backgroundColor: Theme.of(context).scaffoldBackgroundColor,

      child: Column(
        children: [
          Material(
            color: Theme.of(context).colorScheme.surface,

            child: TabBar(
              controller: _tabController,

              labelColor: const Color(0xFF5548F5),

              unselectedLabelColor: const Color(0xFF64748B),

              indicatorColor: const Color(0xFF5548F5),

              tabs: const [
                Tab(text: "Liked"),

                Tab(text: "Comments"),

                Tab(text: "Following"),

                Tab(text: "Followers"),
              ],
            ),
          ),

          Expanded(
            child: TabBarView(
              controller: _tabController,

              children: [
                _LikedPostsTab(stream: _likedPostsStream!),

                _MyCommentsTab(stream: _commentsStream!),

                UserListBody(
                  stream: _followingStream!,

                  emptyMessage: "Not following anyone yet",

                  errorLabel: 'Following',
                ),

                UserListBody(
                  stream: _followersStream!,

                  emptyMessage: "No followers yet",

                  errorLabel: 'Followers',
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _LikedPostsTab extends StatefulWidget {
  final Stream<QuerySnapshot<Map<String, dynamic>>> stream;

  const _LikedPostsTab({required this.stream});

  @override
  State<_LikedPostsTab> createState() => _LikedPostsTabState();
}

class _LikedPostsTabState extends State<_LikedPostsTab> {
  final Map<String, Stream<DocumentSnapshot<Map<String, dynamic>>>>
  _postStreams = {};

  Stream<DocumentSnapshot<Map<String, dynamic>>> _postStream(String postId) {
    return _postStreams.putIfAbsent(
      postId,

      () => FirebaseFirestore.instance
          .collection("posts")
          .doc(postId)
          .snapshots(),
    );
  }

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
      stream: widget.stream,

      builder: (context, snapshot) {
        if (snapshot.hasError) {
          debugLogStreamError(
            'Liked posts',

            snapshot.error!,

            snapshot.stackTrace,
          );

          return Center(
            child: Text(
              formatFirestoreErrorForUi(snapshot.error!),

              style: const TextStyle(color: Color(0xFF64748B), fontSize: 16),

              textAlign: TextAlign.center,
            ),
          );
        }

        if (snapshot.connectionState == ConnectionState.waiting &&
            !snapshot.hasData) {
          return const Center(
            child: CircularProgressIndicator(color: Color(0xFF5548F5)),
          );
        }

        if (!snapshot.hasData || snapshot.data!.docs.isEmpty) {
          return const Center(
            child: Text(
              "No liked posts yet",

              style: TextStyle(color: Color(0xFF64748B), fontSize: 16),
            ),
          );
        }

        final likeDocs = snapshot.data!.docs;

        return ListView.builder(
          padding: const EdgeInsets.all(16),

          itemCount: likeDocs.length,

          itemBuilder: (context, index) {
            final postRef = likeDocs[index].reference.parent.parent;

            if (postRef == null) return const SizedBox.shrink();

            final postId = postRef.id;

            return StreamBuilder<DocumentSnapshot<Map<String, dynamic>>>(
              stream: _postStream(postId),

              builder: (context, postSnap) {
                if (postSnap.connectionState == ConnectionState.waiting &&
                    !postSnap.hasData) {
                  return const SizedBox(
                    height: 80,

                    child: Center(
                      child: CircularProgressIndicator(strokeWidth: 2),
                    ),
                  );
                }

                if (!postSnap.hasData || !postSnap.data!.exists) {
                  return const SizedBox.shrink();
                }

                final post = postSnap.data!.data()!;

                return PostCard(postId: postId, post: post, canManage: false);
              },
            );
          },
        );
      },
    );
  }
}

class _MyCommentsTab extends StatelessWidget {
  final Stream<QuerySnapshot<Map<String, dynamic>>> stream;

  const _MyCommentsTab({required this.stream});

  String _formatTime(dynamic timestamp) {
    if (timestamp == null) return "";

    final date = (timestamp as Timestamp).toDate();

    return "${date.day}/${date.month}/${date.year}";
  }

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
      stream: stream,

      builder: (context, snapshot) {
        if (snapshot.hasError) {
          debugLogStreamError(
            'Comments activity',

            snapshot.error!,

            snapshot.stackTrace,
          );

          return Center(
            child: Text(
              formatFirestoreErrorForUi(snapshot.error!),

              style: const TextStyle(color: Color(0xFF64748B), fontSize: 16),

              textAlign: TextAlign.center,
            ),
          );
        }

        if (snapshot.connectionState == ConnectionState.waiting &&
            !snapshot.hasData) {
          return const Center(
            child: CircularProgressIndicator(color: Color(0xFF5548F5)),
          );
        }

        if (!snapshot.hasData || snapshot.data!.docs.isEmpty) {
          return const Center(
            child: Text(
              "No comments yet",

              style: TextStyle(color: Color(0xFF64748B), fontSize: 16),
            ),
          );
        }

        final comments = snapshot.data!.docs;

        return ListView.separated(
          padding: const EdgeInsets.all(16),

          itemCount: comments.length,

          separatorBuilder: (_, __) => const SizedBox(height: 8),

          itemBuilder: (context, index) {
            final doc = comments[index];

            final data = doc.data();

            final postId = data["postId"]?.toString() ?? "";

            return Material(
              color: Theme.of(context).colorScheme.surface,

              borderRadius: BorderRadius.circular(12),

              child: ListTile(
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12),
                ),

                title: Text(
                  data["text"]?.toString() ?? "",

                  maxLines: 2,

                  overflow: TextOverflow.ellipsis,
                ),

                subtitle: Text(
                  postId.isEmpty
                      ? "Comment"
                      : "Commented ${_formatTime(data["createdAt"])}",
                ),

                trailing: const Icon(
                  Icons.chevron_right,
                  color: Color(0xFF94A3B8),
                ),

                onTap: postId.isEmpty
                    ? null
                    : () => openPostById(context, postId),
              ),
            );
          },
        );
      },
    );
  }
}
