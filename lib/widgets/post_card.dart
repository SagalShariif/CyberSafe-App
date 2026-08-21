import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';

import '../services/comment_service.dart';
import '../services/hidden_posts_service.dart';
import '../services/like_service.dart';
import '../services/post_service.dart';
import '../services/user_service.dart';
import '../services/bullying_service.dart';
import '../utils/media_helpers.dart';
import '../pages/profile_page.dart';
import '../pages/user_list_page.dart';
import '../utils/firestore_debug.dart';
import '../widgets/bullying_rewrite_sheet.dart';
import 'comment_tile.dart';
import 'feed_video_player.dart';
import 'share_post_sheet.dart';

String formatPostTime(dynamic timestamp) {
  if (timestamp == null) return "Just now";

  final date = timestamp.toDate();
  final now = DateTime.now();
  final difference = now.difference(date);

  if (difference.inMinutes < 1) return "Just now";
  if (difference.inMinutes < 60) return "${difference.inMinutes} min ago";
  if (difference.inHours < 24) return "${difference.inHours} hours ago";

  return "${date.day}/${date.month}/${date.year} at ${date.hour}:${date.minute.toString().padLeft(2, '0')}";
}

void _openFullScreenImage(BuildContext context, Uint8List imageBytes) {
  showDialog(
    context: context,
    barrierColor: Colors.black87,
    builder: (context) => Dialog.fullscreen(
      backgroundColor: Colors.black,
      child: Stack(
        children: [
          InteractiveViewer(
            minScale: 0.5,
            maxScale: 4.0,
            child: Center(
              child: Image.memory(
                imageBytes,
                fit: BoxFit.contain,
                filterQuality: FilterQuality.high,
              ),
            ),
          ),
          Positioned(
            top: MediaQuery.of(context).padding.top + 8,
            right: 8,
            child: IconButton(
              icon: const Icon(Icons.close, color: Colors.white, size: 28),
              onPressed: () => Navigator.pop(context),
            ),
          ),
        ],
      ),
    ),
  );
}

class PostCard extends StatelessWidget {
  final String postId;
  final Map<String, dynamic> post;
  final bool canManage;
  final ValueChanged<String>? onPostHidden;
  final ValueChanged<String>? onPostUnhidden;

  const PostCard({
    super.key,
    required this.postId,
    required this.post,
    this.canManage = false,
    this.onPostHidden,
    this.onPostUnhidden,
  });

  Future<void> toggleLike() async {
    // Optimistic like handling lives in _PostActionBar.
  }

