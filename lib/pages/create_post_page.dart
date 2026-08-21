import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import '../widgets/bullying_rewrite_sheet.dart';
import '../widgets/responsive_app_shell.dart';
import 'package:firebase_auth/firebase_auth.dart';
import '../services/bullying_service.dart';
import '../services/media_moderation_service.dart';
import '../services/post_service.dart';
import '../services/supabase_storage_service.dart';

class CreatePostPage extends StatefulWidget {
  const CreatePostPage({super.key});

  @override
  State<CreatePostPage> createState() => _CreatePostPageState();
}

class _CreatePostPageState extends State<CreatePostPage> {
  final textController = TextEditingController();
  final textFocusNode = FocusNode();
  final postService = PostService();

  String? selectedFileName;
  String? selectedFileType;
  XFile? selectedImageFile;
  XFile? selectedVideoFile;
  bool isPosting = false;
  bool isUploadingFile = false;

  Future<void> pickImage() async {
    final picker = ImagePicker();

    final XFile? image = await picker.pickImage(source: ImageSource.gallery);

    if (image == null) return;

    setState(() {
      selectedFileName = image.name;
      selectedFileType = "image";
      selectedImageFile = image;
      selectedVideoFile = null;
    });
  }

  Future<void> pickVideo() async {
    final picker = ImagePicker();

    final XFile? video = await picker.pickVideo(source: ImageSource.gallery);

    if (video == null) return;

    setState(() {
      selectedFileName = video.name;
      selectedFileType = "video";
      selectedImageFile = null;
      selectedVideoFile = video;
    });
  }

