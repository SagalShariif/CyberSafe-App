import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:cloud_firestore/cloud_firestore.dart';

import '../services/comment_service.dart';
import '../services/post_service.dart';
import '../utils/firestore_debug.dart';
import '../widgets/responsive_app_shell.dart';
import 'comment_tile.dart';
import 'feed_video_player.dart';

class ProfilePostCard extends StatelessWidget {
  final String postId;
  final Map<String, dynamic> post;

  const ProfilePostCard({
    super.key,
    required this.postId,
    required this.post,
  });

  String formatPostTime(dynamic timestamp) {
    if (timestamp == null) return "Just now";

    final date = timestamp.toDate();
    final now = DateTime.now();
    final difference = now.difference(date);

    if (difference.inMinutes < 1) return "Just now";
    if (difference.inMinutes < 60) return "${difference.inMinutes} min ago";
    if (difference.inHours < 24) return "${difference.inHours} hours ago";

    return "${date.day}/${date.month}/${date.year}";
  }

  Future<void> deletePost(BuildContext context) async {
    final confirm = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text("Delete Post"),
        content: const Text("Are you sure you want to delete this post?"),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text("Cancel"),
          ),
          ElevatedButton(
            onPressed: () => Navigator.pop(context, true),
            style: ElevatedButton.styleFrom(backgroundColor: Colors.red),
            child: const Text("Delete"),
          ),
        ],
      ),
    );

    if (confirm != true) return;

    await PostService().deletePost(postId);

    if (!context.mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text("Post deleted")),
    );
  }

  void editPost(BuildContext context) {
    final controller = TextEditingController(text: post["text"] ?? "");

    showDialog(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text("Edit Post"),
        content: TextField(
          controller: controller,
          maxLines: 5,
          decoration: const InputDecoration(
            labelText: "Post text",
            border: OutlineInputBorder(),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text("Cancel"),
          ),
          ElevatedButton(
            onPressed: () async {
              await FirebaseFirestore.instance
                  .collection("posts")
                  .doc(postId)
                  .update({
                "text": controller.text.trim(),
              });

              if (!context.mounted) return;
              Navigator.pop(context);

              ScaffoldMessenger.of(context).showSnackBar(
                const SnackBar(content: Text("Post updated")),
              );
            },
            child: const Text("Save"),
          ),
        ],
      ),
    );
  }

  void openPostDetails(BuildContext context) {
    _openPostDetailsInternal(context);
  }

  static void showPostDetails(
    BuildContext context, {
    required String postId,
    required Map<String, dynamic> post,
  }) {
    ProfilePostCard(postId: postId, post: post)._openPostDetailsInternal(context);
  }

  void _openPostDetailsInternal(BuildContext context) {
    final isMobile =
        MediaQuery.sizeOf(context).width < ResponsiveAppShell.desktopBreakpoint;

    if (isMobile) {
      Navigator.of(context, rootNavigator: true).push(
        MaterialPageRoute(
          builder: (context) => Scaffold(
            backgroundColor: Colors.white,
            appBar: AppBar(
              backgroundColor: Colors.white,
              foregroundColor: const Color(0xFF262626),
              elevation: 0,
              title: Text(
                post["userName"] ?? "Post",
                style: const TextStyle(fontWeight: FontWeight.w600),
              ),
            ),
            body: _ProfilePostDetailBody(
              postId: postId,
              post: post,
              isMobile: true,
              formatPostTime: formatPostTime,
              onEdit: () => editPost(context),
              onDelete: () => deletePost(context),
            ),
          ),
        ),
      );
      return;
    }

    showDialog(
      context: context,
      builder: (context) {
        return Dialog(
          insetPadding: const EdgeInsets.all(32),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(24),
          ),
          child: SizedBox(
            width: 900,
            height: 650,
            child: _ProfilePostDetailBody(
              postId: postId,
              post: post,
              isMobile: false,
              formatPostTime: formatPostTime,
              onEdit: () => editPost(context),
              onDelete: () => deletePost(context),
            ),
          ),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final fileType = post["fileType"];
    final fileBase64 = post["fileBase64"];
    final fileUrl = post["fileUrl"]?.toString() ?? "";
    final text = (post["text"] ?? "").toString();
    final hasImageUrl = fileType == "image" && fileUrl.isNotEmpty;

    return Material(
      color: const Color(0xFFFAFAFA),
      child: InkWell(
        onTap: () => openPostDetails(context),
        child: Stack(
          fit: StackFit.expand,
          children: [
            if (fileType == "image" && fileBase64 != null)
              Image.memory(
                base64Decode(fileBase64),
                fit: BoxFit.cover,
              )
            else if (hasImageUrl)
              Image.network(
                fileUrl,
                fit: BoxFit.cover,
              )
            else if (fileType == "video")
              Container(
                color: const Color(0xFF1A1A2E),
                child: const Center(
                  child: Icon(
                    Icons.play_circle_fill,
                    size: 48,
                    color: Colors.white70,
                  ),
                ),
              )
            else
              Container(
                decoration: const BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                    colors: [
                      Color(0xFF667EEA),
                      Color(0xFF764BA2),
                    ],
                  ),
                ),
                padding: const EdgeInsets.all(16),
                child: Center(
                  child: Text(
                    text.isEmpty ? "Text post" : text,
                    maxLines: 4,
                    overflow: TextOverflow.ellipsis,
                    textAlign: TextAlign.center,
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 13,
                      fontWeight: FontWeight.w500,
                      height: 1.35,
                    ),
                  ),
                ),
              ),
            if (fileType == "video")
              const Positioned(
                top: 8,
                right: 8,
                child: Icon(
                  Icons.videocam,
                  color: Colors.white,
                  size: 18,
                  shadows: [
                    Shadow(
                      color: Colors.black45,
                      blurRadius: 4,
                    ),
                  ],
                ),
              )
            else if (fileType != "image" || (fileBase64 == null && !hasImageUrl))
              Positioned(
                top: 8,
                right: 8,
                child: const Icon(
                  Icons.article_outlined,
                  color: Colors.white,
                  size: 16,
                  shadows: [
                    Shadow(
                      color: Colors.black45,
                      blurRadius: 4,
                    ),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _ProfilePostDetailBody extends StatelessWidget {
  final String postId;
  final Map<String, dynamic> post;
  final bool isMobile;
  final String Function(dynamic) formatPostTime;
  final VoidCallback onEdit;
  final VoidCallback onDelete;

  const _ProfilePostDetailBody({
    required this.postId,
    required this.post,
    required this.isMobile,
    required this.formatPostTime,
    required this.onEdit,
    required this.onDelete,
  });

  Widget _mediaPreview() {
    final fileType = post["fileType"];
    final fileBase64 = post["fileBase64"];
    final fileUrl = post["fileUrl"]?.toString() ?? "";

    if (fileType == "image" && fileBase64 != null) {
      return ClipRRect(
        borderRadius: isMobile
            ? BorderRadius.zero
            : const BorderRadius.horizontal(left: Radius.circular(24)),
        child: Image.memory(
          base64Decode(fileBase64),
          fit: BoxFit.contain,
          width: double.infinity,
          height: double.infinity,
        ),
      );
    }

    if (fileType == "image" && fileUrl.isNotEmpty) {
      return ClipRRect(
        borderRadius: isMobile
            ? BorderRadius.zero
            : const BorderRadius.horizontal(left: Radius.circular(24)),
        child: Image.network(
          fileUrl,
          fit: BoxFit.contain,
          width: double.infinity,
          height: double.infinity,
        ),
      );
    }

    if (isVideoPost(post)) {
      return ClipRRect(
        borderRadius: isMobile
            ? BorderRadius.zero
            : const BorderRadius.horizontal(left: Radius.circular(24)),
        child: FeedVideoPlayer(videoUrl: postVideoUrl(post)!),
      );
    }

    return const Center(
      child: Icon(Icons.article_outlined, size: 90, color: Color(0xFF5548F5)),
    );
  }

  Widget _buildCommentsList() {
    return StreamBuilder<QuerySnapshot>(
      stream: CommentService.commentsForPost(postId),
      builder: (context, snapshot) {
        if (snapshot.hasError) {
          logFirestoreStreamError(
            'comments query (postId=$postId)',
            snapshot.error!,
            snapshot.stackTrace,
          );
          final errorMessage = formatFirestoreErrorForUi(snapshot.error!);
          return Center(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Text(
                    "Failed to load comments",
                    style: TextStyle(
                      color: Colors.grey,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(height: 8),
                  SelectableText(
                    errorMessage,
                    style: const TextStyle(
                      color: Colors.red,
                      fontSize: 12,
                    ),
                    textAlign: TextAlign.center,
                  ),
                ],
              ),
            ),
          );
        }

        if (snapshot.connectionState == ConnectionState.waiting &&
            !snapshot.hasData) {
          return const Center(child: CircularProgressIndicator());
        }

        if (!snapshot.hasData || snapshot.data!.docs.isEmpty) {
          return const Center(child: Text("No comments yet."));
        }

        final comments = snapshot.data!.docs;

        return ListView.builder(
          itemCount: comments.length,
          itemBuilder: (context, index) {
            final commentDoc = comments[index];
            final comment = commentDoc.data() as Map<String, dynamic>;

            return CommentTile(
              commentId: commentDoc.id,
              comment: comment,
              postId: postId,
            );
          },
        );
      },
    );
  }

  Widget _buildDetailContent() {
    return Padding(
      padding: EdgeInsets.all(isMobile ? 16 : 24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const CircleAvatar(
                backgroundColor: Color(0xFFE0E7FF),
                child: Icon(Icons.person),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      post["userName"] ?? "Unknown User",
                      style: const TextStyle(fontWeight: FontWeight.bold),
                    ),
                    Text(
                      formatPostTime(post["createdAt"]),
                      style: const TextStyle(color: Colors.grey, fontSize: 13),
                    ),
                  ],
                ),
              ),
              PopupMenuButton<String>(
                onSelected: (value) {
                  if (value == "edit") onEdit();
                  if (value == "delete") onDelete();
                },
                itemBuilder: (context) => const [
                  PopupMenuItem(value: "edit", child: Text("Edit Post")),
                  PopupMenuItem(value: "delete", child: Text("Delete Post")),
                ],
              ),
            ],
          ),
          const SizedBox(height: 20),
          Text(
            post["text"] ?? "",
            style: const TextStyle(fontSize: 16),
          ),
          const SizedBox(height: 20),
          Row(
            children: [
              const Icon(Icons.favorite_border),
              const SizedBox(width: 6),
              Text("${post["likes"] ?? 0} likes"),
              const SizedBox(width: 22),
              const Icon(Icons.comment_outlined),
              const SizedBox(width: 6),
              Text("${post["commentsCount"] ?? 0} comments"),
            ],
          ),
          const Divider(height: 32),
          const Text(
            "Comments",
            style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
          ),
          const SizedBox(height: 12),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (isMobile) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Container(
            height: 280,
            width: double.infinity,
            color: const Color(0xFFF1F4FF),
            child: _mediaPreview(),
          ),
          _buildDetailContent(),
          const Divider(height: 1),
          Expanded(child: _buildCommentsList()),
        ],
      );
    }

    return Row(
      children: [
        Expanded(
          flex: 5,
          child: Container(
            decoration: const BoxDecoration(
              color: Color(0xFFF1F4FF),
              borderRadius: BorderRadius.horizontal(
                left: Radius.circular(24),
              ),
            ),
            child: _mediaPreview(),
          ),
        ),
        Expanded(
          flex: 4,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _buildDetailContent(),
              Expanded(child: _buildCommentsList()),
            ],
          ),
        ),
      ],
    );
  }
}