  void openLikersList(BuildContext context) {
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => UserListPage(
          title: "Likes",
          stream: LikeService.likersStream(postId),
          emptyMessage: "No likes yet",
        ),
      ),
    );
  }

  void openProfile(BuildContext context, String userId) {
    Navigator.of(
      context,
    ).push(MaterialPageRoute(builder: (_) => ProfilePage(userId: userId)));
  }

  void openComments(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: colorScheme.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (context) => _CommentsBottomSheet(
        postId: postId,
        postOwnerId: post["userId"] as String?,
        postText: post["text"]?.toString(),
        postFileUrl: post["fileUrl"]?.toString(),
        postFileType: post["fileType"]?.toString(),
      ),
    );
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
          maxLines: 4,
          decoration: const InputDecoration(
            border: OutlineInputBorder(),
            labelText: "Post text",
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
            },
            child: const Text("Save"),
          ),
        ],
      ),
    );
  }

  String? _postPreviewText() {
    final text = (post["text"] ?? "").toString().trim();
    if (text.isNotEmpty) {
      return text.length > 200 ? "${text.substring(0, 200)}…" : text;
    }
    final fileType = post["fileType"]?.toString().trim() ?? "";
    if (fileType.isNotEmpty) {
      return "[$fileType attachment]";
    }
    return null;
  }

  Future<void> reportPost(BuildContext context) async {
    final currentUser = FirebaseAuth.instance.currentUser;
    if (currentUser == null) return;

    final reportedUserId =
        PostService.authorIdFromPost(post) ?? post["userId"]?.toString() ?? "";
    if (reportedUserId.isEmpty) return;

    final submitted = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (dialogContext) => _ReportPostDialog(
        postId: postId,
        reportedUserId: reportedUserId,
        postPreview: _postPreviewText(),
      ),
    );

    if (submitted == true && context.mounted) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text("Report submitted")));
    }
  }

  Future<void> hidePost(BuildContext context) async {
    final currentUser = FirebaseAuth.instance.currentUser;
    if (currentUser == null) return;

    final authorId =
        PostService.authorIdFromPost(post) ?? post["userId"]?.toString();
    final hiddenPosts = HiddenPostsService.instance;

    // Immediate local hide (Feed listens to HiddenPostsService).
    onPostHidden?.call(postId);

    try {
      await hiddenPosts.hidePost(postId: postId, postAuthorId: authorId);
    } on FirebaseException catch (e) {
      onPostUnhidden?.call(postId);
      if (!context.mounted) return;
      final hint = e.code == 'permission-denied'
          ? ' Permission denied — deploy firestore.rules for hiddenPosts.'
          : '';
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Could not hide post.$hint')),
      );
      return;
    } catch (_) {
      onPostUnhidden?.call(postId);
      if (!context.mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Could not hide post')),
      );
      return;
    }

    if (!context.mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: const Text(
          "Post hidden. You'll see fewer posts like this.",
        ),
        action: SnackBarAction(
          label: "Undo",
          onPressed: () async {
            onPostUnhidden?.call(postId);
            try {
              await hiddenPosts.unhidePost(postId: postId);
            } catch (_) {
              onPostHidden?.call(postId);
              // Service already restores local hide on failure.
            }
          },
        ),
      ),
    );
  }

  Future<void> sharePost(BuildContext context) async {
    await SharePostSheet.show(
      context,
      postId: postId,
      post: post,
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final currentUser = FirebaseAuth.instance.currentUser;
    final fileType = post["fileType"];
    final fileBase64 = post["fileBase64"];
    final fileUrl = post["fileUrl"];
    final postText = (post["text"] ?? "").toString();
    final userId = post["userId"] as String?;

    if (userId == null) {
      return const SizedBox.shrink();
    }

    return StreamBuilder<DocumentSnapshot>(
      stream: FirebaseFirestore.instance
          .collection("users")
          .doc(userId)
          .snapshots(),
      builder: (context, userSnapshot) {
        final userData = userSnapshot.data?.data() as Map<String, dynamic>?;
        final profileImageUrl = userData?["profileImageUrl"]?.toString() ?? "";
        final profileImageBase64 = userData?["profileImageBase64"] ?? "";
        final userName =
            userData?["fullName"] ?? post["userName"] ?? "Unknown User";
        final avatarImage = profileImageProvider(
          profileImageUrl: profileImageUrl,
          profileImageBase64: profileImageBase64,
        );

        return Container(
          margin: const EdgeInsets.only(bottom: 14),
          decoration: BoxDecoration(
            color: colorScheme.surface,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: colorScheme.outlineVariant),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(14, 12, 8, 0),
                child: Row(
                  children: [
                    GestureDetector(
                      onTap: () => openProfile(context, userId),
                      child: CircleAvatar(
                        radius: 19,
                        backgroundColor: const Color(0xFF5548F5),
                        backgroundImage: avatarImage,
                        child: avatarImage == null
                            ? Text(
                                userName.isNotEmpty
                                    ? userName[0].toUpperCase()
                                    : "?",
                                style: const TextStyle(color: Colors.white),
                              )
                            : null,
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: GestureDetector(
                        onTap: () => openProfile(context, userId),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              userName,
                              style: TextStyle(
                                fontWeight: FontWeight.w600,
                                color: colorScheme.onSurface,
                              ),
                            ),
                            Text(
                              formatPostTime(post["createdAt"]),
                              style: TextStyle(
                                color: colorScheme.onSurfaceVariant,
                                fontSize: 12,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                    PopupMenuButton<String>(
                      icon: Icon(
                        Icons.more_horiz,
                        color: colorScheme.onSurfaceVariant,
                      ),
                      onSelected: (value) {
                        if (canManage && value == "edit") editPost(context);
                        if (canManage && value == "delete") deletePost(context);
                        if (!canManage) {
                          if (value == "report") {
                            reportPost(context);
                          } else if (value == "hide") {
                            hidePost(context);
                          } else if (value == "share") {
                            sharePost(context);
                          }
                        }
                      },
                      itemBuilder: (context) {
                        if (canManage) {
                          return const [
                            PopupMenuItem(
                              value: "edit",
                              child: Text("Edit Post"),
                            ),
                            PopupMenuItem(
                              value: "delete",
                              child: Text("Delete Post"),
                            ),
                          ];
                        }
                        return const [
                          PopupMenuItem(
                            value: "hide",
                            child: Text("Not interested"),
                          ),
                          PopupMenuItem(value: "share", child: Text("Share")),
                          PopupMenuItem(
                            value: "report",
                            child: Text("Report post"),
                          ),
                        ];
                      },
                    ),
                  ],
                ),
              ),

              if (postText.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.fromLTRB(14, 10, 14, 0),
                  child: Text(
                    postText,
                    style: TextStyle(color: colorScheme.onSurface),
                  ),
                ),

              if (fileType == "image" && fileBase64 != null) ...[
                const SizedBox(height: 10),
                GestureDetector(
                  onTap: () =>
                      _openFullScreenImage(context, base64Decode(fileBase64)),
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxHeight: 500),
                    child: Image.memory(
                      base64Decode(fileBase64),
                      width: double.infinity,
                      fit: BoxFit.fitWidth,
                      filterQuality: FilterQuality.high,
                      gaplessPlayback: true,
                    ),
                  ),
                ),
              ],

              if (fileType == "image" &&
                  fileBase64 == null &&
                  fileUrl != null &&
                  fileUrl.toString().isNotEmpty) ...[
                const SizedBox(height: 10),
                GestureDetector(
                  onTap: () {
                    showDialog(
                      context: context,
                      barrierColor: Colors.black87,
                      builder: (context) => Dialog.fullscreen(
                        backgroundColor: Colors.black,
                        child: Stack(
                          children: [
                            InteractiveViewer(
                              child: Center(
                                child: Image.network(
                                  fileUrl.toString(),
                                  fit: BoxFit.contain,
                                ),
                              ),
                            ),
                            Positioned(
                              top: MediaQuery.of(context).padding.top + 8,
                              right: 8,
                              child: IconButton(
                                icon: const Icon(
                                  Icons.close,
                                  color: Colors.white,
                                  size: 28,
                                ),
                                onPressed: () => Navigator.pop(context),
                              ),
                            ),
                          ],
                        ),
                      ),
                    );
                  },
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxHeight: 500),
                    child: Image.network(
                      fileUrl.toString(),
                      width: double.infinity,
                      fit: BoxFit.fitWidth,
                      filterQuality: FilterQuality.high,
                      gaplessPlayback: true,
                    ),
                  ),
                ),
              ],

              if (isVideoPost(post)) ...[
                const SizedBox(height: 10),
                FeedVideoPlayer(videoUrl: postVideoUrl(post)!),
              ],

              if (!canManage) ...[
                Divider(height: 1, thickness: 1, color: theme.dividerColor),
                _PostActionBar(
                  postId: postId,
                  post: post,
                  currentUser: currentUser,
                  onOpenLikers: () => openLikersList(context),
                  onOpenComments: () => openComments(context),
                  onShare: () => sharePost(context),
                ),
              ],
            ],
          ),
        );
      },
    );
  }
}