  Future<void> submitPost() async {
    if (isPosting) return;

    final text = textController.text.trim();
    final user = FirebaseAuth.instance.currentUser;

    if (user == null) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text("You must be logged in")));
      return;
    }

    if (text.isEmpty &&
        selectedImageFile == null &&
        selectedVideoFile == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text("Write something or choose a file")),
      );
      return;
    }

    try {
      setState(() {
        isPosting = true;
        isUploadingFile =
            selectedImageFile != null || selectedVideoFile != null;
      });

      // Text-only posts: moderate caption before any Firestore write.
      // Image/video (+ caption) keep their existing behaviour unchanged.
      final isTextOnly =
          selectedImageFile == null && selectedVideoFile == null && text.isNotEmpty;
      if (isTextOnly) {
        final result = await BullyingService.predict(text);
        if (!mounted) return;

        if (result['aiUnavailable'] == true) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text("Text check unavailable. Please try again."),
            ),
          );
          return;
        }

        if (result['is_bullying'] == true) {
          final editPost = await showTextPostBullyingWarning(context);
          if (!mounted) return;
          if (editPost == true) {
            WidgetsBinding.instance.addPostFrameCallback((_) {
              if (mounted) textFocusNode.requestFocus();
            });
          } else {
            textController.clear();
            textFocusNode.unfocus();
          }
          return;
        }
      }

      // Upload target: original by default; swapped to beep-censored copy only
      // after the user confirms "Post anyway" on a flagged video.
      XFile? fileToUpload = selectedImageFile ?? selectedVideoFile;
      String? uploadFileName = selectedFileName;

      // Pre-upload video bullying check via local ASR (PostService unchanged).
      // Fail closed: never publish if moderation is unavailable.
      if (selectedVideoFile != null) {
        Map<String, dynamic>? moderation;
        while (moderation == null) {
          try {
            debugPrint('CREATE POST MODERATION START');
            moderation = await MediaModerationService.moderateVideo(
              filePath: selectedVideoFile!.path,
            );
            final transcript =
                (moderation['transcript'] ?? '').toString();
            final terms = moderation['detected_terms'];
            final termsCount = terms is List ? terms.length : 0;
            final censoredAvailable =
                MediaModerationService.censoredDownloadUrl(moderation) != null;
            debugPrint(
              'CREATE POST MODERATION OK '
              'transcript_length=${transcript.length} '
              'is_bullying=${moderation['is_bullying']} '
              'terms_count=$termsCount '
              'censored_available=$censoredAvailable',
            );
          } catch (e) {
            debugPrint('CREATE POST MODERATION FAILED error=$e');
            if (!mounted) return;
            final retry = await showDialog<bool>(
              context: context,
              builder: (ctx) => AlertDialog(
                title: const Text('Moderation unavailable'),
                content: const Text(
                  'Video moderation is unavailable. Please try again.',
                ),
                actions: [
                  TextButton(
                    onPressed: () => Navigator.pop(ctx, false),
                    child: const Text('Cancel'),
                  ),
                  TextButton(
                    onPressed: () => Navigator.pop(ctx, true),
                    child: const Text('Retry'),
                  ),
                ],
              ),
            );
            if (retry == true) {
              continue;
            }
            // Stay on Create Post; keep selected video.
            return;
          }
        }

        if (moderation['no_audio_track'] == true) {
          if (!mounted) return;
          final proceed = await showDialog<bool>(
            context: context,
            builder: (ctx) => AlertDialog(
              content: const Text(
                'Muuqaalkani cod ma laha. Ma rabtaa inaad sidaas kuso dhigto?',
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(ctx, false),
                  child: const Text('Cancel'),
                ),
                TextButton(
                  onPressed: () => Navigator.pop(ctx, true),
                  child: const Text('Post'),
                ),
              ],
            ),
          );
          if (proceed != true) {
            return;
          }
        } else if (moderation['is_bullying'] == true &&
            MediaModerationService.hasMatchedBadWords(moderation)) {
          if (!mounted) return;
          final warning = (moderation['warning'] as Map?) ?? {};
          final transcript = (moderation['transcript'] ?? '').toString();
          final note = (moderation['timestamp_note'] ?? '').toString();
          final censoredUrl =
              MediaModerationService.censoredDownloadUrl(moderation);
          final censoredReady = censoredUrl != null && censoredUrl.isNotEmpty;
          final proceed = await showDialog<bool>(
            context: context,
            builder: (ctx) => AlertDialog(
              title: const Text('Video flagged'),
              content: SingleChildScrollView(
                child: Text(
                  '${warning['message'] ?? 'Bullying language was detected in this video.'}\n\n'
                  'Transcript: ${transcript.isEmpty ? '(empty)' : transcript}\n\n'
                  '$note\n\n'
                  '${censoredReady ? 'A censored version is ready. Post anyway will upload the beep-censored copy; the original file was not overwritten.' : 'A beep-censored copy was not available from the server; posting the original is blocked.'}',
                ),
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(ctx, false),
                  child: const Text('Cancel'),
                ),
                TextButton(
                  onPressed: () => Navigator.pop(ctx, true),
                  child: const Text('Post anyway'),
                ),
              ],
            ),
          );
          if (proceed != true) {
            return;
          }

          // Post anyway → upload the server beep-censored copy, never the original.
          if (!censoredReady) {
            if (!mounted) return;
            ScaffoldMessenger.of(context).showSnackBar(
              const SnackBar(
                content: Text(
                  'Beep-censored video was not available. Post cancelled to avoid uploading the original.',
                ),
              ),
            );
            return;
          }
          try {
            final censoredPath =
                await MediaModerationService.downloadCensoredFile(
                  censoredUrl,
                );
            final censoredFile = XFile(censoredPath);
            fileToUpload = censoredFile;
            uploadFileName = censoredFile.name;
            debugPrint(
              'create_post: uploading beep-censored video $censoredPath',
            );
          } catch (e) {
            if (!mounted) return;
            ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(
                content: Text('Failed to download censored video: $e'),
              ),
            );
            return;
          }
        } else {
          // Clean video, or classifier-only bullying with zero matched terms:
          // allow the original (no beep-censored copy exists).
          if (!mounted) return;
          final transcript = (moderation['transcript'] ?? '').toString();
          final proceed = await showDialog<bool>(
            context: context,
            builder: (ctx) => AlertDialog(
              title: const Text('Video transcript'),
              content: SingleChildScrollView(
                child: Text(
                  transcript.isEmpty
                      ? 'No speech was detected in this video. Post the original?'
                      : 'Transcript:\n\n$transcript',
                ),
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(ctx, false),
                  child: const Text('Cancel'),
                ),
                TextButton(
                  onPressed: () => Navigator.pop(ctx, true),
                  child: const Text('Post'),
                ),
              ],
            ),
          );
          if (proceed != true) {
            return;
          }
        }
      }

      debugPrint("create_post: selectedFileName=$uploadFileName");
      debugPrint("create_post: selectedFileType=$selectedFileType");
      if (fileToUpload != null) {
        debugPrint("create_post: starting Supabase Storage upload");
      }

      await postService.createPost(
        text,
        mediaFile: fileToUpload,
        fileName: uploadFileName,
        fileType: selectedFileType,
        onUploadProgress: (progress) {
          debugPrint(
            "create_post: upload progress ${(progress * 100).toStringAsFixed(0)}%",
          );
        },
      );

      textController.clear();

      setState(() {
        selectedFileName = null;
        selectedFileType = null;
        selectedImageFile = null;
        selectedVideoFile = null;
      });

      if (!mounted) return;

      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text("Post created successfully")),
      );

      Navigator.pushReplacementNamed(context, "/feed");
    } on PostSuspendedException catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(e.message)),
      );
    } on StorageUploadException catch (e) {
      debugPrint(
        'create_post StorageUploadException: code=${e.code}, message=${e.message}',
      );
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Failed to create post: [${e.code ?? "upload-error"}] ${e.message}',
          ),
        ),
      );
    } catch (e) {
      debugPrint('create_post error: $e');
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text("Failed to create post: $e")));
    } finally {
      if (mounted) {
        setState(() {
          isPosting = false;
          isUploadingFile = false;
        });
      }
    }
  }

  @override
  void dispose() {
    textFocusNode.dispose();
    textController.dispose();
    super.dispose();
  }

  Widget filePreview() {
    if (selectedFileName == null) {
      return Builder(
        builder: (context) {
          final colorScheme = Theme.of(context).colorScheme;
          return Container(
            height: 170,
            width: double.infinity,
            decoration: BoxDecoration(
              color: colorScheme.surfaceContainerHighest,
              borderRadius: BorderRadius.circular(18),
              border: Border.all(color: colorScheme.outlineVariant),
            ),
            child: Center(
              child: Text(
                "No image or video selected yet",
                style: TextStyle(color: colorScheme.onSurfaceVariant),
              ),
            ),
          );
        },
      );
    }

    return Builder(
      builder: (context) {
        final colorScheme = Theme.of(context).colorScheme;
        return Container(
          width: double.infinity,
          padding: const EdgeInsets.all(18),
          decoration: BoxDecoration(
            color: colorScheme.surfaceContainerHighest,
            borderRadius: BorderRadius.circular(18),
            border: Border.all(color: colorScheme.primary),
          ),
          child: Row(
            children: [
              Icon(
                selectedFileType == "image" ? Icons.image : Icons.video_library,
                color: colorScheme.primary,
                size: 36,
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Text(
                  selectedFileName!,
                  style: const TextStyle(fontWeight: FontWeight.w600),
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              IconButton(
                onPressed: isPosting
                    ? null
                    : () {
                        setState(() {
                          selectedFileName = null;
                          selectedFileType = null;
                          selectedImageFile = null;
                          selectedVideoFile = null;
                        });
                      },
                icon: const Icon(Icons.close),
              ),
            ],
          ),
        );
      },
    );
  }

  Widget uploadButton(IconData icon, String label, VoidCallback onTap) {
    return OutlinedButton.icon(
      onPressed: isPosting ? null : onTap,
      icon: Icon(icon),
      label: Text(label),
      style: OutlinedButton.styleFrom(
        padding: const EdgeInsets.symmetric(vertical: 18),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final isMobile =
        MediaQuery.sizeOf(context).width < ResponsiveAppShell.desktopBreakpoint;
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    return ResponsiveAppShell(
      activeRoute: "/create-post",
      title: "Create Post",
      backgroundColor: theme.scaffoldBackgroundColor,
      child: Container(
        color: theme.scaffoldBackgroundColor,
        padding: EdgeInsets.all(isMobile ? 16 : 36),
        child: Center(
          child: SingleChildScrollView(
            child: ConstrainedBox(
              constraints: BoxConstraints(
                maxWidth: isMobile ? double.infinity : 760,
              ),
              child: Container(
                width: double.infinity,
                padding: EdgeInsets.all(isMobile ? 20 : 32),
                decoration: BoxDecoration(
                  color: colorScheme.surface,
                  borderRadius: BorderRadius.circular(isMobile ? 20 : 28),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text(
                      "Create New Post",
                      softWrap: true,
                      style: TextStyle(
                        fontSize: isMobile ? 24 : 32,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    const SizedBox(height: 10),
                    const Text(
                      "Share text, images, or videos with CyberSafe users.",
                      softWrap: true,
                      style: TextStyle(color: Color(0xFF64748B), fontSize: 16),
                    ),
                    const SizedBox(height: 28),
                    TextField(
                      controller: textController,
                      focusNode: textFocusNode,
                      maxLines: 5,
                      enabled: !isPosting,
                      decoration: InputDecoration(
                        hintText: "What's on your mind?",
                        filled: true,
                        fillColor: colorScheme.surfaceContainerHighest,
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(18),
                          borderSide: BorderSide.none,
                        ),
                      ),
                    ),
                    const SizedBox(height: 24),
                    if (isMobile) ...[
                      SizedBox(
                        width: double.infinity,
                        child: uploadButton(
                          Icons.image,
                          "Add Image",
                          pickImage,
                        ),
                      ),
                      const SizedBox(height: 14),
                      SizedBox(
                        width: double.infinity,
                        child: uploadButton(
                          Icons.video_library,
                          "Add Video",
                          pickVideo,
                        ),
                      ),
                    ] else
                      Row(
                        children: [
                          Expanded(
                            child: uploadButton(
                              Icons.image,
                              "Add Image",
                              pickImage,
                            ),
                          ),
                          const SizedBox(width: 14),
                          Expanded(
                            child: uploadButton(
                              Icons.video_library,
                              "Add Video",
                              pickVideo,
                            ),
                          ),
                        ],
                      ),
                    const SizedBox(height: 24),
                    filePreview(),
                    const SizedBox(height: 30),
                    SizedBox(
                      width: double.infinity,
                      height: 56,
                      child: ElevatedButton(
                        style: ElevatedButton.styleFrom(
                          backgroundColor: const Color(0xFF5548F5),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(16),
                          ),
                        ),
                        onPressed: isPosting ? null : submitPost,
                        child: isPosting
                            ? Row(
                                mainAxisAlignment: MainAxisAlignment.center,
                                children: [
                                  const SizedBox(
                                    width: 20,
                                    height: 20,
                                    child: CircularProgressIndicator(
                                      strokeWidth: 2,
                                      color: Colors.white,
                                    ),
                                  ),
                                  const SizedBox(width: 12),
                                  Text(
                                    isUploadingFile
                                        ? "Uploading file..."
                                        : "Checking...",
                                    style: const TextStyle(
                                      color: Colors.white,
                                      fontSize: 17,
                                      fontWeight: FontWeight.bold,
                                    ),
                                  ),
                                ],
                              )
                            : const Text(
                                "Post",
                                style: TextStyle(
                                  color: Colors.white,
                                  fontSize: 17,
                                  fontWeight: FontWeight.bold,
                                ),
                              ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
