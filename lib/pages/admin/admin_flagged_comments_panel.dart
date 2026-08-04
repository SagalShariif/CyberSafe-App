import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';

import '../../services/admin_service.dart';
import 'admin_shared.dart';

/// Reusable flagged-comments moderation list (used by dedicated page + Statistics).
class AdminFlaggedCommentsPanel extends StatefulWidget {
  final bool wide;

  const AdminFlaggedCommentsPanel({super.key, required this.wide});

  @override
  State<AdminFlaggedCommentsPanel> createState() =>
      _AdminFlaggedCommentsPanelState();
}

class _AdminFlaggedCommentsPanelState extends State<AdminFlaggedCommentsPanel> {
  final Set<String> _locallyRevealedIds = <String>{};
  final Set<String> _hiddenFlaggedIds = <String>{};
  final Set<String> _deletingIds = <String>{};
  final Set<String> _dismissingIds = <String>{};

  late final Stream<QuerySnapshot> _flaggedStream;

  @override
  void initState() {
    super.initState();
    _flaggedStream = AdminService.flaggedCommentsStream();
  }

  void _toggleRevealFlagged(String id) {
    setState(() {
      if (_locallyRevealedIds.contains(id)) {
        _locallyRevealedIds.remove(id);
      } else {
        _locallyRevealedIds.add(id);
      }
    });
  }

  Future<void> _deleteFlaggedComment({
    required String id,
    required String? postId,
    required String userId,
    required String text,
    required String? commentId,
  }) async {
    if (_deletingIds.contains(id) || _dismissingIds.contains(id)) return;
    setState(() => _deletingIds.add(id));
    try {
      await AdminService.deleteFlaggedComment(
        blockedCommentId: id,
        postId: postId,
        userId: userId == 'Unknown' ? null : userId,
        text: text,
        commentId: commentId,
      );
      if (!mounted) return;
      setState(() {
        _hiddenFlaggedIds.add(id);
        _locallyRevealedIds.remove(id);
        _deletingIds.remove(id);
      });
      showAdminMessage(context, 'Flagged comment deleted');
    } catch (e) {
      if (!mounted) return;
      setState(() => _deletingIds.remove(id));
      showAdminMessage(
        context,
        'Delete failed: ${adminPermissionHint(e)}',
        isError: true,
      );
    }
  }

  Future<void> _dismissFlaggedComment(String id) async {
    if (_dismissingIds.contains(id) || _deletingIds.contains(id)) return;
    setState(() => _dismissingIds.add(id));
    try {
      await AdminService.dismissFlaggedComment(id);
      if (!mounted) return;
      setState(() {
        _hiddenFlaggedIds.add(id);
        _locallyRevealedIds.remove(id);
        _dismissingIds.remove(id);
      });
      showAdminMessage(context, 'Flagged comment dismissed');
    } catch (e) {
      if (!mounted) return;
      setState(() => _dismissingIds.remove(id));
      showAdminMessage(
        context,
        'Dismiss failed: ${adminPermissionHint(e)}',
        isError: true,
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<QuerySnapshot>(
      stream: _flaggedStream,
      builder: (context, snapshot) {
        if (!snapshot.hasData &&
            snapshot.connectionState == ConnectionState.waiting) {
          return const Padding(
            padding: EdgeInsets.symmetric(vertical: 20),
            child: Center(
              child: SizedBox(
                width: 28,
                height: 28,
                child: CircularProgressIndicator(strokeWidth: 2.5),
              ),
            ),
          );
        }

        if (snapshot.hasError) {
          return adminEmptyState(
            'Failed to load flagged comments: '
            '${adminPermissionHint(snapshot.error!)}',
          );
        }

        if (!snapshot.hasData || snapshot.data!.docs.isEmpty) {
          return adminEmptyState('No flagged comments');
        }

        final activeDocs = snapshot.data!.docs.where((doc) {
          if (_hiddenFlaggedIds.contains(doc.id)) return false;
          final data = doc.data() as Map<String, dynamic>;
          return AdminService.isActiveModerationItem(data);
        }).toList();

        if (activeDocs.isEmpty) {
          return adminEmptyState('No flagged comments');
        }

        final cards = activeDocs.map((doc) {
          final data = doc.data() as Map<String, dynamic>;
          final revealed = _locallyRevealedIds.contains(doc.id);
          final text = data['text']?.toString() ?? '';
          final censored =
              (data['censoredText']?.toString().isNotEmpty == true)
                  ? data['censoredText'].toString()
                  : AdminService.censorText(text);
          final userId = data['userId']?.toString() ?? 'Unknown';
          final userName = data['userName']?.toString() ?? '';
          final postId = data['postId']?.toString();
          final confidence = data['confidence'];
          final status = revealed
              ? AdminService.statusRevealed
              : AdminService.moderationStatusOf(data);
          final userLabel =
              userName.isNotEmpty ? '$userName ($userId)' : userId;

          return adminPanelCard(
            status: status,
            compact: true,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(
                      child: Text(
                        revealed ? text : censored,
                        style: const TextStyle(
                          fontSize: 13,
                          height: 1.3,
                          color: adminInk,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    adminModerationStatusChip(status),
                  ],
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 5,
                  runSpacing: 5,
                  children: [
                    adminIconMetaChip(
                      Icons.person_outline,
                      'User',
                      userLabel,
                    ),
                    if (postId != null)
                      adminIconMetaChip(
                        Icons.article_outlined,
                        'Post',
                        postId,
                      ),
                    adminIconMetaChip(
                      Icons.speed,
                      'Confidence',
                      adminFormatConfidence(confidence),
                    ),
                    adminIconMetaChip(
                      Icons.schedule,
                      'Date',
                      adminFormatTime(data['createdAt']),
                    ),
                    adminIconMetaChip(
                      Icons.info_outline,
                      'Status',
                      status,
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                const Divider(height: 1, color: adminBorder),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    adminActionButton(
                      label: revealed ? 'Hide' : 'Reveal',
                      icon: revealed
                          ? Icons.visibility_off_outlined
                          : Icons.visibility_outlined,
                      style: AdminActionStyle.primary,
                      onPressed: () => _toggleRevealFlagged(doc.id),
                    ),
                    adminActionButton(
                      label: 'Delete',
                      icon: Icons.delete_outline,
                      style: AdminActionStyle.destructive,
                      loading: _deletingIds.contains(doc.id),
                      onPressed: () => _deleteFlaggedComment(
                        id: doc.id,
                        postId: postId,
                        userId: userId,
                        text: text,
                        commentId: data['commentId']?.toString(),
                      ),
                    ),
                    adminActionButton(
                      label: 'Dismiss',
                      icon: Icons.close,
                      style: AdminActionStyle.neutral,
                      loading: _dismissingIds.contains(doc.id),
                      onPressed: () => _dismissFlaggedComment(doc.id),
                    ),
                    adminActionButton(
                      label: 'Open Profile',
                      icon: Icons.person_outline,
                      style: AdminActionStyle.primary,
                      onPressed: () => adminOpenProfile(context, userId),
                    ),
                    if (postId != null)
                      adminActionButton(
                        label: 'Open Post',
                        icon: Icons.open_in_new,
                        style: AdminActionStyle.primary,
                        onPressed: () => adminOpenPostSheet(context, postId),
                      ),
                  ],
                ),
              ],
            ),
          );
        }).toList();

        return adminResponsiveCardGrid(
          wide: widget.wide,
          useModerationBreakpoints: true,
          children: cards,
        );
      },
    );
  }
}
