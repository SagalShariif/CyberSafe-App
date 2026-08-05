import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../models/app_user.dart';
import '../services/chat_service.dart';
import '../services/friend_request_service.dart';
import '../services/post_service.dart';
import '../services/user_service.dart';
import '../utils/media_helpers.dart';
import '../utils/post_navigation.dart';
import 'public_safety_badge.dart';

/// Bottom sheet: share a feed post to accepted friends, with optional copy link.
class SharePostSheet extends StatefulWidget {
  final String postId;
  final Map<String, dynamic> post;

  const SharePostSheet({
    super.key,
    required this.postId,
    required this.post,
  });

  static Future<void> show(
    BuildContext context, {
    required String postId,
    required Map<String, dynamic> post,
  }) {
    return showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Theme.of(context).colorScheme.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (_) => SharePostSheet(postId: postId, post: post),
    );
  }

  @override
  State<SharePostSheet> createState() => _SharePostSheetState();
}

class _SharePostSheetState extends State<SharePostSheet> {
  final TextEditingController _searchController = TextEditingController();
  final Set<String> _sendingIds = <String>{};

  late final Stream<QuerySnapshot<Map<String, dynamic>>> _friendshipsStream;
  late final Future<String> _currentUserNameFuture;

  List<String> _friendIds = const [];
  Map<String, AppUser> _friendsById = const {};
  bool _loadingProfiles = false;
  String? _loadError;
  String _searchQuery = '';

  @override
  void initState() {
    super.initState();
    final uid = FirebaseAuth.instance.currentUser?.uid ?? '';
    _friendshipsStream = FriendRequestService.friendshipsStream(uid);
    _currentUserNameFuture = uid.isEmpty
        ? Future.value('User')
        : UserService.getDisplayName(uid);
    _searchController.addListener(() {
      setState(() => _searchQuery = _searchController.text.trim().toLowerCase());
    });
  }

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  String _otherUserId(Map<String, dynamic> data, String currentUserId) {
    final userIds = data['userIds'];
    if (userIds is List) {
      for (final id in userIds) {
        final value = id?.toString() ?? '';
        if (value.isNotEmpty && value != currentUserId) return value;
      }
    }
    return '';
  }

  Future<void> _loadFriendProfiles(List<String> friendIds) async {
    if (_loadingProfiles) return;
    setState(() {
      _loadingProfiles = true;
      _loadError = null;
    });

    try {
      final users = await Future.wait(
        friendIds.map((id) => UserService.getUser(id)),
      );
      if (!mounted) return;

      final map = <String, AppUser>{};
      for (var i = 0; i < friendIds.length; i++) {
        final user = users[i];
        if (user != null) {
          map[friendIds[i]] = user;
        }
      }

      setState(() {
        _friendsById = map;
        _loadingProfiles = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _loadingProfiles = false;
        _loadError = 'Could not load friends';
      });
    }
  }

  List<MapEntry<String, AppUser>> get _filteredFriends {
    final entries = _friendsById.entries.toList()
      ..sort(
        (a, b) => a.value.displayName.toLowerCase().compareTo(
          b.value.displayName.toLowerCase(),
        ),
      );

    if (_searchQuery.isEmpty) return entries;

    return entries.where((entry) {
      final user = entry.value;
      final haystack = [
        user.fullName,
        user.username,
        user.email,
        user.displayName,
      ].join(' ').toLowerCase();
      return haystack.contains(_searchQuery);
    }).toList();
  }