Widget _postActionChip({
  required IconData icon,
  required String label,
  required Color color,
  required VoidCallback onPressed,
  VoidCallback? onLabelTap,
}) {
  return TextButton(
    onPressed: onPressed,
    style: TextButton.styleFrom(
      overlayColor: color.withOpacity(0.08),
      minimumSize: const Size(0, 34),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
    ),
    child: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icon, size: 17, color: color),
        const SizedBox(width: 4),
        onLabelTap != null
            ? GestureDetector(
                onTap: onLabelTap,
                child: Text(
                  label,
                  style: TextStyle(color: color, fontSize: 13),
                ),
              )
            : Text(label, style: TextStyle(color: color, fontSize: 13)),
      ],
    ),
  );
}

class _PostActionBar extends StatefulWidget {
  final String postId;
  final Map<String, dynamic> post;
  final User? currentUser;
  final VoidCallback onOpenLikers;
  final VoidCallback onOpenComments;
  final VoidCallback onShare;

  const _PostActionBar({
    required this.postId,
    required this.post,
    required this.currentUser,
    required this.onOpenLikers,
    required this.onOpenComments,
    required this.onShare,
  });

  @override
  State<_PostActionBar> createState() => _PostActionBarState();
}

class _PostActionBarState extends State<_PostActionBar> {
  bool? _optimisticIsLiked;
  int _optimisticLikesDelta = 0;
  int _optimisticCommentsDelta = 0;
  bool _likeInFlight = false;

