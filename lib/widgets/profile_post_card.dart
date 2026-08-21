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

  const ProfilePostCard({super.key, required this.postId, required this.post});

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
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(const SnackBar(content: Text("Post deleted")));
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
                  .update({"text": controller.text.trim()});

              if (!context.mounted) return;
              Navigator.pop(context);

              ScaffoldMessenger.of(
                context,
              ).showSnackBar(const SnackBar(content: Text("Post updated")));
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
    ProfilePostCard(
      postId: postId,
      post: post,
    )._openPostDetailsInternal(context);
  }

  void _openPostDetailsInternal(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final isMobile =
        MediaQuery.sizeOf(context).width < ResponsiveAppShell.desktopBreakpoint;

    if (isMobile) {
      Navigator.of(context, rootNavigator: true).push(
        MaterialPageRoute(
          builder: (context) => Scaffold(
            backgroundColor: colorScheme.surface,
            appBar: AppBar(
              backgroundColor: colorScheme.surface,
              foregroundColor: colorScheme.onSurface,
              elevation: 0,
              title: Text(
                post["userName"] ?? "Post",
                style: TextStyle(
                  fontWeight: FontWeight.w600,
                  color: colorScheme.onSurface,
                ),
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
    final colorScheme = Theme.of(context).colorScheme;
    final fileType = post["fileType"];
    final fileBase64 = post["fileBase64"];
    final fileUrl = post["fileUrl"]?.toString() ?? "";
    final text = (post["text"] ?? "").toString();
    final hasImageUrl = fileType == "image" && fileUrl.isNotEmpty;

    return Material(
      color: colorScheme.surfaceContainerHighest,
      child: InkWell(
        onTap: () => openPostDetails(context),
        child: Stack(
          fit: StackFit.expand,
          children: [
            if (fileType == "image" && fileBase64 != null)
              Image.memory(base64Decode(fileBase64), fit: BoxFit.cover)
            else if (hasImageUrl)
              Image.network(fileUrl, fit: BoxFit.cover)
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
                    colors: [Color(0xFF667EEA), Color(0xFF764BA2)],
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
                  shadows: [Shadow(color: Colors.black45, blurRadius: 4)],
                ),
              )
            else if (fileType != "image" ||
                (fileBase64 == null && !hasImageUrl))
              Positioned(
                top: 8,
                right: 8,
                child: const Icon(
                  Icons.article_outlined,
                  color: Colors.white,
                  size: 16,
                  shadows: [Shadow(color: Colors.black45, blurRadius: 4)],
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

  Widget _mediaPreview(BuildContext context) {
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

    return Center(
      child: Icon(
        Icons.article_outlined,
        size: 90,
        color: Theme.of(context).colorScheme.primary,
      ),
    );
  }

  Widget _buildCommentsList() {
    return StreamBuilder<QuerySnapshot>(
      stream: CommentService.commentsForPost(postId),
      builder: (context, snapshot) {
        final colorScheme = Theme.of(context).colorScheme;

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
                  Text(
                    "Failed to load comments",
                    style: TextStyle(
                      color: colorScheme.onSurfaceVariant,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(height: 8),
                  SelectableText(
                    errorMessage,
                    style: TextStyle(color: colorScheme.error, fontSize: 12),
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
          return Center(
            child: Text(
              "No comments yet.",
              style: TextStyle(color: colorScheme.onSurfaceVariant),
            ),
          );
        }

        final comments = snapshot.data!.docs;

        return ListView.builder(
          itemCount: comments.length,
          itemBuilder: (context, index) {
            final commentDoc = comments[index];
            final comment = commentDoc.data() as Map<String, dynamic>;

            return CommentTile(
              key: ValueKey(commentDoc.id),
              commentId: commentDoc.id,
              comment: comment,
              postId: postId,
            );
          },
        );
      },
    );
  }

  Widget _buildDetailContent(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    return Padding(
      padding: EdgeInsets.all(isMobile ? 16 : 24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              CircleAvatar(
                backgroundColor: colorScheme.primaryContainer,
                child: Icon(
                  Icons.person,
                  color: colorScheme.onPrimaryContainer,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      post["userName"] ?? "Unknown User",
                      style: theme.textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.bold,
                        color: colorScheme.onSurface,
                      ),
                    ),
                    Text(
                      formatPostTime(post["createdAt"]),
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: colorScheme.onSurfaceVariant,
                      ),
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
            style: theme.textTheme.bodyLarge?.copyWith(
              color: colorScheme.onSurface,
            ),
          ),
          const SizedBox(height: 20),
          Row(
            children: [
              Icon(Icons.favorite_border, color: colorScheme.onSurfaceVariant),
              const SizedBox(width: 6),
              Text(
                "${post["likes"] ?? 0} likes",
                style: TextStyle(color: colorScheme.onSurface),
              ),
              const SizedBox(width: 22),
              Icon(Icons.comment_outlined, color: colorScheme.onSurfaceVariant),
              const SizedBox(width: 6),
              Text(
                "${post["commentsCount"] ?? 0} comments",
                style: TextStyle(color: colorScheme.onSurface),
              ),
            ],
          ),
          Divider(height: 32, color: theme.dividerColor),
          Text(
            "Comments",
            style: theme.textTheme.titleMedium?.copyWith(
              fontWeight: FontWeight.bold,
              color: colorScheme.onSurface,
            ),
          ),
          const SizedBox(height: 12),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;

    if (isMobile) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Container(
            height: 280,
            width: double.infinity,
            color: colorScheme.surfaceContainerHighest,
            child: _mediaPreview(context),
          ),
          _buildDetailContent(context),
          Divider(height: 1, color: Theme.of(context).dividerColor),
          Expanded(child: _buildCommentsList()),
        ],
      );
    }

    return Row(
      children: [
        Expanded(
          flex: 5,
          child: Container(
            decoration: BoxDecoration(
              color: colorScheme.surfaceContainerHighest,
              borderRadius: const BorderRadius.horizontal(
                left: Radius.circular(24),
              ),
            ),
            child: _mediaPreview(context),
          ),
        ),
        Expanded(
          flex: 4,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _buildDetailContent(context),
              Expanded(child: _buildCommentsList()),
            ],
          ),
        ),
      ],
    );
  }
}
