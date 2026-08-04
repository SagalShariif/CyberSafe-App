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
  static const Color _muted = Color(0xFF64748B);

  Map<String, int>? _stats;
  bool _loadingStats = true;

  final Set<String> _deletingIds = <String>{};
  final Set<String> _dismissingIds = <String>{};
  final Set<String> _removedIds = <String>{};

  final ScrollController _scrollController = ScrollController();

  /// Cached streams — recreating them in build restarts listeners and feels
  /// like a full-page reload.
  Stream<bool>? _isAdminStream;
  Stream<QuerySnapshot>? _flaggedStream;
  String? _boundUid;

  @override
  void initState() {
    super.initState();
    _loadStats(initial: true);
  }

  @override
  void dispose() {
    _scrollController.dispose();
    super.dispose();
  }

  void _ensureStreams(String uid) {
    if (_boundUid == uid && _isAdminStream != null && _flaggedStream != null) {
      return;
    }
    _boundUid = uid;
    _isAdminStream = AdminService.isAdminStream(uid);
    _flaggedStream = AdminService.flaggedCommentsStream();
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
        _deletingIds.remove(blockedCommentId);
      });
      _showMessage('Flagged comment deleted');
    } catch (e) {
      debugPrint(
        'AdminPage Delete failed for blocked_comments/$blockedCommentId → $e',
      );
      _showMessage('Failed to delete: $e', isError: true);
      if (mounted) {
        setState(() => _deletingIds.remove(blockedCommentId));
      }
    }
  }

  Future<void> _dismissFlagged(String blockedCommentId) async {
    if (_dismissingIds.contains(blockedCommentId) ||
        _removedIds.contains(blockedCommentId)) {
      return;
    }

    setState(() => _dismissingIds.add(blockedCommentId));
    try {
      await AdminService.dismissReport(blockedCommentId);
      if (!mounted) return;
      setState(() {
        _removedIds.add(blockedCommentId);
        _dismissingIds.remove(blockedCommentId);
      });
      _showMessage('Flagged comment dismissed');
    } catch (e) {
      _showMessage('Failed to dismiss: $e', isError: true);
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

    _ensureStreams(user.uid);

    return StreamBuilder<bool>(
      stream: _isAdminStream,
      builder: (context, adminSnap) {
        if (!adminSnap.hasData) {
          return const Scaffold(
            body: Center(child: CircularProgressIndicator()),
          );
        }

        if (adminSnap.data != true) {
          return const ResponsiveAppShell(
            activeRoute: "/admin",
            title: "Admin",
            child: Center(
              child: Text(
                "Access denied. Admin privileges required.",
                style: TextStyle(color: _muted, fontSize: 16),
              ),
            ),
          );
        }

        // Content is built once admin is confirmed. Flagged-list updates must
        // not remount stats or the shell.
        return ResponsiveAppShell(
          activeRoute: "/admin",
          title: "Admin Dashboard",
          backgroundColor: const Color(0xFFF8FAFC),
          child: _AdminDashboardBody(
            scrollController: _scrollController,
            stats: _stats,
            loadingStats: _loadingStats && _stats == null,
            flaggedStream: _flaggedStream!,
            deletingIds: _deletingIds,
            dismissingIds: _dismissingIds,
            removedIds: _removedIds,
            formatTime: _formatTime,
            onDelete: _deleteFlagged,
            onDismiss: _dismissFlagged,
            onOpenPost: _openPost,
          ),
        );
      },
    );
  }
}

/// Stable body so StreamBuilder rebuilds only the flagged section subtree.
class _AdminDashboardBody extends StatelessWidget {
  final ScrollController scrollController;
  final Map<String, int>? stats;
  final bool loadingStats;
  final Stream<QuerySnapshot> flaggedStream;
  final Set<String> deletingIds;
  final Set<String> dismissingIds;
  final Set<String> removedIds;
  final String Function(dynamic timestamp) formatTime;
  final Future<void> Function({
    required String blockedCommentId,
    String? commentId,
    String? originalCommentId,
    String? postId,
    String? userId,
    String? text,
  }) onDelete;
  final Future<void> Function(String blockedCommentId) onDismiss;
  final void Function(String postId) onOpenPost;