  Future<void> _toggleLike(bool streamIsLiked) async {
    final user = widget.currentUser;
    if (user == null || _likeInFlight) return;

    final currentlyLiked = _optimisticIsLiked ?? streamIsLiked;

    setState(() {
      _likeInFlight = true;
      _optimisticIsLiked = !currentlyLiked;
      _optimisticLikesDelta += currentlyLiked ? -1 : 1;
    });

    try {
      final senderName = await UserService.getDisplayName(user.uid);
      await LikeService.toggleLike(
        postId: widget.postId,
        userId: user.uid,
        senderName: senderName,
        postOwnerId: widget.post["userId"] as String?,
        postText: widget.post["text"]?.toString(),
        postFileUrl: widget.post["fileUrl"]?.toString(),
        postFileType: widget.post["fileType"]?.toString(),
      );
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _optimisticIsLiked = currentlyLiked;
        _optimisticLikesDelta += currentlyLiked ? 1 : -1;
      });
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text("Failed to update like: $e")));
    } finally {
      if (mounted) {
        setState(() => _likeInFlight = false);
      }
    }
  }

  void bumpCommentsCount() {
    if (mounted) {
      setState(() => _optimisticCommentsDelta += 1);
    }
  }

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final baseLikes = widget.post["likesCount"] ?? widget.post["likes"] ?? 0;
    final baseComments = widget.post["commentsCount"] ?? 0;

    return StreamBuilder<DocumentSnapshot>(
      stream: FirebaseFirestore.instance
          .collection("posts")
          .doc(widget.postId)
          .snapshots(),
      builder: (context, postSnapshot) {
        final postData = postSnapshot.data?.data() as Map<String, dynamic>?;
        final streamLikes =
            postData?["likesCount"] ?? postData?["likes"] ?? baseLikes;
        final streamComments = postData?["commentsCount"] ?? baseComments;
        final likesCount =
            ((streamLikes as num).toInt() + _optimisticLikesDelta).clamp(
              0,
              999999,
            );
        final commentsCount =
            ((streamComments as num).toInt() + _optimisticCommentsDelta).clamp(
              0,
              999999,
            );

        return StreamBuilder<bool>(
          stream: widget.currentUser != null
              ? LikeService.isLikedStream(
                  widget.postId,
                  widget.currentUser!.uid,
                )
              : Stream.value(false),
          builder: (context, likeSnap) {
            final streamIsLiked = likeSnap.data ?? false;
            final isLiked = _optimisticIsLiked ?? streamIsLiked;

            if (_optimisticIsLiked != null &&
                _optimisticIsLiked == streamIsLiked) {
              WidgetsBinding.instance.addPostFrameCallback((_) {
                if (mounted && _optimisticLikesDelta != 0) {
                  setState(() {
                    _optimisticIsLiked = null;
                    _optimisticLikesDelta = 0;
                  });
                }
              });
            }

            return Padding(
              padding: const EdgeInsets.fromLTRB(8, 2, 8, 6),
              child: Row(
                children: [
                  _postActionChip(
                    icon: isLiked ? Icons.favorite : Icons.favorite_border,
                    label: "$likesCount",
                    color: isLiked
                        ? Colors.redAccent
                        : colorScheme.onSurfaceVariant,
                    onPressed: () => _toggleLike(streamIsLiked),
                    onLabelTap: likesCount > 0 ? widget.onOpenLikers : null,
                  ),
                  const SizedBox(width: 8),
                  _postActionChip(
                    icon: Icons.chat_bubble_outline,
                    label: "$commentsCount",
                    color: colorScheme.onSurfaceVariant,
                    onPressed: widget.onOpenComments,
                  ),
                  const SizedBox(width: 8),
                  _postActionChip(
                    icon: Icons.share_outlined,
                    label: "Share",
                    color: colorScheme.onSurfaceVariant,
                    onPressed: widget.onShare,
                  ),
                ],
              ),
            );
          },
        );
      },
    );
  }
}

