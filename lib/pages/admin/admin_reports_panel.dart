import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';

import '../../services/admin_service.dart';
import 'admin_shared.dart';

/// Reusable user-reports moderation list (used by dedicated page + Statistics).
class AdminReportsPanel extends StatefulWidget {
  final bool wide;

  const AdminReportsPanel({super.key, required this.wide});

  @override
  State<AdminReportsPanel> createState() => _AdminReportsPanelState();
}

class _AdminReportsPanelState extends State<AdminReportsPanel> {
  final Set<String> _hiddenReportIds = <String>{};
  final Set<String> _deletingIds = <String>{};
  final Set<String> _dismissingIds = <String>{};
  final Set<String> _confirmingIds = <String>{};

  late final Stream<QuerySnapshot> _reportsStream;

  @override
  void initState() {
    super.initState();
    _reportsStream = AdminService.reportsStream();
  }

  Future<void> _confirmReport({
    required String reportId,
    required String? commentId,
    required String? reportedUserId,
  }) async {
    if (_confirmingIds.contains(reportId) ||
        _deletingIds.contains(reportId) ||
        _dismissingIds.contains(reportId)) {
      return;
    }
    setState(() => _confirmingIds.add(reportId));
    try {
      await AdminService.confirmUserReport(
        reportId: reportId,
        commentId: commentId,
        reportedUserId: reportedUserId,
      );
      if (!mounted) return;
      setState(() {
        _hiddenReportIds.add(reportId);
        _confirmingIds.remove(reportId);
      });
      showAdminMessage(context, 'Report confirmed as bullying violation');
    } catch (e) {
      if (!mounted) return;
      setState(() => _confirmingIds.remove(reportId));
      showAdminMessage(
        context,
        'Confirm failed: ${adminPermissionHint(e)}',
        isError: true,
      );
    }
  }

  Future<void> _deleteReportedComment({
    required String reportId,
    required String? commentId,
    required String? postId,
  }) async {
    if (_deletingIds.contains(reportId) ||
        _dismissingIds.contains(reportId) ||
        _confirmingIds.contains(reportId)) {
      return;
    }
    setState(() => _deletingIds.add(reportId));
    try {
      await AdminService.deleteReportedComment(
        reportId: reportId,
        commentId: commentId,
        postId: postId,
      );
      if (!mounted) return;
      setState(() {
        _hiddenReportIds.add(reportId);
        _deletingIds.remove(reportId);
      });
      showAdminMessage(context, 'Reported comment deleted');
    } catch (e) {
      if (!mounted) return;
      setState(() => _deletingIds.remove(reportId));
      showAdminMessage(
        context,
        'Delete failed: ${adminPermissionHint(e)}',
        isError: true,
      );
    }
  }