  const _AdminDashboardBody({
    required this.scrollController,
    required this.stats,
    required this.loadingStats,
    required this.flaggedStream,
    required this.deletingIds,
    required this.dismissingIds,
    required this.removedIds,
    required this.formatTime,
    required this.onDelete,
    required this.onDismiss,
    required this.onOpenPost,
  });

  @override
  Widget build(BuildContext context) {
    return SingleChildScrollView(
      controller: scrollController,
      padding: const EdgeInsets.all(24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            "Cyberbullying Moderation",
            style: TextStyle(
              fontSize: 24,
              fontWeight: FontWeight.w800,
              color: Color(0xFF0F172A),
              letterSpacing: -0.3,
            ),
          ),
          const SizedBox(height: 20),
          const _SectionHeader(
            title: "Statistics",
            icon: Icons.insights_rounded,
          ),
          const SizedBox(height: 14),
          if (loadingStats)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 24),
              child: Center(child: CircularProgressIndicator()),
            )
          else
            _StatsRow(stats: stats),
          const SizedBox(height: 28),
          const _SectionHeader(
            title: "Recent Flagged Comments",
            icon: Icons.flag_rounded,
          ),
          const SizedBox(height: 14),
          StreamBuilder<QuerySnapshot>(
            stream: flaggedStream,
            builder: (context, snapshot) {
              if (snapshot.connectionState == ConnectionState.waiting &&
                  !snapshot.hasData) {
                return const Padding(
                  padding: EdgeInsets.symmetric(vertical: 32),
                  child: Center(child: CircularProgressIndicator()),
                );
              }

              if (snapshot.hasError) {
                return Padding(
                  padding: const EdgeInsets.all(16),
                  child: Text(
                    "Failed to load flagged comments: ${snapshot.error}",
                    style: const TextStyle(color: Color(0xFF64748B)),
                  ),
                );
              }

              if (!snapshot.hasData || snapshot.data!.docs.isEmpty) {
                return const _EmptyFlaggedNote();
              }

              final visibleDocs = snapshot.data!.docs
                  .where((doc) => !removedIds.contains(doc.id))
                  .toList();

              if (visibleDocs.isEmpty) {
                return const _EmptyFlaggedNote();
              }

              return LayoutBuilder(
                builder: (context, constraints) {
                  final maxW = constraints.maxWidth;
                  final int columns;
                  if (maxW >= 900) {
                    columns = 3;
                  } else if (maxW >= 600) {
                    columns = 2;
                  } else {
                    columns = 1;
                  }

                  const spacing = 12.0;
                  final itemWidth =
                      (maxW - spacing * (columns - 1)) / columns;

                  return Wrap(
                    spacing: spacing,
                    runSpacing: spacing,
                    children: visibleDocs.map((doc) {
                      final data = doc.data() as Map<String, dynamic>;
                      return SizedBox(
                        width: itemWidth,
                        child: _FlaggedCommentCard(
                          key: ValueKey(doc.id),
                          blockedCommentId: doc.id,
                          data: data,
                          deleting: deletingIds.contains(doc.id),
                          dismissing: dismissingIds.contains(doc.id),
                          formatTime: formatTime,
                          onDelete: onDelete,
                          onDismiss: onDismiss,
                          onOpenPost: onOpenPost,
                        ),
                      );
                    }).toList(),
                  );
                },
              );
            },
          ),
        ],
      ),
    );
  }
}

class _SectionHeader extends StatelessWidget {
  final String title;
  final IconData icon;