class _ReportPostDialog extends StatefulWidget {
  final String postId;
  final String reportedUserId;
  final String? postPreview;

  const _ReportPostDialog({
    required this.postId,
    required this.reportedUserId,
    this.postPreview,
  });

  @override
  State<_ReportPostDialog> createState() => _ReportPostDialogState();
}

class _ReportPostDialogState extends State<_ReportPostDialog> {
  static const List<String> _reasons = [
    "Bullying or harassment",
    "Inappropriate image or video",
    "Other",
  ];

  final TextEditingController _otherController = TextEditingController();
  final GlobalKey<FormState> _formKey = GlobalKey<FormState>();
  String? _selectedReason;
  String? _errorText;
  bool _submitting = false;

  @override
  void dispose() {
    _otherController.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_submitting) return;

    if (_selectedReason == null) {
      setState(() => _errorText = "Please select a reason");
      return;
    }

    if (_selectedReason == "Other") {
      if (!(_formKey.currentState?.validate() ?? false)) {
        return;
      }
    }

    final reason = _selectedReason == "Other"
        ? _otherController.text.trim()
        : _selectedReason!;
    if (reason.isEmpty) {
      setState(() => _errorText = "Please enter a reason");
      return;
    }

    final currentUser = FirebaseAuth.instance.currentUser;
    if (currentUser == null) return;

    setState(() {
      _submitting = true;
      _errorText = null;
    });

    final reportId = "post_${widget.postId}_${currentUser.uid}";
    final payload = <String, dynamic>{
      "type": "post",
      "postId": widget.postId,
      "reportedUserId": widget.reportedUserId,
      "reporterId": currentUser.uid,
      "reason": reason,
      "status": "pending",
      "reportedAt": FieldValue.serverTimestamp(),
    };
    final preview = widget.postPreview;
    if (preview != null && preview.isNotEmpty) {
      payload["postPreview"] = preview;
    }

    try {
      await FirebaseFirestore.instance.collection("reports").doc(reportId).set(payload);
    } on FirebaseException catch (e) {
      if (!mounted) return;
      setState(() {
        _submitting = false;
        _errorText = e.code == "permission-denied"
            ? "You already reported this post"
            : "Could not submit report: ${e.message ?? e.code}";
      });
      return;
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _submitting = false;
        _errorText = "Could not submit report";
      });
      return;
    }

    if (!mounted) return;
    Navigator.of(context).pop(true);
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text("Report post"),
      content: SizedBox(
        width: 360,
        child: Form(
          key: _formKey,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                for (final reason in _reasons)
                  RadioListTile<String>(
                    dense: true,
                    contentPadding: EdgeInsets.zero,
                    title: Text(reason),
                    value: reason,
                    groupValue: _selectedReason,
                    onChanged: _submitting
                        ? null
                        : (value) {
                            setState(() {
                              _selectedReason = value;
                              _errorText = null;
                            });
                          },
                  ),
                if (_selectedReason == "Other") ...[
                  const SizedBox(height: 8),
                  TextFormField(
                    controller: _otherController,
                    enabled: !_submitting,
                    maxLines: 3,
                    decoration: const InputDecoration(
                      border: OutlineInputBorder(),
                      labelText: "Describe the issue",
                    ),
                    validator: (value) {
                      if (_selectedReason == "Other" &&
                          (value == null || value.trim().isEmpty)) {
                        return "Please enter a reason";
                      }
                      return null;
                    },
                  ),
                ],
                if (_errorText != null) ...[
                  const SizedBox(height: 12),
                  Text(
                    _errorText!,
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.error,
                      fontSize: 13,
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: _submitting
              ? null
              : () => Navigator.of(context).pop(false),
          child: const Text("Cancel"),
        ),
        ElevatedButton(
          onPressed: _submitting ? null : _submit,
          child: _submitting
              ? const SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : const Text("Submit"),
        ),
      ],
    );
  }
}

