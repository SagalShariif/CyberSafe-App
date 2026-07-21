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

  @override
  void initState() {
    super.initState();
    _loadStats();
  }

  Future<void> _loadStats() async {
    final stats = await AdminService.getStats();
    if (mounted) {
      setState(() {
        _stats = stats;
        _loadingStats = false;
      });
    }
  }

  String _formatTime(dynamic timestamp) {
    if (timestamp == null) return "Unknown";
    final date = timestamp.toDate();
    return "${date.day}/${date.month}/${date.year} ${date.hour}:${date.minute.toString().padLeft(2, '0')}";
  }

  @override
  Widget build(BuildContext context) {
    final user = FirebaseAuth.instance.currentUser;
    if (user == null) {
      Future.microtask(() => Navigator.pushReplacementNamed(context, "/login"));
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
                if (_loadingStats)
                  const Center(child: CircularProgressIndicator())
                else
                  Wrap(
                    spacing: 16,
                    runSpacing: 16,
                    children: [
                      _statCard("Users", _stats!["users"] ?? 0, Icons.people),
                      _statCard(
                        "Posts",
                        _stats!["posts"] ?? 0,
                        Icons.article_outlined,
                      ),
                      _statCard(
                        "Comments",
                        _stats!["comments"] ?? 0,
                        Icons.chat_bubble_outline,
                      ),
                      _statCard(
                        "Bullying Comments",
                        _stats!["bullyingComments"] ?? 0,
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

                    if (!snapshot.hasData || snapshot.data!.docs.isEmpty) {
                      return const Padding(
                        padding: EdgeInsets.all(24),
                        child: Text(
                          "No flagged comments",
                          style: TextStyle(color: Color(0xFF64748B)),
                        ),
                      );
                    }

                    return Column(
                      children: snapshot.data!.docs.map((doc) {
                        final data = doc.data() as Map<String, dynamic>;
                        final revealed = data["revealed"] == true;
                        final text = data["text"]?.toString() ?? "";
                        final userId = data["userId"]?.toString() ?? "Unknown";
                        final postId = data["postId"]?.toString();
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
                                  children: [
                                    if (!revealed)
                                      OutlinedButton(
                                        onPressed: () =>
                                            AdminService.revealFlaggedComment(
                                              doc.id,
                                            ),
                                        child: const Text("Reveal"),
                                      ),
                                    OutlinedButton(
                                      onPressed: () async {
                                        await AdminService.deleteFlaggedComment(
                                          blockedCommentId: doc.id,
                                          postId: postId,
                                          userId: userId,
                                          text: text,
                                        );
                                        _loadStats();
                                      },
                                      child: const Text("Delete"),
                                    ),
                                    OutlinedButton(
                                      onPressed: () =>
                                          AdminService.dismissReport(doc.id),
                                      child: const Text("Dismiss"),
                                    ),
                                    if (postId != null)
                                      OutlinedButton(
                                        onPressed: () {
                                          showModalBottomSheet(
                                            context: context,
                                            isScrollControlled: true,
                                            backgroundColor: Colors.white,
                                            shape: const RoundedRectangleBorder(
                                              borderRadius:
                                                  BorderRadius.vertical(
                                                    top: Radius.circular(24),
                                                  ),
                                            ),
                                            builder: (ctx) =>
                                                FutureBuilder<DocumentSnapshot>(
                                                  future: FirebaseFirestore
                                                      .instance
                                                      .collection("posts")
                                                      .doc(postId)
                                                      .get(),
                                                  builder: (ctx, postSnap) {
                                                    if (!postSnap.hasData) {
                                                      return const SizedBox(
                                                        height: 200,
                                                        child: Center(
                                                          child:
                                                              CircularProgressIndicator(),
                                                        ),
                                                      );
                                                    }
                                                    final postData =
                                                        postSnap.data!.data()
                                                            as Map<
                                                              String,
                                                              dynamic
                                                            >?;
                                                    if (postData == null) {
                                                      return const SizedBox(
                                                        height: 200,
                                                        child: Center(
                                                          child: Text(
                                                            "Post not found",
                                                          ),
                                                        ),
                                                      );
                                                    }
                                                    return Padding(
                                                      padding:
                                                          const EdgeInsets.all(
                                                            16,
                                                          ),
                                                      child: PostCard(
                                                        postId: postId,
                                                        post: postData,
                                                      ),
                                                    );
                                                  },
                                                ),
                                          );
                                        },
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
