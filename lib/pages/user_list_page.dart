import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';

import '../services/follow_service.dart';
import '../services/user_service.dart';
import '../utils/firestore_debug.dart';
import '../utils/media_helpers.dart';
import 'profile_page.dart';

class UserListPage extends StatelessWidget {
  final String title;
  final Stream<QuerySnapshot<Map<String, dynamic>>> stream;
  final String emptyMessage;
  final String Function(Map<String, dynamic> docData)? userIdExtractor;
  final bool embedded;
  final String? errorLabel;

  const UserListPage({
    super.key,
    required this.title,
    required this.stream,
    this.emptyMessage = "No users found",
    this.userIdExtractor,
    this.embedded = false,
    this.errorLabel,
  });

  @override
  Widget build(BuildContext context) {
    final body = UserListBody(
      stream: stream,
      emptyMessage: emptyMessage,
      userIdExtractor: userIdExtractor,
      errorLabel: errorLabel,
    );

    if (embedded) return body;

    return Scaffold(
      appBar: AppBar(
        title: Text(title),
        backgroundColor: const Color(0xFF0F172A),
        foregroundColor: Colors.white,
      ),
      body: body,
    );
  }
}

class UserListBody extends StatelessWidget {
  final Stream<QuerySnapshot<Map<String, dynamic>>> stream;
  final String emptyMessage;
  final String Function(Map<String, dynamic> docData)? userIdExtractor;
  final String? errorLabel;

  const UserListBody({
    super.key,
    required this.stream,
    this.emptyMessage = "No users found",
    this.userIdExtractor,
    this.errorLabel,
  });

  String _extractUserId(String docId, Map<String, dynamic> data) {
    if (userIdExtractor != null) return userIdExtractor!(data);
    return data["userId"]?.toString() ?? docId;
  }

  @override
  Widget build(BuildContext context) {
    final currentUserId = FirebaseAuth.instance.currentUser?.uid;

    return StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
        stream: stream,
        builder: (context, snapshot) {
          if (snapshot.hasError) {
            debugLogStreamError(
              errorLabel ?? 'User list',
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
            return const Center(child: CircularProgressIndicator(color: Color(0xFF5548F5)));
          }

          if (!snapshot.hasData || snapshot.data!.docs.isEmpty) {
            return Center(
              child: Text(
                emptyMessage,
                style: const TextStyle(color: Color(0xFF64748B), fontSize: 16),
              ),
            );
          }

          final docs = snapshot.data!.docs;

          return ListView.separated(
            padding: const EdgeInsets.all(16),
            itemCount: docs.length,
            separatorBuilder: (_, __) => const SizedBox(height: 8),
            itemBuilder: (context, index) {
              final doc = docs[index];
              final data = doc.data();
              final userId = _extractUserId(doc.id, data);

              return StreamBuilder<DocumentSnapshot<Map<String, dynamic>>>(
                stream: UserService.userStream(userId),
                builder: (context, userSnap) {
                  final userData = userSnap.data?.data();
                  final name = userData?["fullName"] ??
                      userData?["username"] ??
                      "Unknown User";
                  final username = userData?["username"]?.toString() ?? "";
                  final profileImageUrl =
                      userData?["profileImageUrl"]?.toString() ?? "";
                  final profileImageBase64 =
                      userData?["profileImageBase64"]?.toString() ?? "";
                  final avatarImage = profileImageProvider(
                    profileImageUrl: profileImageUrl,
                    profileImageBase64: profileImageBase64,
                  );

                  return Material(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(12),
                    child: ListTile(
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12),
                      ),
                      leading: GestureDetector(
                        onTap: () {
                          Navigator.of(context).push(
                            MaterialPageRoute(
                              builder: (_) => ProfilePage(userId: userId),
                            ),
                          );
                        },
                        child: CircleAvatar(
                          backgroundColor: const Color(0xFF5548F5),
                          backgroundImage: avatarImage,
                          child: avatarImage == null
                              ? Text(
                                  name.isNotEmpty ? name[0].toUpperCase() : "?",
                                  style: const TextStyle(color: Colors.white),
                                )
                              : null,
                        ),
                      ),
                      title: GestureDetector(
                        onTap: () {
                          Navigator.of(context).push(
                            MaterialPageRoute(
                              builder: (_) => ProfilePage(userId: userId),
                            ),
                          );
                        },
                        child: Text(
                          name,
                          style: const TextStyle(fontWeight: FontWeight.w600),
                        ),
                      ),
                      subtitle: username.isNotEmpty
                          ? Text(
                              '@$username',
                              style: const TextStyle(
                                color: Color(0xFF64748B),
                                fontSize: 13,
                              ),
                            )
                          : null,
                      trailing: currentUserId != null && currentUserId != userId
                          ? _FollowButton(
                              currentUserId: currentUserId,
                              targetUserId: userId,
                              targetUserName: name,
                            )
                          : null,
                      onTap: () {
                        Navigator.of(context).push(
                          MaterialPageRoute(
                            builder: (_) => ProfilePage(userId: userId),
                          ),
                        );
                      },
                    ),
                  );
                },
              );
            },
          );
        },
    );
  }
}

class _FollowButton extends StatefulWidget {
  final String currentUserId;
  final String targetUserId;
  final String targetUserName;

  const _FollowButton({
    required this.currentUserId,
    required this.targetUserId,
    required this.targetUserName,
  });

  @override
  State<_FollowButton> createState() => _FollowButtonState();
}

class _FollowButtonState extends State<_FollowButton> {
  bool _isLoading = false;

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<bool>(
      stream: FollowService.isFollowingStream(
        widget.currentUserId,
        widget.targetUserId,
      ),
      builder: (context, followSnap) {
        final isFollowing = followSnap.data ?? false;

        return TextButton(
          onPressed: _isLoading
              ? null
              : () async {
                  setState(() => _isLoading = true);
                  try {
                    if (isFollowing) {
                      await FollowService.unfollow(
                        currentUserId: widget.currentUserId,
                        targetUserId: widget.targetUserId,
                      );
                    } else {
                      await FollowService.follow(
                        currentUserId: widget.currentUserId,
                        targetUserId: widget.targetUserId,
                        senderName: widget.targetUserName,
                      );
                    }
                  } finally {
                    if (mounted) setState(() => _isLoading = false);
                  }
                },
          style: TextButton.styleFrom(
            foregroundColor: const Color(0xFF262626),
            backgroundColor: isFollowing ? const Color(0xFFEFEFEF) : null,
            side: const BorderSide(color: Color(0xFFDBDBDB)),
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
            minimumSize: const Size(0, 32),
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
          ),
          child: _isLoading
              ? const SizedBox(
                  width: 14,
                  height: 14,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : Text(
                  isFollowing ? "Following" : "Follow",
                  style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13),
                ),
        );
      },
    );
  }
}