class _CommentsBottomSheet extends StatefulWidget {
  final String postId;
  final String? postOwnerId;
  final String? postText;
  final String? postFileUrl;
  final String? postFileType;

  const _CommentsBottomSheet({
    required this.postId,
    this.postOwnerId,
    this.postText,
    this.postFileUrl,
    this.postFileType,
  });

  @override
  State<_CommentsBottomSheet> createState() => _CommentsBottomSheetState();
}

class _CommentsBottomSheetState extends State<_CommentsBottomSheet> {
  final TextEditingController _commentController = TextEditingController();
  final FocusNode _commentFocusNode = FocusNode();
  bool _isSending = false;
  final List<Map<String, dynamic>> _pendingComments = [];
  late final Stream<QuerySnapshot<Map<String, dynamic>>> _commentsStream;

  @override
  void initState() {
    super.initState();
    _commentsStream = CommentService.commentsForPost(widget.postId);
  }

  @override
  void dispose() {
    _commentFocusNode.dispose();
    _commentController.dispose();
    super.dispose();
  }

  Future<void> _submitComment({bool skipBullyingCheck = false}) async {
    final text = _commentController.text.trim();
    final user = FirebaseAuth.instance.currentUser;
    if (text.isEmpty || user == null || _isSending) return;

    setState(() => _isSending = true);

    if (!skipBullyingCheck) {
      var proceedToSend = false;
      try {
        final result = await BullyingService.predict(text);
        final aiUnavailable = result['aiUnavailable'] == true;
        final isBullying = result['is_bullying'] == true;

        if (!aiUnavailable && isBullying) {
          if (!mounted) return;

          setState(() => _isSending = false);

          final sheetResult = await showBullyingRewriteSheet(
            context: context,
            originalText: text,
          );
          if (!mounted) return;

          switch (sheetResult?.choice) {
            case BullyingRewriteChoice.editMessage:
              // Keep original text in the field for editing.
              return;
            case BullyingRewriteChoice.sendAnyway:
              await _submitComment(skipBullyingCheck: true);
              return;
            case BullyingRewriteChoice.cancel:
            case null:
              return;
          }
        }

        proceedToSend = true;
      } finally {
        if (mounted && !proceedToSend) {
          setState(() => _isSending = false);
        }
      }
    }

    final commentId =
        FirebaseFirestore.instance.collection('comments').doc().id;
    final userName = user.displayName ?? 'You';

    setState(() {
      _isSending = true;
      _pendingComments.insert(0, {
        'id': commentId,
        'userId': user.uid,
        'userName': userName,
        'text': text,
        'isBullying': false,
        'pendingAiCheck': true,
        'createdAt': Timestamp.now(),
      });
    });
    _commentController.clear();

    try {
      await CommentService.addComment(
        commentId: commentId,
        postId: widget.postId,
        userId: user.uid,
        text: text,
        pendingAiCheck: true,
        postOwnerId: widget.postOwnerId,
        postText: widget.postText,
        postFileUrl: widget.postFileUrl,
        postFileType: widget.postFileType,
        userName: userName,
      );

      debugPrint('COMMENT_WRITE_SUCCESS id=$commentId');

      unawaited(
        CommentService.finalizeBullyingCheck(
          commentId: commentId,
          postId: widget.postId,
          userId: user.uid,
          text: text,
        ),
      );
    } on CommentSuspendedException catch (e) {
      if (!mounted) return;
      setState(() {
        _pendingComments.removeWhere((c) => c['id'] == commentId);
      });
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(e.message)),
      );
    } on FirebaseException catch (e) {
      if (!mounted) return;
      setState(() {
        _pendingComments.removeWhere((c) => c['id'] == commentId);
      });
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            "Failed to save comment: ${formatFirestoreErrorForUi(e)}",
          ),
        ),
      );
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _pendingComments.removeWhere((c) => c['id'] == commentId);
      });
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text("Failed to submit comment: $e")));
    } finally {
      if (mounted) {
        setState(() => _isSending = false);
      }
    }
  }

  Widget _buildCommentsList() {
    return StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
      stream: _commentsStream,
      builder: (context, snapshot) {
        if (snapshot.hasError) {
          logFirestoreStreamError(
            'comments query (postId=${widget.postId})',
            snapshot.error!,
            snapshot.stackTrace,
          );
          final errorMessage = formatFirestoreErrorForUi(snapshot.error!);
          final colorScheme = Theme.of(context).colorScheme;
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
                  Text(
                    errorMessage,
                    style: const TextStyle(color: Colors.red, fontSize: 12),
                    textAlign: TextAlign.center,
                  ),
                ],
              ),
            ),
          );
        }

        if (snapshot.connectionState == ConnectionState.waiting &&
            !snapshot.hasData &&
            _pendingComments.isEmpty) {
          return const Center(child: CircularProgressIndicator());
        }

        final firestoreComments = snapshot.data?.docs ?? [];
        final createdAtById = <String, dynamic>{
          for (final doc in firestoreComments) doc.id: doc.data()['createdAt'],
        };
        final stableIds = {
          for (final entry in createdAtById.entries)
            if (entry.value != null) entry.key,
        };
        final pendingVisible = _pendingComments
            .where((c) => !stableIds.contains(c['id']))
            .toList();
        final pendingVisibleIds = {
          for (final c in pendingVisible) c['id'],
        };

        if (pendingVisible.length != _pendingComments.length) {
          for (final pending in _pendingComments) {
            final id = pending['id']?.toString() ?? '';
            if (stableIds.contains(id)) {
              debugPrint(
                'COMMENT_STREAM_SEEN id=$id createdAt=${createdAtById[id]}',
              );
            }
          }
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (!mounted) return;
            final prunedIds = _pendingComments
                .where((c) => stableIds.contains(c['id']))
                .map((c) => c['id'])
                .toList();
            setState(() {
              _pendingComments.removeWhere(
                (c) => stableIds.contains(c['id']),
              );
            });
            for (final id in prunedIds) {
              debugPrint('COMMENT_PENDING_PRUNED id=$id');
            }
          });
        }

        final allComments = <Map<String, dynamic>>[
          ...pendingVisible,
          ...firestoreComments
              .where((doc) => !pendingVisibleIds.contains(doc.id))
              .map((doc) {
                return {...doc.data(), 'id': doc.id};
              }),
        ];

        if (allComments.isEmpty) {
          return Center(
            child: Text(
              "No comments yet.",
              style: TextStyle(
                color: Theme.of(context).colorScheme.onSurfaceVariant,
              ),
            ),
          );
        }

        return ListView.builder(
          itemCount: allComments.length,
          itemBuilder: (context, index) {
            final comment = allComments[index];
            final commentId = comment['id']?.toString() ?? '';

            return CommentTile(
              key: ValueKey(commentId),
              commentId: commentId,
              comment: comment,
              postId: widget.postId,
            );
          },
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    return Padding(
      padding: EdgeInsets.only(
        left: 22,
        right: 22,
        top: 22,
        bottom: MediaQuery.of(context).viewInsets.bottom + 22,
      ),
      child: SizedBox(
        height: 520,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              "Comments",
              style: theme.textTheme.titleLarge?.copyWith(
                fontWeight: FontWeight.bold,
                color: colorScheme.onSurface,
              ),
            ),
            const SizedBox(height: 16),
            Expanded(child: _buildCommentsList()),
            Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _commentController,
                    focusNode: _commentFocusNode,
                    autofillHints: null,
                    enableSuggestions: true,
                    autocorrect: true,
                    keyboardType: TextInputType.text,
                    decoration: InputDecoration(
                      hintText: "Write a comment...",
                      filled: true,
                      fillColor: colorScheme.surfaceContainerHighest,
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(18),
                        borderSide: BorderSide.none,
                      ),
                    ),
                    style: TextStyle(color: colorScheme.onSurface),
                  ),
                ),
                const SizedBox(width: 10),
                ElevatedButton(
                  onPressed: _isSending ? null : _submitComment,
                  child: _isSending
                      ? const SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Text("Send"),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
