import 'package:flutter/material.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:cloud_firestore/cloud_firestore.dart';

import '../services/bullying_service.dart';
import '../services/post_service.dart';
import '../services/somali_language_service.dart';
import '../utils/media_helpers.dart';
import 'bullying_rewrite_sheet.dart';

class CreatePostBox extends StatefulWidget {
  const CreatePostBox({super.key});

  @override
  State<CreatePostBox> createState() => _CreatePostBoxState();
}

class _CreatePostBoxState extends State<CreatePostBox> {
  final postController = TextEditingController();
  final postFocusNode = FocusNode();
  final postService = PostService();

  bool isPosting = false;

  Future<void> submitPost() async {
    if (isPosting) return;

    final text = postController.text.trim();

    if (text.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text("Please write something first")),
      );
      return;
    }

    try {
      setState(() => isPosting = true);

      final language = await SomaliLanguageService.validate(text);
      if (!mounted) return;

      if (language['aiUnavailable'] == true) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              "Text check unavailable. Please try again.",
            ),
          ),
        );
        return;
      }

      if (language['is_somali'] != true) {
        final editText = await showSomaliLanguageWarning(context);
        if (!mounted) return;
        if (editText == true) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted) postFocusNode.requestFocus();
          });
        } else {
          postController.clear();
          postFocusNode.unfocus();
        }
        return;
      }

      final result = await BullyingService.predict(text);
      if (!mounted) return;

      if (result['aiUnavailable'] == true) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              "Text check unavailable. Please try again.",
            ),
          ),
        );
        return;
      }

      if (result['is_bullying'] == true) {
        final editPost = await showTextPostBullyingWarning(context);
        if (!mounted) return;
        if (editPost == true) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted) postFocusNode.requestFocus();
          });
        } else {
          postController.clear();
          postFocusNode.unfocus();
        }
        return;
      }

      await postService.createPost(text);

      postController.clear();

      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text("Post created successfully")),
      );
    } catch (e) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text("Failed to create post: $e")));
    } finally {
      if (mounted) setState(() => isPosting = false);
    }
  }

  @override
  void dispose() {
    postFocusNode.dispose();
    postController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final user = FirebaseAuth.instance.currentUser;
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    return StreamBuilder<DocumentSnapshot>(
      stream: FirebaseFirestore.instance
          .collection("users")
          .doc(user?.uid)
          .snapshots(),
      builder: (context, snapshot) {
        final userData = snapshot.data?.data() as Map<String, dynamic>?;
        final fullName = userData?["fullName"] ?? "User";
        final profileImageUrl = userData?["profileImageUrl"]?.toString() ?? "";
        final profileImageBase64 = userData?["profileImageBase64"] ?? "";
        final avatarImage = profileImageProvider(
          profileImageUrl: profileImageUrl,
          profileImageBase64: profileImageBase64,
        );

        return Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: colorScheme.surface,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: colorScheme.outlineVariant),
            boxShadow: [
              BoxShadow(
                color: colorScheme.shadow.withValues(alpha: 0.03),
                blurRadius: 10,
                offset: const Offset(0, 4),
              ),
            ],
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  CircleAvatar(
                    radius: 20,
                    backgroundColor: const Color(0xFF5548F5),
                    backgroundImage: avatarImage,
                    child: avatarImage == null
                        ? Text(
                            fullName.isNotEmpty
                                ? fullName[0].toUpperCase()
                                : "U",
                            style: const TextStyle(
                              color: Colors.white,
                              fontWeight: FontWeight.w600,
                            ),
                          )
                        : null,
                  ),
                  const SizedBox(width: 10),
                  Text(
                    "Create a post",
                    style: TextStyle(
                      fontWeight: FontWeight.w600,
                      fontSize: 15,
                      color: colorScheme.onSurface,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              TextField(
                controller: postController,
                focusNode: postFocusNode,
                maxLines: 3,
                minLines: 2,
                decoration: InputDecoration(
                  hintText: "What's on your mind, $fullName?",
                  hintStyle: TextStyle(
                    color: colorScheme.onSurfaceVariant,
                    fontSize: 14,
                  ),
                  filled: true,
                  fillColor: colorScheme.surfaceContainerHighest,
                  contentPadding: const EdgeInsets.all(14),
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(12),
                    borderSide: BorderSide(color: colorScheme.outlineVariant),
                  ),
                  enabledBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(12),
                    borderSide: BorderSide(color: colorScheme.outlineVariant),
                  ),
                  focusedBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(12),
                    borderSide: const BorderSide(
                      color: Color(0xFF5548F5),
                      width: 1.5,
                    ),
                  ),
                ),
                style: TextStyle(color: colorScheme.onSurface),
              ),
              const SizedBox(height: 12),
              Align(
                alignment: Alignment.centerRight,
                child: SizedBox(
                  height: 40,
                  child: ElevatedButton.icon(
                    onPressed: isPosting ? null : submitPost,
                    icon: isPosting
                        ? const SizedBox(
                            width: 16,
                            height: 16,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: Colors.white,
                            ),
                          )
                        : const Icon(Icons.send_rounded, size: 18),
                    label: Text(isPosting ? "Checking..." : "Post"),
                    style: ElevatedButton.styleFrom(
                      backgroundColor: const Color(0xFF5548F5),
                      foregroundColor: Colors.white,
                      elevation: 0,
                      padding: const EdgeInsets.symmetric(horizontal: 20),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(10),
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}