  Future<void> _copyLink() async {
    try {
      final url = buildPostShareUrl(widget.postId);
      await Clipboard.setData(ClipboardData(text: url));
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Could not copy post link')),
      );
      return;
    }

    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('Post link copied')),
    );
  }

  Future<void> _sendToFriend(AppUser friend) async {
    final currentUser = FirebaseAuth.instance.currentUser;
    if (currentUser == null || _sendingIds.contains(friend.uid)) return;

    setState(() => _sendingIds.add(friend.uid));

    try {
      final currentUserName = await _currentUserNameFuture;
      final conversationId = await ChatService.getOrCreateConversation(
        currentUserId: currentUser.uid,
        otherUserId: friend.uid,
        currentUserName: currentUserName,
        otherUserName: friend.displayName,
      );

      final post = widget.post;
      final textPreview = (post['text'] ?? '').toString().trim();
      final mediaType = postMediaType(post);
      final mediaUrl = postImageUrl(post) ??
          postVideoUrl(post) ??
          post['fileUrl']?.toString();
      final authorId = PostService.authorIdFromPost(post);
      var authorName = (post['userName'] ?? '').toString().trim();
      if (authorName.isEmpty && authorId != null && authorId.isNotEmpty) {
        authorName = await UserService.getDisplayName(authorId);
      }

      await ChatService.sendSharedPostMessage(
        conversationDocId: conversationId,
        senderId: currentUser.uid,
        receiverId: friend.uid,
        postId: widget.postId,
        sharedBy: currentUser.uid,
        textPreview: textPreview.isNotEmpty ? textPreview : null,
        mediaUrl: mediaUrl,
        mediaType: mediaType,
        authorId: authorId,
        authorName: authorName.isNotEmpty ? authorName : null,
      );

      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Post sent to ${friend.displayName}')),
      );
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Could not send post')),
      );
    } finally {
      if (mounted) {
        setState(() => _sendingIds.remove(friend.uid));
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final currentUser = FirebaseAuth.instance.currentUser;
    final bottomInset = MediaQuery.viewInsetsOf(context).bottom;
    final height = MediaQuery.sizeOf(context).height * 0.72;

    if (currentUser == null) {
      return const SizedBox(
        height: 200,
        child: Center(child: Text('Sign in to share')),
      );
    }

    return Padding(
      padding: EdgeInsets.only(bottom: bottomInset),
      child: SizedBox(
        height: height,
        child: Column(
          children: [
            const SizedBox(height: 10),
            Container(
              width: 40,
              height: 4,
              decoration: BoxDecoration(
                color: colorScheme.outlineVariant,
                borderRadius: BorderRadius.circular(999),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 14, 8, 8),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      'Share to friends',
                      style: TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.w700,
                        color: colorScheme.onSurface,
                      ),
                    ),
                  ),
                  TextButton.icon(
                    onPressed: _copyLink,
                    icon: const Icon(Icons.link, size: 18),
                    label: const Text('Copy link'),
                  ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: TextField(
                controller: _searchController,
                decoration: InputDecoration(
                  hintText: 'Search friends',
                  prefixIcon: const Icon(Icons.search),
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                  isDense: true,
                ),
              ),
            ),
            const SizedBox(height: 8),
            Expanded(
              child: StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
                stream: _friendshipsStream,
                builder: (context, snapshot) {
                  if (snapshot.hasError) {
                    return Center(
                      child: Text(
                        'Could not load friends',
                        style: TextStyle(color: colorScheme.error),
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

                  final ids = <String>[];
                  for (final doc in snapshot.data?.docs ?? const []) {
                    final otherId = _otherUserId(doc.data(), currentUser.uid);
                    if (otherId.isNotEmpty) ids.add(otherId);
                  }
                  ids.sort();

                  final idsChanged = ids.join(',') != _friendIds.join(',');
                  if (idsChanged) {
                    WidgetsBinding.instance.addPostFrameCallback((_) {
                      if (!mounted) return;
                      setState(() {
                        _friendIds = ids;
                        if (ids.isEmpty) {
                          _friendsById = const {};
                          _loadingProfiles = false;
                        }
                      });
                      if (ids.isNotEmpty) {
                        _loadFriendProfiles(ids);
                      }
                    });
                  }

                  if (ids.isEmpty) {
                    return Center(
                      child: Text(
                        'No friends available',
                        style: TextStyle(
                          color: colorScheme.onSurfaceVariant,
                          fontSize: 15,
                        ),
                      ),
                    );
                  }

                  if ((_loadingProfiles || idsChanged) && _friendsById.isEmpty) {
                    return const Center(
                      child: CircularProgressIndicator(
                        color: Color(0xFF5548F5),
                        strokeWidth: 2,
                      ),
                    );
                  }

                  if (_loadError != null && _friendsById.isEmpty) {
                    return Center(
                      child: Text(
                        _loadError!,
                        style: TextStyle(color: colorScheme.error),
                      ),
                    );
                  }

                  final friends = _filteredFriends;
                  if (friends.isEmpty) {
                    return Center(
                      child: Text(
                        _searchQuery.isEmpty
                            ? 'No friends available'
                            : 'No friends match your search',
                        style: TextStyle(
                          color: colorScheme.onSurfaceVariant,
                          fontSize: 15,
                        ),
                      ),
                    );
                  }

                  return ListView.separated(
                    padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
                    itemCount: friends.length,
                    separatorBuilder: (_, __) => const SizedBox(height: 8),
                    itemBuilder: (context, index) {
                      final entry = friends[index];
                      final friend = entry.value;
                      final sending = _sendingIds.contains(friend.uid);
                      final subtitle = friend.username.isNotEmpty
                          ? '@${friend.username}'
                          : friend.email;
                      final avatar = profileImageProvider(
                        profileImageUrl: friend.profileImageUrl,
                        profileImageBase64: friend.profileImageBase64,
                      );

                      return Container(
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(
                            color: const Color(0xFF5548F5).withValues(
                              alpha: 0.18,
                            ),
                          ),
                        ),
                        child: ListTile(
                          contentPadding: const EdgeInsets.symmetric(
                            horizontal: 12,
                            vertical: 4,
                          ),
                          leading: CircleAvatar(
                            radius: 22,
                            backgroundColor: const Color(0xFF5548F5),
                            backgroundImage: avatar,
                            child: avatar == null
                                ? Text(
                                    friend.displayName.isNotEmpty
                                        ? friend.displayName[0].toUpperCase()
                                        : '?',
                                    style: const TextStyle(color: Colors.white),
                                  )
                                : null,
                          ),
                          title: Row(
                            children: [
                              Expanded(
                                child: Text(
                                  friend.displayName,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                              ),
                              PublicSafetyBadge.fromUserId(friend.uid),
                            ],
                          ),
                          subtitle: subtitle.isNotEmpty
                              ? Text(
                                  subtitle,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                )
                              : null,
                          trailing: FilledButton(
                            onPressed: sending
                                ? null
                                : () => _sendToFriend(friend),
                            style: FilledButton.styleFrom(
                              backgroundColor: const Color(0xFF5548F5),
                              minimumSize: const Size(72, 36),
                            ),
                            child: sending
                                ? const SizedBox(
                                    width: 16,
                                    height: 16,
                                    child: CircularProgressIndicator(
                                      strokeWidth: 2,
                                      color: Colors.white,
                                    ),
                                  )
                                : const Text('Send'),
                          ),
                        ),
                      );
                    },
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }
}