  const _SectionHeader({required this.title, required this.icon});

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      decoration: BoxDecoration(
        gradient: const LinearGradient(
          colors: [Color(0xFF5548F5), Color(0xFF7C3AED)],
          begin: Alignment.centerLeft,
          end: Alignment.centerRight,
        ),
        borderRadius: BorderRadius.circular(14),
        boxShadow: [
          BoxShadow(
            color: const Color(0xFF5548F5).withValues(alpha: 0.22),
            blurRadius: 10,
            offset: const Offset(0, 3),
          ),
        ],
      ),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.center,
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, color: Colors.white, size: 18),
          const SizedBox(width: 8),
          Flexible(
            child: Text(
              title,
              textAlign: TextAlign.center,
              style: const TextStyle(
                color: Colors.white,
                fontSize: 15,
                fontWeight: FontWeight.w800,
                letterSpacing: -0.1,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _StatsRow extends StatelessWidget {
  final Map<String, int>? stats;

  const _StatsRow({required this.stats});

  @override
  Widget build(BuildContext context) {
    final cards = [
      _HoverStatCard(
        label: "Users",
        value: stats?["users"] ?? 0,
        icon: Icons.people_alt_rounded,
        accent: const Color(0xFF5548F5),
        background: const Color(0xFFF5F3FF),
      ),
      _HoverStatCard(
        label: "Posts",
        value: stats?["posts"] ?? 0,
        icon: Icons.article_rounded,
        accent: const Color(0xFF0EA5E9),
        background: const Color(0xFFF0F9FF),
      ),
      _HoverStatCard(
        label: "Comments",
        value: stats?["comments"] ?? 0,
        icon: Icons.chat_bubble_rounded,
        accent: const Color(0xFF10B981),
        background: const Color(0xFFECFDF5),
      ),
      _HoverStatCard(
        label: "Bullying Comments",
        value: stats?["bullyingComments"] ?? 0,
        icon: Icons.warning_amber_rounded,
        accent: const Color(0xFFF59E0B),
        background: const Color(0xFFFFF7ED),
      ),
    ];

    return LayoutBuilder(
      builder: (context, constraints) {
        final maxW = constraints.maxWidth;
        final columns = maxW >= 900
            ? 4
            : maxW >= 600
                ? 2
                : 1;
        const spacing = 12.0;
        final itemWidth = (maxW - spacing * (columns - 1)) / columns;
        return Wrap(
          spacing: spacing,
          runSpacing: spacing,
          children: cards
              .map((c) => SizedBox(width: itemWidth, child: c))
              .toList(),
        );
      },
    );
  }
}

class _HoverStatCard extends StatefulWidget {
  final String label;
  final int value;
  final IconData icon;
  final Color accent;
  final Color background;

  const _HoverStatCard({
    required this.label,
    required this.value,
    required this.icon,
    required this.accent,
    required this.background,
  });

  @override
  State<_HoverStatCard> createState() => _HoverStatCardState();
}

class _HoverStatCardState extends State<_HoverStatCard> {
  bool _hovering = false;

  @override
  Widget build(BuildContext context) {
    return MouseRegion(
      onEnter: (_) => setState(() => _hovering = true),
      onExit: (_) => setState(() => _hovering = false),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 180),
        curve: Curves.easeOutCubic,
        transform: Matrix4.translationValues(0, _hovering ? -3 : 0, 0),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
        decoration: BoxDecoration(
          color: widget.background,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(
            color: widget.accent.withValues(alpha: _hovering ? 0.45 : 0.28),
          ),
          boxShadow: [
            BoxShadow(
              color: widget.accent.withValues(alpha: _hovering ? 0.18 : 0.08),
              blurRadius: _hovering ? 14 : 8,
              offset: Offset(0, _hovering ? 6 : 2),
            ),
          ],
        ),
        child: Row(
          children: [
            Container(
              width: 40,
              height: 40,
              decoration: BoxDecoration(
                color: widget.accent.withValues(alpha: 0.14),
                borderRadius: BorderRadius.circular(12),
              ),
              child: Icon(widget.icon, color: widget.accent, size: 20),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    widget.value.toString(),
                    style: const TextStyle(
                      fontSize: 22,
                      fontWeight: FontWeight.w800,
                      color: Color(0xFF0F172A),
                      height: 1.1,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    widget.label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      color: Color(0xFF64748B),
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _EmptyFlaggedNote extends StatelessWidget {
  const _EmptyFlaggedNote();

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 20),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: const Color(0xFFE2E8F0)),
      ),
      child: const Text(
        "No flagged comments",
        style: TextStyle(color: Color(0xFF64748B), fontSize: 14),
      ),
    );
  }
}

/// Per-card widget so Reveal/Hide setState never rebuilds the whole page.
class _FlaggedCommentCard extends StatefulWidget {
  final String blockedCommentId;
  final Map<String, dynamic> data;
  final bool deleting;
  final bool dismissing;
  final String Function(dynamic timestamp) formatTime;
  final Future<void> Function({
    required String blockedCommentId,
    String? commentId,
    String? originalCommentId,
    String? postId,
    String? userId,
    String? text,
  }) onDelete;
  final Future<void> Function(String blockedCommentId) onDismiss;
  final void Function(String postId) onOpenPost;

  const _FlaggedCommentCard({
    super.key,
    required this.blockedCommentId,
    required this.data,
    required this.deleting,
    required this.dismissing,
    required this.formatTime,
    required this.onDelete,
    required this.onDismiss,
    required this.onOpenPost,
  });

  @override
  State<_FlaggedCommentCard> createState() => _FlaggedCommentCardState();
}

class _FlaggedCommentCardState extends State<_FlaggedCommentCard> {
  bool _revealed = false;
  bool _hovering = false;

  @override
  Widget build(BuildContext context) {
    final data = widget.data;
    final text = data["text"]?.toString() ?? "";
    final userId = data["userId"]?.toString() ?? "Unknown";
    final postId = data["postId"]?.toString();
    final commentId = data["commentId"]?.toString();
    final originalCommentId = data["originalCommentId"]?.toString();
    final confidence = data["confidence"];
    final statusColor = _revealed
        ? const Color(0xFF16A34A)
        : const Color(0xFFD97706);

    return MouseRegion(
      onEnter: (_) => setState(() => _hovering = true),
      onExit: (_) => setState(() => _hovering = false),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 180),
        curve: Curves.easeOutCubic,
        // Shadow/border only — no translate so layout does not shift.
        padding: const EdgeInsets.fromLTRB(14, 14, 14, 12),
        decoration: BoxDecoration(
          color: const Color(0xFFFFFBF5),
          borderRadius: BorderRadius.circular(16),
          border: Border.all(
            color: statusColor.withValues(alpha: _hovering ? 0.55 : 0.35),
            width: 1.5,
          ),
          boxShadow: [
            BoxShadow(
              color: statusColor.withValues(alpha: _hovering ? 0.16 : 0.06),
              blurRadius: _hovering ? 16 : 8,
              offset: const Offset(0, 3),
            ),
          ],
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 3,
                  ),
                  decoration: BoxDecoration(
                    color: statusColor.withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(999),
                    border: Border.all(
                      color: statusColor.withValues(alpha: 0.35),
                    ),
                  ),
                  child: Text(
                    _revealed ? "Revealed" : "Pending",
                    style: TextStyle(
                      color: statusColor,
                      fontWeight: FontWeight.w700,
                      fontSize: 11,
                    ),
                  ),
                ),
                const Spacer(),
                Icon(
                  Icons.shield_moon_outlined,
                  size: 16,
                  color: statusColor.withValues(alpha: 0.8),
                ),
              ],
            ),
            const SizedBox(height: 10),
            Text(
              _revealed ? text : "••••••••••",
              style: const TextStyle(
                fontSize: 15,
                fontWeight: FontWeight.w600,
                color: Color(0xFF0F172A),
                height: 1.35,
              ),
            ),
            const SizedBox(height: 8),
            Text(
              "User: $userId",
              style: const TextStyle(color: Color(0xFF64748B), fontSize: 13),
            ),
            if (postId != null)
              Text(
                "Post: $postId",
                style: const TextStyle(color: Color(0xFF64748B), fontSize: 13),
              ),
            Text(
              "Confidence: ${confidence ?? "N/A"} • ${widget.formatTime(data["createdAt"])}",
              style: const TextStyle(color: Color(0xFF64748B), fontSize: 13),
            ),
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                OutlinedButton(
                  onPressed: () {
                    setState(() => _revealed = !_revealed);
                  },
                  child: Text(_revealed ? "Hide" : "Reveal"),
                ),
                OutlinedButton(
                  onPressed: widget.deleting
                      ? null
                      : () => widget.onDelete(
                            blockedCommentId: widget.blockedCommentId,
                            commentId: commentId,
                            originalCommentId: originalCommentId,
                            postId: postId,
                            userId: userId,
                            text: text,
                          ),
                  child: widget.deleting
                      ? const SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Text("Delete"),
                ),
                OutlinedButton(
                  onPressed: widget.dismissing
                      ? null
                      : () => widget.onDismiss(widget.blockedCommentId),
                  child: widget.dismissing
                      ? const SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Text("Dismiss"),
                ),
                if (postId != null)
                  OutlinedButton(
                    onPressed: () => widget.onOpenPost(postId),
                    child: const Text("Open Post"),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