  Future<void> _dismissReport(String reportId) async {
    if (_dismissingIds.contains(reportId) ||
        _deletingIds.contains(reportId) ||
        _confirmingIds.contains(reportId)) {
      return;
    }
    setState(() => _dismissingIds.add(reportId));
    try {
      await AdminService.dismissUserReport(reportId);
      if (!mounted) return;
      setState(() {
        _hiddenReportIds.add(reportId);
        _dismissingIds.remove(reportId);
      });
      showAdminMessage(context, 'Report dismissed');
    } catch (e) {
      if (!mounted) return;
      setState(() => _dismissingIds.remove(reportId));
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
      stream: _reportsStream,
      builder: (context, snapshot) {
        if (snapshot.connectionState == ConnectionState.waiting &&
            !snapshot.hasData) {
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
            'Failed to load reports: ${snapshot.error}',
          );
        }
        if (!snapshot.hasData || snapshot.data!.docs.isEmpty) {
          return adminEmptyState('No user reports');
        }

        final activeReports = snapshot.data!.docs.where((doc) {
          if (_hiddenReportIds.contains(doc.id)) return false;
          final data = doc.data() as Map<String, dynamic>;
          return AdminService.isActiveModerationItem(data);
        }).toList();

        if (activeReports.isEmpty) {
          return adminEmptyState('No user reports');
        }

        final cards = activeReports.map((doc) {
          final data = doc.data() as Map<String, dynamic>;
          final type = data['type']?.toString() ?? 'unknown';
          final postId = data['postId']?.toString();
          final commentId = data['commentId']?.toString();
          final commentText = data['commentText']?.toString() ?? '';
          final postPreview = data['postPreview']?.toString() ?? '';
          final contentText =
              commentText.trim().isNotEmpty ? commentText : postPreview;
          final censored = AdminService.censorText(contentText);
          final reportedUserId = data['reportedUserId']?.toString() ??
              data['userId']?.toString() ??
              '';
          final reporterId = data['reporterId']?.toString() ??
              data['reportedBy']?.toString() ??
              '';
          final reason = data['reason']?.toString() ??
              data['reportReason']?.toString() ??
              '';
          final status = AdminService.moderationStatusOf(data);
          final preview = censored.isNotEmpty
              ? censored
              : (type == 'post'
                    ? 'No post preview available'
                    : 'No comment text available');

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
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            type.toUpperCase(),
                            style: const TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.w700,
                              color: adminMuted,
                              letterSpacing: 0.4,
                            ),
                          ),
                          const SizedBox(height: 4),
                          Text(
                            preview,
                            style: const TextStyle(
                              fontSize: 13,
                              height: 1.3,
                              color: adminInk,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ],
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
                    if (reporterId.isNotEmpty)
                      adminIconMetaChip(
                        Icons.person_search_outlined,
                        'Reporter',
                        reporterId,
                      ),
                    if (reportedUserId.isNotEmpty)
                      adminIconMetaChip(
                        Icons.person_outline,
                        'Reported',
                        reportedUserId,
                      ),
                    if (postId != null)
                      adminIconMetaChip(
                        Icons.article_outlined,
                        'Post',
                        postId,
                      ),
                    if (commentId != null)
                      adminIconMetaChip(
                        Icons.chat_bubble_outline,
                        'Comment',
                        commentId,
                      ),
                    if (reason.isNotEmpty)
                      adminIconMetaChip(
                        Icons.notes_outlined,
                        'Reason',
                        reason,
                      ),
                    adminIconMetaChip(
                      Icons.schedule,
                      'Date',
                      adminFormatTime(data['reportedAt']),
                    ),
                    adminIconMetaChip(Icons.info_outline, 'Status', status),
                  ],
                ),
                const SizedBox(height: 10),
                const Divider(height: 1, color: adminBorder),
                const SizedBox(height: 10),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    if (postId != null)
                      adminActionButton(
                        label: 'Open Post',
                        icon: Icons.open_in_new,
                        style: AdminActionStyle.primary,
                        onPressed: () => adminOpenPostSheet(context, postId),
                      ),
                    adminActionButton(
                      label: 'Find User',
                      icon: Icons.search,
                      style: AdminActionStyle.primary,
                      onPressed: () async {
                        var uid = reportedUserId;
                        if (uid.isEmpty &&
                            commentId != null &&
                            commentId.isNotEmpty) {
                          final comment = await FirebaseFirestore.instance
                              .collection('comments')
                              .doc(commentId)
                              .get();
                          uid = comment.data()?['userId']?.toString() ?? '';
                        }
                        if (!context.mounted) return;
                        if (uid.isNotEmpty) {
                          await adminOpenProfile(context, uid);
                        } else {
                          showAdminMessage(
                            context,
                            'Could not resolve reported user',
                            isError: true,
                          );
                        }
                      },
                    ),
                    adminActionButton(
                      label: 'Confirm Violation',
                      icon: Icons.verified_outlined,
                      style: AdminActionStyle.primary,
                      loading: _confirmingIds.contains(doc.id),
                      onPressed: () => _confirmReport(
                        reportId: doc.id,
                        commentId: commentId,
                        reportedUserId: reportedUserId.isNotEmpty
                            ? reportedUserId
                            : null,
                      ),
                    ),
                    if (commentId != null)
                      adminActionButton(
                        label: 'Delete Comment',
                        icon: Icons.delete_outline,
                        style: AdminActionStyle.destructive,
                        loading: _deletingIds.contains(doc.id),
                        onPressed: () => _deleteReportedComment(
                          reportId: doc.id,
                          commentId: commentId,
                          postId: postId,
                        ),
                      ),
                    adminActionButton(
                      label: 'Dismiss',
                      icon: Icons.close,
                      style: AdminActionStyle.neutral,
                      loading: _dismissingIds.contains(doc.id),
                      onPressed: () => _dismissReport(doc.id),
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
