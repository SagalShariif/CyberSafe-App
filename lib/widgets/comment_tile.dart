import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';

import '../pages/profile_page.dart';
import '../utils/media_helpers.dart';
import '../utils/messaging_gate.dart';
import 'blurred_comment_text.dart';
import 'post_card.dart' show formatPostTime;

class CommentTile extends StatelessWidget {
  final String commentId;
  final Map<String, dynamic> comment;
  final String postId;

  CommentTile({
    Key? key,
    required this.commentId,
    required this.comment,
    required this.postId,
  }) : super(key: key ?? ValueKey(commentId));

  void _openProfile(BuildContext context, String userId) {
    Navigator.of(
      context,
      rootNavigator: true,
    ).push(MaterialPageRoute(builder: (_) => ProfilePage(userId: userId)));
  }

  Future<void> _deleteComment() async {
    final currentUser = FirebaseAuth.instance.currentUser;
    final commentUserId = comment["userId"] as String?;
    if (currentUser == null || commentUserId != currentUser.uid) return;

    await FirebaseFirestore.instance
        .collection("comments")
        .doc(commentId)
        .delete();
    await FirebaseFirestore.instance.collection("posts").doc(postId).update({
      "commentsCount": FieldValue.increment(-1),
    });
  }

  Future<void> _reportComment(BuildContext context) async {
    final currentUser = FirebaseAuth.instance.currentUser;
    if (currentUser == null) return;

    await FirebaseFirestore.instance.collection("reports").add({
      "type": "comment",
      "postId": postId,
      "commentId": commentId,
      "commentText": comment["text"] ?? "",
      "reporterId": currentUser.uid,
      "reportedUserId": comment["userId"]?.toString() ?? "",
      "reason": "User reported comment",
      "status": "pending",
      "reportedAt": FieldValue.serverTimestamp(),
    });

    if (!context.mounted) return;
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(const SnackBar(content: Text("Comment reported")));
  }

  Widget _buildAvatar(
    String fullName, {
    String? profileImageUrl,
    String? profileImageBase64,
  }) {
    final avatarImage = profileImageProvider(
      profileImageUrl: profileImageUrl,
      profileImageBase64: profileImageBase64,
    );

    return CircleAvatar(
      radius: 17,
      backgroundColor: const Color(0xFF5548F5),
      backgroundImage: avatarImage,
      child: avatarImage == null
          ? Text(
              fullName.isNotEmpty ? fullName[0].toUpperCase() : "?",
              style: const TextStyle(color: Colors.white, fontSize: 14),
            )
          : null,
    );
  }

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final commentUserId = comment["userId"] as String?;
    final currentUser = FirebaseAuth.instance.currentUser;
    final isOwner =
        currentUser != null &&
        commentUserId != null &&
        commentUserId == currentUser.uid;

    if (commentUserId == null) {
      final fallbackName = comment["userName"] ?? "Unknown";
      return ListTile(
        contentPadding: EdgeInsets.zero,
        leading: _buildAvatar(fallbackName),
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              fallbackName,
              style: TextStyle(
                fontWeight: FontWeight.bold,
                color: colorScheme.onSurface,
              ),
            ),
            Text(
              formatPostTime(comment["createdAt"]),
              style: TextStyle(
                color: colorScheme.onSurfaceVariant,
                fontSize: 12,
              ),
            ),
          ],
        ),
        subtitle: BlurredCommentText(
          text: comment["text"] ?? "",
          isBullying: comment["isBullying"] == true,
        ),
        trailing: isOwner
            ? PopupMenuButton<String>(
                onSelected: (value) async {
                  if (value == "delete") await _deleteComment();
                },
                itemBuilder: (context) => const [
                  PopupMenuItem(value: "delete", child: Text("Delete Comment")),
                ],
              )
            : PopupMenuButton<String>(
                onSelected: (value) async {
                  if (value == "report") await _reportComment(context);
                },
                itemBuilder: (context) => const [
                  PopupMenuItem(value: "report", child: Text("Report Comment")),
                ],
              ),
      );
    }

    return StreamBuilder<DocumentSnapshot>(
      stream: FirebaseFirestore.instance
          .collection("users")
          .doc(commentUserId)
          .snapshots(),
      builder: (context, userSnapshot) {
        final userData = userSnapshot.data?.data() as Map<String, dynamic>?;
        final fullName =
            userData?["fullName"] ?? comment["userName"] ?? "Unknown";
        final profileImageUrl = userData?["profileImageUrl"]?.toString() ?? "";
        final profileImageBase64 = userData?["profileImageBase64"] ?? "";

        return ListTile(
          contentPadding: EdgeInsets.zero,
          leading: GestureDetector(
            onTap: () => _openProfile(context, commentUserId),
            child: _buildAvatar(
              fullName,
              profileImageUrl: profileImageUrl,
              profileImageBase64: profileImageBase64,
            ),
          ),
          title: GestureDetector(
            onTap: () => _openProfile(context, commentUserId),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  fullName,
                  style: TextStyle(
                    fontWeight: FontWeight.bold,
                    color: colorScheme.onSurface,
                  ),
                ),
                Text(
                  formatPostTime(comment["createdAt"]),
                  style: TextStyle(
                    color: colorScheme.onSurfaceVariant,
                    fontSize: 12,
                  ),
                ),
              ],
            ),
          ),
          subtitle: BlurredCommentText(
            text: comment["text"] ?? "",
            isBullying: comment["isBullying"] == true,
          ),
          trailing: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (!isOwner)
                IconButton(
                  icon: const Icon(Icons.mail_outline, size: 18),
                  tooltip: "Message",
                  onPressed: () {
                    MessagingGate.openPrivateMessage(
                      context: context,
                      otherUserId: commentUserId,
                      otherUserName: fullName,
                    );
                  },
                ),
              if (isOwner)
                PopupMenuButton<String>(
                  onSelected: (value) async {
                    if (value == "delete") await _deleteComment();
                  },
                  itemBuilder: (context) => const [
                    PopupMenuItem(
                      value: "delete",
                      child: Text("Delete Comment"),
                    ),
                  ],
                )
              else
                PopupMenuButton<String>(
                  onSelected: (value) async {
                    if (value == "report") await _reportComment(context);
                  },
                  itemBuilder: (context) => const [
                    PopupMenuItem(
                      value: "report",
                      child: Text("Report Comment"),
                    ),
                  ],
                ),
            ],
          ),
        );
      },
    );
  }
}
