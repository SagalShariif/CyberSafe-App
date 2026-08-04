import 'package:flutter/material.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:cloud_firestore/cloud_firestore.dart';

import '../services/admin_service.dart';
import '../widgets/responsive_app_shell.dart';
import '../widgets/post_card.dart';

class AdminPage extends StatefulWidget {
  const AdminPage({super.key});

  @override
  State<AdminPage> createState() => _AdminPageState();
}

class _AdminPageState extends State<AdminPage> {
  Map<String, int>? _stats;
  bool _loadingStats = true;

  /// Local-only reveal state (no Firestore write).
  final Set<String> _revealedIds = <String>{};
  final Set<String> _deletingIds = <String>{};
  final Set<String> _dismissingIds = <String>{};
  /// Locally removed cards after successful delete (keeps scroll position).
  final Set<String> _removedIds = <String>{};

  @override
  void initState() {
    super.initState();
    _loadStats(initial: true);
  }

  Future<void> _loadStats({bool initial = false}) async {
    if (initial && mounted) {
      setState(() => _loadingStats = true);
    }
    try {
      final stats = await AdminService.getStats();
      if (!mounted) return;
      setState(() {
        _stats = stats;
        _loadingStats = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() => _loadingStats = false);
    }
  }

  void _showMessage(String message, {bool isError = false}) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(message),
        backgroundColor: isError ? Colors.red.shade700 : null,
      ),
    );
  }

  Future<void> _deleteFlagged({
    required String blockedCommentId,
    String? commentId,
    String? originalCommentId,
    String? postId,
    String? userId,
    String? text,
  }) async {
    if (_deletingIds.contains(blockedCommentId) ||
        _removedIds.contains(blockedCommentId)) {
      return;
    }

    setState(() => _deletingIds.add(blockedCommentId));
    try {
      await AdminService.deleteFlaggedComment(
        blockedCommentId: blockedCommentId,
        commentId: commentId,
        originalCommentId: originalCommentId,
        postId: postId,
        userId: userId,
        text: text,
      );
      if (!mounted) return;
      setState(() {
        _removedIds.add(blockedCommentId);
        _revealedIds.remove(blockedCommentId);
        _deletingIds.remove(blockedCommentId);
      });
      _showMessage('Flagged comment deleted');
    } catch (e) {
      debugPrint('AdminPage Delete failed for blocked_comments/$blockedCommentId → $e');
      _showMessage('Failed to delete: $e', isError: true);
      if (mounted) {
        setState(() => _deletingIds.remove(blockedCommentId));
      }
    }
  }

  Future<void> _dismissFlagged(String blockedCommentId) async {
    if (_dismissingIds.contains(blockedCommentId) ||
        _deletingIds.contains(blockedCommentId)) {
      return;
    }

    setState(() => _dismissingIds.add(blockedCommentId));
    try {
      await AdminService.dismissReport(blockedCommentId);
      _revealedIds.remove(blockedCommentId);
    } catch (e) {
      _showMessage('Failed to dismiss: $e', isError: true);
    } finally {
      if (mounted) {
        setState(() => _dismissingIds.remove(blockedCommentId));
      }
    }
  }

  void _openPost(String postId) {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (ctx) => FutureBuilder<DocumentSnapshot>(
        future: FirebaseFirestore.instance.collection("posts").doc(postId).get(),
        builder: (ctx, postSnap) {
          if (!postSnap.hasData) {
            return const SizedBox(
              height: 200,
              child: Center(child: CircularProgressIndicator()),
            );
          }
          final postData = postSnap.data!.data() as Map<String, dynamic>?;
          if (postData == null) {
            return const SizedBox(
              height: 200,
              child: Center(child: Text("Post not found")),
            );
          }
          return Padding(
            padding: const EdgeInsets.all(16),
            child: PostCard(postId: postId, post: postData),
          );
        },
      ),
    );
  }

  String _formatTime(dynamic timestamp) {
    if (timestamp == null) return "Unknown";
    if (timestamp is! Timestamp) return "Unknown";
    final date = timestamp.toDate();
    return "${date.day}/${date.month}/${date.year} ${date.hour}:${date.minute.toString().padLeft(2, '0')}";
  }

  @override
  Widget build(BuildContext context) {
    final user = FirebaseAuth.instance.currentUser;
    if (user == null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!context.mounted) return;
        Navigator.pushReplacementNamed(context, "/login");
      });
      return const Scaffold(body: Center(child: CircularProgressIndicator()));
    }

    return StreamBuilder<bool>(
      stream: AdminService.isAdminStream(user.uid),
      builder: (context, adminSnap) {
        if (!adminSnap.hasData) {
          return const Scaffold(
            body: Center(child: CircularProgressIndicator()),
          );
        }

        if (adminSnap.data != true) {
          return ResponsiveAppShell(
            activeRoute: "/admin",
            title: "Admin",
            child: const Center(
              child: Text(
                "Access denied. Admin privileges required.",
                style: TextStyle(color: Color(0xFF64748B), fontSize: 16),
              ),
            ),
          );
        }

        return ResponsiveAppShell(
          activeRoute: "/admin",
          title: "Admin Dashboard",
          backgroundColor: const Color(0xFFFAFAFA),
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  "Cyberbullying Moderation",
                  style: TextStyle(
                    fontSize: 24,
                    fontWeight: FontWeight.w700,
                    color: Color(0xFF0F172A),
                  ),
                ),
                const SizedBox(height: 20),
                if (_loadingStats && _stats == null)
                  const Center(child: CircularProgressIndicator())
                else
                  Wrap(
                    spacing: 16,
                    runSpacing: 16,
                    children: [
                      _statCard("Users", _stats?["users"] ?? 0, Icons.people),
                      _statCard(
                        "Posts",
                        _stats?["posts"] ?? 0,
                        Icons.article_outlined,
                      ),
                      _statCard(
                        "Comments",
                        _stats?["comments"] ?? 0,
                        Icons.chat_bubble_outline,
                      ),
                      _statCard(
                        "Bullying Comments",
                        _stats?["bullyingComments"] ?? 0,
                        Icons.warning_amber_rounded,
                        color: Colors.orange,
                      ),
                    ],
                  ),
                const SizedBox(height: 32),
                const Text(
                  "Recent Flagged Comments",
                  style: TextStyle(
                    fontSize: 18,
                    fontWeight: FontWeight.w600,
                    color: Color(0xFF0F172A),
                  ),
                ),
                const SizedBox(height: 12),
                StreamBuilder<QuerySnapshot>(
                  stream: AdminService.flaggedCommentsStream(),
                  builder: (context, snapshot) {
                    if (snapshot.connectionState == ConnectionState.waiting) {
                      return const Center(child: CircularProgressIndicator());
                    }

                    if (snapshot.hasError) {
                      return Padding(
                        padding: const EdgeInsets.all(24),
                        child: Text(
                          "Failed to load flagged comments: ${snapshot.error}",
                          style: const TextStyle(color: Color(0xFF64748B)),
                        ),
                      );
                    }

                    if (!snapshot.hasData || snapshot.data!.docs.isEmpty) {
                      return const Padding(
                        padding: EdgeInsets.all(24),
                        child: Text(
                          "No flagged comments",
                          style: TextStyle(color: Color(0xFF64748B)),
                        ),
                      );
                    }

                    final visibleDocs = snapshot.data!.docs
                        .where((doc) => !_removedIds.contains(doc.id))
                        .toList();

                    if (visibleDocs.isEmpty) {
                      return const Padding(
                        padding: EdgeInsets.all(24),
                        child: Text(
                          "No flagged comments",
                          style: TextStyle(color: Color(0xFF64748B)),
                        ),
                      );
                    }

                    return Column(
                      children: visibleDocs.map((doc) {
                        final data = doc.data() as Map<String, dynamic>;
                        final revealed = _revealedIds.contains(doc.id);
                        final deleting = _deletingIds.contains(doc.id);
                        final dismissing = _dismissingIds.contains(doc.id);
                        final text = data["text"]?.toString() ?? "";
                        final userId = data["userId"]?.toString() ?? "Unknown";
                        final postId = data["postId"]?.toString();
                        // blocked_comments stores commentId (not the flagged doc id).
                        final commentId = data["commentId"]?.toString();
                        final originalCommentId =
                            data["originalCommentId"]?.toString();
                        final confidence = data["confidence"];

                        return Card(
                          margin: const EdgeInsets.only(bottom: 12),
                          child: Padding(
                            padding: const EdgeInsets.all(16),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  revealed ? text : "••••••••••",
                                  style: const TextStyle(fontSize: 15),
                                ),
                                const SizedBox(height: 8),
                                Text(
                                  "User: $userId",
                                  style: const TextStyle(
                                    color: Color(0xFF64748B),
                                    fontSize: 13,
                                  ),
                                ),
                                if (postId != null)
                                  Text(
                                    "Post: $postId",
                                    style: const TextStyle(
                                      color: Color(0xFF64748B),
                                      fontSize: 13,
                                    ),
                                  ),
                                Text(
                                  "Confidence: ${confidence ?? "N/A"} • ${_formatTime(data["createdAt"])}",
                                  style: const TextStyle(
                                    color: Color(0xFF64748B),
                                    fontSize: 13,
                                  ),
                                ),
                                const SizedBox(height: 12),
                                Wrap(
                                  spacing: 8,
                                  runSpacing: 8,
                                  children: [
                                    if (!revealed)
                                      OutlinedButton(
                                        onPressed: () {
                                          setState(
                                            () => _revealedIds.add(doc.id),
                                          );
                                        },
                                        child: const Text("Reveal"),
                                      ),
                                    OutlinedButton(
                                      onPressed: deleting
                                          ? null
                                          : () => _deleteFlagged(
                                                blockedCommentId: doc.id,
                                                commentId: commentId,
                                                originalCommentId:
                                                    originalCommentId,
                                                postId: postId,
                                                userId: userId,
                                                text: text,
                                              ),
                                      child: deleting
                                          ? const SizedBox(
                                              width: 16,
                                              height: 16,
                                              child: CircularProgressIndicator(
                                                strokeWidth: 2,
                                              ),
                                            )
                                          : const Text("Delete"),
                                    ),
                                    OutlinedButton(
                                      onPressed: dismissing
                                          ? null
                                          : () => _dismissFlagged(doc.id),
                                      child: dismissing
                                          ? const SizedBox(
                                              width: 16,
                                              height: 16,
                                              child: CircularProgressIndicator(
                                                strokeWidth: 2,
                                              ),
                                            )
                                          : const Text("Dismiss"),
                                    ),
                                    if (postId != null)
                                      OutlinedButton(
                                        onPressed: () => _openPost(postId),
                                        child: const Text("Open Post"),
                                      ),
                                  ],
                                ),
                              ],
                            ),
                          ),
                        );
                      }).toList(),
                    );
                  },
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _statCard(String label, int value, IconData icon, {Color? color}) {
    return Container(
      width: 160,
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: const Color(0xFFE2E8F0)),
      ),
      child: Column(
        children: [
          Icon(icon, color: color ?? const Color(0xFF5548F5), size: 28),
          const SizedBox(height: 8),
          Text(
            value.toString(),
            style: const TextStyle(
              fontSize: 28,
              fontWeight: FontWeight.w700,
              color: Color(0xFF0F172A),
            ),
          ),
          Text(
            label,
            style: const TextStyle(color: Color(0xFF64748B), fontSize: 13),
          ),
        ],
      ),
    );
  }
}
