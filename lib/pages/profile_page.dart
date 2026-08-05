import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:cloud_firestore/cloud_firestore.dart';

import '../models/friend_relation_status.dart';
import '../services/follow_service.dart';
import '../services/friend_request_service.dart';
import '../services/post_service.dart';
import '../services/supabase_storage_service.dart';
import '../utils/firestore_debug.dart';
import '../utils/media_helpers.dart';
import '../utils/messaging_gate.dart';
import '../utils/public_safety.dart';
import '../widgets/public_safety_badge.dart';
import '../widgets/responsive_app_shell.dart';
import '../widgets/profile_post_card.dart';
import 'user_list_page.dart';

class ProfilePage extends StatefulWidget {
  final String? userId;

  const ProfilePage({super.key, this.userId});

  @override
  State<ProfilePage> createState() => _ProfilePageState();
}

class _ProfilePageState extends State<ProfilePage> {
  bool isUploading = false;
  bool isUploadingCover = false;
  bool isFollowLoading = false;
  bool isFriendActionLoading = false;
  bool isOpeningMessage = false;
  final _storage = SupabaseStorageService.instance;

  void _showFriendSnackBar(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(message)),
    );
  }

  Future<void> _runFriendAction(Future<void> Function() action) async {
    if (isFriendActionLoading) return;
    setState(() => isFriendActionLoading = true);
    try {
      await action();
    } catch (e) {
      _showFriendSnackBar(
        e is StateError ? e.message : 'Something went wrong. Please try again.',
      );
    } finally {
      if (mounted) setState(() => isFriendActionLoading = false);
    }
  }

  Future<void> _confirmCancelFriendRequest(String otherUserId) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Cancel Request'),
        content: const Text('Cancel this friend request?'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Keep'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Cancel Request'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;

    final currentUserId = FirebaseAuth.instance.currentUser?.uid;
    if (currentUserId == null) return;

    await _runFriendAction(
      () => FriendRequestService.cancelRequest(
        currentUserId: currentUserId,
        otherUserId: otherUserId,
      ),
    );
  }

  Future<void> pickProfileImage() async {
    final user = FirebaseAuth.instance.currentUser;
    if (user == null) return;

    final picker = ImagePicker();
    final XFile? image = await picker.pickImage(
      source: ImageSource.gallery,
      imageQuality: 85,
    );

    if (image == null) return;

    try {
      setState(() => isUploading = true);

      final userDoc = await FirebaseFirestore.instance
          .collection("users")
          .doc(user.uid)
          .get();
      final oldUrl = userDoc.data()?["profileImageUrl"]?.toString();

      final bytes = await image.readAsBytes();
      final newUrl = await _storage.uploadProfileImage(
        bytes: bytes,
        fileName: image.name,
        firebaseUserId: user.uid,
      );

      await FirebaseFirestore.instance.collection("users").doc(user.uid).update(
        {"profileImageUrl": newUrl},
      );

      await _storage.deleteByPublicUrl(oldUrl);

      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text("Profile picture updated")));
    } on StorageUploadException catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text("Upload failed: ${e.message}")));
    } finally {
      if (mounted) setState(() => isUploading = false);
    }
  }

  Future<void> pickCoverImage() async {
    final user = FirebaseAuth.instance.currentUser;
    if (user == null) return;

    final picker = ImagePicker();
    final XFile? image = await picker.pickImage(
      source: ImageSource.gallery,
      imageQuality: 85,
    );

    if (image == null) return;

    try {
      setState(() => isUploadingCover = true);

      final userDoc = await FirebaseFirestore.instance
          .collection("users")
          .doc(user.uid)
          .get();
      final oldUrl = userDoc.data()?["coverImageUrl"]?.toString();

      final bytes = await image.readAsBytes();
      final newUrl = await _storage.uploadCoverImage(
        bytes: bytes,
        fileName: image.name,
        firebaseUserId: user.uid,
      );

      await FirebaseFirestore.instance.collection("users").doc(user.uid).update(
        {"coverImageUrl": newUrl},
      );

      await _storage.deleteByPublicUrl(oldUrl);

      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text("Cover photo updated")));
    } on StorageUploadException catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text("Upload failed: ${e.message}")));
    } finally {
      if (mounted) setState(() => isUploadingCover = false);
    }
  }

  void editProfile(String currentName, String currentBio) {
    final user = FirebaseAuth.instance.currentUser;
    final nameController = TextEditingController(text: currentName);
    final bioController = TextEditingController(text: currentBio);

    showDialog(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text("Edit Profile"),
        content: SizedBox(
          width: 420,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                controller: nameController,
                decoration: const InputDecoration(
                  labelText: "Full name",
                  border: OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 14),
              TextField(
                controller: bioController,
                maxLines: 3,
                decoration: const InputDecoration(
                  labelText: "Bio",
                  border: OutlineInputBorder(),
                ),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text("Cancel"),
          ),
          ElevatedButton(
            onPressed: () async {
              if (user == null) return;

              await FirebaseFirestore.instance
                  .collection("users")
                  .doc(user.uid)
                  .update({
                    "fullName": nameController.text.trim(),
                    "bio": bioController.text.trim(),
                  });

              if (!mounted) return;
              Navigator.pop(context);
            },
            child: const Text("Save"),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final user = FirebaseAuth.instance.currentUser;

    if (user == null) {
      Future.microtask(() {
        Navigator.pushReplacementNamed(context, "/login");
      });

      return const Scaffold(body: Center(child: CircularProgressIndicator()));
    }

    final targetUserId = widget.userId ?? user.uid;
    final isOwnProfile = targetUserId == user.uid;
    final showSidebar = widget.userId == null;

    final profileContent = _buildProfileContent(
      targetUserId: targetUserId,
      isOwnProfile: isOwnProfile,
      currentUserId: user.uid,
      currentUserEmail: user.email ?? "",
    );

    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    if (showSidebar) {
      return ResponsiveAppShell(
        activeRoute: "/profile",
        title: "Profile",
        backgroundColor: theme.scaffoldBackgroundColor,
        child: Container(
          color: theme.scaffoldBackgroundColor,
          child: profileContent,
        ),
      );
    }

    return Scaffold(
      backgroundColor: theme.scaffoldBackgroundColor,
      appBar: AppBar(
        backgroundColor: colorScheme.surface,
        foregroundColor: colorScheme.onSurface,
        elevation: 0,
        title: const Text(
          "Profile",
          style: TextStyle(fontWeight: FontWeight.w600),
        ),
      ),
      body: profileContent,
    );
  }

  Widget _buildProfileContent({
    required String targetUserId,
    required bool isOwnProfile,
    required String currentUserId,
    required String currentUserEmail,
  }) {
    return StreamBuilder<DocumentSnapshot>(
      stream: FirebaseFirestore.instance
          .collection("users")
          .doc(targetUserId)
          .snapshots(),
      builder: (context, snapshot) {
        if (!snapshot.hasData) {
          return const Center(child: CircularProgressIndicator());
        }

        final data = snapshot.data!.data() as Map<String, dynamic>?;

        final fullName = data?["fullName"] ?? "Unknown User";
        final username = data?["username"]?.toString() ?? "";
        final email = isOwnProfile
            ? (data?["email"] ?? currentUserEmail)
            : (data?["email"]?.toString() ?? "");
        final bio = data?["bio"] ?? "Just sharing my thoughts and moments.";
        final profileImageUrl = data?["profileImageUrl"]?.toString() ?? "";
        final profileImageBase64 = data?["profileImageBase64"] ?? "";
        final coverImageUrl = data?["coverImageUrl"]?.toString() ?? "";
        final coverImageBase64 = data?["coverImageBase64"] ?? "";
        final followersCount = data?["followersCount"] ?? 0;
        final followingCount = data?["followingCount"] ?? 0;
        final theme = Theme.of(context);
        final colorScheme = theme.colorScheme;

        return SingleChildScrollView(
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 935),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _buildCoverBanner(
                    coverImageUrl: coverImageUrl,
                    coverImageBase64: coverImageBase64,
                    isOwnProfile: isOwnProfile,
                  ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(32, 0, 32, 0),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Transform.translate(
                          offset: const Offset(0, -48),
                          child: Row(
                            crossAxisAlignment: CrossAxisAlignment.end,
                            children: [
                              _buildAvatar(
                                context: context,
                                fullName: fullName,
                                profileImageUrl: profileImageUrl,
                                profileImageBase64: profileImageBase64,
                                isOwnProfile: isOwnProfile,
                              ),
                              const Spacer(),
                              if (!isOwnProfile)
                                _buildOtherUserActions(
                                  context: context,
                                  currentUserId: currentUserId,
                                  targetUserId: targetUserId,
                                  targetUserName: fullName,
                                ),
                              if (isOwnProfile)
                                OutlinedButton(
                                  onPressed: () => editProfile(fullName, bio),
                                  style: OutlinedButton.styleFrom(
                                    foregroundColor: colorScheme.onSurface,
                                    side: BorderSide(
                                      color: colorScheme.outlineVariant,
                                    ),
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 16,
                                      vertical: 8,
                                    ),
                                    minimumSize: const Size(0, 36),
                                    shape: RoundedRectangleBorder(
                                      borderRadius: BorderRadius.circular(8),
                                    ),
                                  ),
                                  child: const Text(
                                    "Edit profile",
                                    style: TextStyle(
                                      fontWeight: FontWeight.w600,
                                      fontSize: 14,
                                    ),
                                  ),
                                ),
                            ],
                          ),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          fullName,
                          style: theme.textTheme.titleLarge?.copyWith(
                            fontWeight: FontWeight.w700,
                            color: colorScheme.onSurface,
                            letterSpacing: -0.3,
                          ),
                        ),
                        if (!isOwnProfile && isPubliclyFlagged(data)) ...[
                          const SizedBox(height: 8),
                          PublicSafetyBadge.fromData(data, compact: false),
                          const SizedBox(height: 8),
                          PublicSafetyBanner(
                            userData: data,
                            useProfileWording: true,
                          ),
                        ],
                        if (isOwnProfile && email.isNotEmpty) ...[
                          const SizedBox(height: 2),
                          Text(
                            email,
                            style: theme.textTheme.bodyMedium?.copyWith(
                              color: colorScheme.onSurfaceVariant,
                            ),
                          ),
                        ],
                        if (!isOwnProfile && username.isNotEmpty) ...[
                          const SizedBox(height: 2),
                          Text(
                            '@$username',
                            style: theme.textTheme.bodyMedium?.copyWith(
                              color: colorScheme.onSurfaceVariant,
                            ),
                          ),
                        ] else if (!isOwnProfile && email.isNotEmpty) ...[
                          const SizedBox(height: 2),
                          Text(
                            email,
                            style: theme.textTheme.bodyMedium?.copyWith(
                              color: colorScheme.onSurfaceVariant,
                            ),
                          ),
                        ],
                        const SizedBox(height: 14),
                        Text(
                          bio,
                          style: theme.textTheme.bodyMedium?.copyWith(
                            color: colorScheme.onSurface,
                            height: 1.45,
                          ),
                        ),
                        const SizedBox(height: 18),
                        StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
                          stream: PostService.userPostsStream(targetUserId),
                          builder: (context, postSnapshot) {
                            if (postSnapshot.hasError) {
                              debugLogStreamError(
                                'Profile posts',
                                postSnapshot.error!,
                                postSnapshot.stackTrace,
                              );
                              return const SizedBox.shrink();
                            }
                            final postCount =
                                postSnapshot.data?.docs.length ?? 0;

                            return Row(
                              crossAxisAlignment: CrossAxisAlignment.center,
                              children: [
                                Expanded(
                                  child: SingleChildScrollView(
                                    scrollDirection: Axis.horizontal,
                                    child: Row(
                                      children: [
                                        _inlineStat(
                                          context,
                                          postCount.toString(),
                                          "posts",
                                        ),
                                        const SizedBox(width: 20),
                                        _inlineStat(
                                          context,
                                          followersCount.toString(),
                                          "followers",
                                          onTap: () {
                                            Navigator.of(context).push(
                                              MaterialPageRoute(
                                                builder: (_) => UserListPage(
                                                  title: "Followers",
                                                  stream: FollowService
                                                      .followersStream(
                                                    targetUserId,
                                                  ),
                                                  emptyMessage:
                                                      "No followers yet",
                                                  errorLabel: 'Followers',
                                                ),
                                              ),
                                            );
                                          },
                                        ),
                                        const SizedBox(width: 20),
                                        _inlineStat(
                                          context,
                                          followingCount.toString(),
                                          "following",
                                          onTap: () {
                                            Navigator.of(context).push(
                                              MaterialPageRoute(
                                                builder: (_) => UserListPage(
                                                  title: "Following",
                                                  stream: FollowService
                                                      .followingStream(
                                                    targetUserId,
                                                  ),
                                                  emptyMessage:
                                                      "Not following anyone yet",
                                                  errorLabel: 'Following',
                                                ),
                                              ),
                                            );
                                          },
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                                if (!isOwnProfile) ...[
                                  const SizedBox(width: 8),
                                  _buildFriendRelationActions(
                                    context: context,
                                    currentUserId: currentUserId,
                                    targetUserId: targetUserId,
                                    targetUserData: data,
                                  ),
                                ],
                              ],
                            );
                          },
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 24),
                  Divider(height: 1, thickness: 1, color: theme.dividerColor),
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 12),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 4,
                            vertical: 8,
                          ),
                          decoration: BoxDecoration(
                            border: Border(
                              bottom: BorderSide(
                                color: colorScheme.onSurface,
                                width: 1.5,
                              ),
                            ),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(
                                Icons.grid_on_rounded,
                                size: 14,
                                color: colorScheme.onSurface,
                              ),
                              const SizedBox(width: 6),
                              Text(
                                "POSTS",
                                style: theme.textTheme.labelSmall?.copyWith(
                                  fontWeight: FontWeight.w700,
                                  color: colorScheme.onSurface,
                                  letterSpacing: 1,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                  StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
                    stream: PostService.userPostsStream(targetUserId),
                    builder: (context, postSnapshot) {
                      if (postSnapshot.hasError) {
                        debugLogStreamError(
                          'Profile posts',
                          postSnapshot.error!,
                          postSnapshot.stackTrace,
                        );
                        return Padding(
                          padding: const EdgeInsets.all(48),
                          child: Center(
                            child: Text(
                              'Unable to load posts. Please try again.',
                              style: TextStyle(
                                color: colorScheme.onSurfaceVariant,
                              ),
                              textAlign: TextAlign.center,
                            ),
                          ),
                        );
                      }

                      if (postSnapshot.connectionState ==
                              ConnectionState.waiting &&
                          !postSnapshot.hasData) {
                        return Padding(
                          padding: const EdgeInsets.all(48),
                          child: Center(
                            child: CircularProgressIndicator(
                              color: colorScheme.primary,
                              strokeWidth: 2,
                            ),
                          ),
                        );
                      }

                      if (!postSnapshot.hasData ||
                          postSnapshot.data!.docs.isEmpty) {
                        return Padding(
                          padding: const EdgeInsets.symmetric(vertical: 64),
                          child: Column(
                            children: [
                              Container(
                                width: 62,
                                height: 62,
                                decoration: BoxDecoration(
                                  shape: BoxShape.circle,
                                  border: Border.all(
                                    color: colorScheme.onSurface,
                                    width: 2,
                                  ),
                                ),
                                child: Icon(
                                  Icons.camera_alt_outlined,
                                  size: 28,
                                  color: colorScheme.onSurface,
                                ),
                              ),
                              const SizedBox(height: 16),
                              Text(
                                isOwnProfile ? "Share Photos" : "No posts yet",
                                style: theme.textTheme.titleLarge?.copyWith(
                                  fontWeight: FontWeight.w700,
                                  color: colorScheme.onSurface,
                                ),
                              ),
                              const SizedBox(height: 8),
                              Text(
                                isOwnProfile
                                    ? "When you share photos, they will appear on your profile."
                                    : "This user hasn't shared any posts yet.",
                                textAlign: TextAlign.center,
                                style: theme.textTheme.bodyMedium?.copyWith(
                                  color: colorScheme.onSurfaceVariant,
                                ),
                              ),
                            ],
                          ),
                        );
                      }

                      final posts = postSnapshot.data!.docs;

                      return GridView.builder(
                        shrinkWrap: true,
                        physics: const NeverScrollableScrollPhysics(),
                        padding: const EdgeInsets.only(bottom: 32),
                        itemCount: posts.length,
                        gridDelegate:
                            const SliverGridDelegateWithFixedCrossAxisCount(
                              crossAxisCount: 3,
                              crossAxisSpacing: 3,
                              mainAxisSpacing: 3,
                              childAspectRatio: 1,
                            ),
                        itemBuilder: (context, index) {
                          final post = posts[index].data();

                          return ProfilePostCard(
                            postId: posts[index].id,
                            post: post,
                          );
                        },
                      );
                    },
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _buildCoverBanner({
    required String coverImageUrl,
    required String coverImageBase64,
    required bool isOwnProfile,
  }) {
    final coverChild = coverImageChild(
      coverImageUrl: coverImageUrl,
      coverImageBase64: coverImageBase64,
    );
    final hasCover = hasCoverImage(
      coverImageUrl: coverImageUrl,
      coverImageBase64: coverImageBase64,
    );

    return SizedBox(
      height: 200,
      child: Stack(
        fit: StackFit.expand,
        children: [
          if (coverChild != null)
            coverChild
          else
            Container(
              decoration: const BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                  colors: [
                    Color(0xFF667EEA),
                    Color(0xFF764BA2),
                    Color(0xFF5548F5),
                  ],
                ),
              ),
              child: CustomPaint(painter: _CoverPatternPainter()),
            ),
          Container(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [
                  Colors.black.withOpacity(0.05),
                  Colors.black.withOpacity(hasCover ? 0.25 : 0.12),
                ],
              ),
            ),
          ),
          if (isOwnProfile)
            Positioned(
              bottom: 12,
              right: 12,
              child: Material(
                color: Colors.black.withOpacity(0.45),
                borderRadius: BorderRadius.circular(8),
                child: InkWell(
                  onTap: isUploadingCover ? null : pickCoverImage,
                  borderRadius: BorderRadius.circular(8),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 8,
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (isUploadingCover)
                          const SizedBox(
                            width: 16,
                            height: 16,
                            child: CircularProgressIndicator(
                              color: Colors.white,
                              strokeWidth: 2,
                            ),
                          )
                        else
                          const Icon(
                            Icons.photo_camera_outlined,
                            color: Colors.white,
                            size: 16,
                          ),
                        const SizedBox(width: 6),
                        Text(
                          hasCover ? "Change cover" : "Add cover photo",
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 13,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildAvatar({
    required BuildContext context,
    required String fullName,
    required String profileImageUrl,
    required String profileImageBase64,
    required bool isOwnProfile,
  }) {
    final colorScheme = Theme.of(context).colorScheme;
    final avatarImage = profileImageProvider(
      profileImageUrl: profileImageUrl,
      profileImageBase64: profileImageBase64,
    );

    return Stack(
      alignment: Alignment.bottomRight,
      children: [
        Container(
          padding: const EdgeInsets.all(4),
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: colorScheme.surface,
            boxShadow: [
              BoxShadow(
                color: colorScheme.shadow.withValues(alpha: 0.12),
                blurRadius: 12,
                offset: const Offset(0, 4),
              ),
            ],
          ),
          child: CircleAvatar(
            radius: 46,
            backgroundColor: const Color(0xFF5548F5),
            backgroundImage: avatarImage,
            child: avatarImage == null
                ? Text(
                    fullName.isNotEmpty ? fullName[0].toUpperCase() : "?",
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 32,
                      fontWeight: FontWeight.w600,
                    ),
                  )
                : null,
          ),
        ),
        if (isOwnProfile)
          GestureDetector(
            onTap: isUploading ? null : pickProfileImage,
            child: Container(
              width: 32,
              height: 32,
              decoration: BoxDecoration(
                color: colorScheme.primary,
                shape: BoxShape.circle,
                border: Border.all(color: colorScheme.surface, width: 2),
              ),
              child: isUploading
                  ? const Padding(
                      padding: EdgeInsets.all(7),
                      child: CircularProgressIndicator(
                        color: Colors.white,
                        strokeWidth: 2,
                      ),
                    )
                  : const Icon(Icons.camera_alt, color: Colors.white, size: 15),
            ),
          ),
      ],
    );
  }

  ButtonStyle _profileActionButtonStyle(
    ColorScheme colorScheme, {
    bool filled = false,
  }) {
    return OutlinedButton.styleFrom(
      foregroundColor: colorScheme.onSurface,
      backgroundColor: filled ? colorScheme.surfaceContainerHighest : null,
      side: BorderSide(color: colorScheme.outlineVariant),
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      minimumSize: const Size(0, 36),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
    );
  }

  Widget _buildFriendRelationActions({
    required BuildContext context,
    required String currentUserId,
    required String targetUserId,
    Map<String, dynamic>? targetUserData,
  }) {
    final colorScheme = Theme.of(context).colorScheme;

    return StreamBuilder<FriendRelationStatus>(
      stream: FriendRequestService.relationStream(currentUserId, targetUserId),
      builder: (context, relationSnap) {
        if (!relationSnap.hasData) {
          return const SizedBox(
            width: 22,
            height: 22,
            child: CircularProgressIndicator(strokeWidth: 2),
          );
        }

        final status = relationSnap.data!;
        final loading = isFriendActionLoading;

        if (status == FriendRelationStatus.blocked) {
          return const SizedBox.shrink();
        }

        if (status == FriendRelationStatus.incomingPending) {
          if (loading) {
            return const SizedBox(
              width: 22,
              height: 22,
              child: CircularProgressIndicator(strokeWidth: 2),
            );
          }
          return Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextButton(
                onPressed: () => _runFriendAction(
                  () => FriendRequestService.acceptRequest(
                    currentUserId: currentUserId,
                    otherUserId: targetUserId,
                  ),
                ),
                style: TextButton.styleFrom(
                  foregroundColor: const Color(0xFF5548F5),
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                  minimumSize: const Size(0, 32),
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ),
                child: const Text(
                  'Accept',
                  style: TextStyle(fontWeight: FontWeight.w700, fontSize: 13),
                ),
              ),
              TextButton(
                onPressed: () => _runFriendAction(
                  () => FriendRequestService.declineRequest(
                    currentUserId: currentUserId,
                    otherUserId: targetUserId,
                  ),
                ),
                style: TextButton.styleFrom(
                  foregroundColor: colorScheme.onSurfaceVariant,
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                  minimumSize: const Size(0, 32),
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ),
                child: const Text(
                  'Decline',
                  style: TextStyle(fontWeight: FontWeight.w600, fontSize: 13),
                ),
              ),
            ],
          );
        }

        if (status == FriendRelationStatus.friends) {
          return IconButton(
            tooltip: 'Friends',
            onPressed: null,
            visualDensity: VisualDensity.compact,
            icon: Icon(
              Icons.people,
              color: colorScheme.primary,
              size: 22,
            ),
            padding: EdgeInsets.zero,
            constraints: const BoxConstraints(minWidth: 32, minHeight: 32),
          );
        }

        if (status == FriendRelationStatus.outgoingPending) {
          return IconButton(
            tooltip: 'Request Sent',
            onPressed: loading
                ? null
                : () => _confirmCancelFriendRequest(targetUserId),
            visualDensity: VisualDensity.compact,
            icon: loading
                ? const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : Icon(
                    Icons.schedule,
                    color: colorScheme.primary,
                    size: 22,
                  ),
            padding: EdgeInsets.zero,
            constraints: const BoxConstraints(minWidth: 32, minHeight: 32),
          );
        }

        return IconButton(
          tooltip: 'Add Friend',
          onPressed: loading
              ? null
              : () => _runFriendAction(() async {
                    final ok = await confirmSendFriendRequestIfFlagged(
                      context: context,
                      userData: targetUserData,
                    );
                    if (!ok) return;
                    await FriendRequestService.sendRequest(
                      senderId: currentUserId,
                      receiverId: targetUserId,
                    );
                  }),
          visualDensity: VisualDensity.compact,
          icon: loading
              ? const SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : Icon(
                  Icons.person_add,
                  color: colorScheme.primary,
                  size: 22,
                ),
          padding: EdgeInsets.zero,
          constraints: const BoxConstraints(minWidth: 32, minHeight: 32),
        );
      },
    );
  }

  Widget _buildOtherUserActions({
    required BuildContext context,
    required String currentUserId,
    required String targetUserId,
    required String targetUserName,
  }) {
    final colorScheme = Theme.of(context).colorScheme;

    return StreamBuilder<bool>(
      stream: FollowService.isFollowingStream(currentUserId, targetUserId),
      builder: (context, followSnap) {
        final isFollowing = followSnap.data ?? false;

        return Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            OutlinedButton(
              onPressed: isFollowLoading
                  ? null
                  : () async {
                      setState(() => isFollowLoading = true);
                      try {
                        final userDoc = await FirebaseFirestore.instance
                            .collection("users")
                            .doc(currentUserId)
                            .get();
                        final senderName =
                            userDoc.data()?["fullName"] ?? "User";

                        if (isFollowing) {
                          await FollowService.unfollow(
                            currentUserId: currentUserId,
                            targetUserId: targetUserId,
                          );
                        } else {
                          await FollowService.follow(
                            currentUserId: currentUserId,
                            targetUserId: targetUserId,
                            senderName: senderName,
                          );
                        }
                      } finally {
                        if (mounted) {
                          setState(() => isFollowLoading = false);
                        }
                      }
                    },
              style: _profileActionButtonStyle(
                colorScheme,
                filled: isFollowing,
              ),
              child: Text(
                isFollowing ? "Following" : "Follow",
                style: const TextStyle(
                  fontWeight: FontWeight.w600,
                  fontSize: 14,
                ),
              ),
            ),
            const SizedBox(width: 8),
            OutlinedButton(
              onPressed: isOpeningMessage
                  ? null
                  : () async {
                      setState(() => isOpeningMessage = true);
                      try {
                        await MessagingGate.openPrivateMessage(
                          context: context,
                          otherUserId: targetUserId,
                          otherUserName: targetUserName,
                        );
                      } finally {
                        if (mounted) {
                          setState(() => isOpeningMessage = false);
                        }
                      }
                    },
              style: _profileActionButtonStyle(colorScheme),
              child: isOpeningMessage
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Text(
                      "Message",
                      style: TextStyle(
                        fontWeight: FontWeight.w600,
                        fontSize: 14,
                      ),
                    ),
            ),
          ],
        );
      },
    );
  }

  Widget _inlineStat(
    BuildContext context,
    String count,
    String label, {
    VoidCallback? onTap,
  }) {
    final colorScheme = Theme.of(context).colorScheme;
    final child = RichText(
      text: TextSpan(
        style: TextStyle(fontSize: 16, color: colorScheme.onSurface),
        children: [
          TextSpan(
            text: count,
            style: const TextStyle(fontWeight: FontWeight.w700),
          ),
          TextSpan(
            text: " $label",
            style: TextStyle(
              fontWeight: FontWeight.w400,
              color: colorScheme.onSurfaceVariant,
            ),
          ),
        ],
      ),
    );

    if (onTap == null) return child;

    return GestureDetector(onTap: onTap, child: child);
  }
}

class _CoverPatternPainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = Colors.white.withOpacity(0.08)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.5;

    for (var i = -2; i < 8; i++) {
      canvas.drawCircle(
        Offset(size.width * 0.75, size.height * 0.3),
        40.0 + (i * 28),
        paint,
      );
    }
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}
