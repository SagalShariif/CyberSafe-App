import 'package:flutter/material.dart';

import '../../services/admin_service.dart';
import '../../utils/media_helpers.dart';
import 'admin_shared.dart';

/// Reusable high-risk users list for the admin dashboard hub.
class AdminHighRiskUsersPanel extends StatefulWidget {
  final bool wide;

  const AdminHighRiskUsersPanel({super.key, required this.wide});

  @override
  State<AdminHighRiskUsersPanel> createState() =>
      _AdminHighRiskUsersPanelState();
}

class _AdminHighRiskUsersPanelState extends State<AdminHighRiskUsersPanel> {
  final Set<String> _warningUserIds = <String>{};
  final Set<String> _suspendingUserIds = <String>{};

  late final Stream<List<Map<String, dynamic>>> _highRiskStream;

  @override
  void initState() {
    super.initState();
    _highRiskStream = AdminService.highRiskUsersStream();
  }

  Future<void> _warnUser(String userId, String displayName) async {
    if (_warningUserIds.contains(userId) ||
        _suspendingUserIds.contains(userId)) {
      return;
    }
    final controller = TextEditingController();
    final message = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Warn $displayName'),
        content: TextField(
          controller: controller,
          maxLines: 3,
          decoration: const InputDecoration(
            labelText: 'Warning message',
            border: OutlineInputBorder(),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cancel'),
          ),
          ElevatedButton(
            onPressed: () => Navigator.pop(ctx, controller.text.trim()),
            child: const Text('Send Warning'),
          ),
        ],
      ),
    );
    if (message == null) return;
    if (!mounted) return;
    if (message.isEmpty) {
      showAdminMessage(context, 'Warning message is required.', isError: true);
      return;
    }
    setState(() => _warningUserIds.add(userId));
    try {
      await AdminService.warnUser(userId: userId, message: message);
      if (!mounted) return;
      showAdminMessage(context, 'Warning sent to $displayName');
    } catch (e) {
      if (!mounted) return;
      showAdminMessage(
        context,
        'Failed to warn user: ${adminPermissionHint(e)}',
        isError: true,
      );
    } finally {
      if (mounted) {
        setState(() => _warningUserIds.remove(userId));
      }
    }
  }

  Future<void> _suspendUser({
    required String userId,
    required String displayName,
    required int warningCount,
    required int reportCount,
    required int violationCount,
  }) async {
    if (_suspendingUserIds.contains(userId) ||
        _warningUserIds.contains(userId)) {
      return;
    }

    final draft = await showDialog<_SuspendDraft>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => _SuspendReasonDialog(displayName: displayName),
    );
    if (draft == null || !mounted) return;

    final confirmed = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => _SuspendConfirmDialog(
        displayName: displayName,
        reason: draft.reason,
        note: draft.note,
        warningCount: warningCount,
        reportCount: reportCount,
        violationCount: violationCount,
      ),
    );
    if (confirmed != true || !mounted) return;

    setState(() => _suspendingUserIds.add(userId));
    try {
      await AdminService.suspendUser(
        userId: userId,
        reason: draft.reason,
        category: draft.category,
        note: draft.note,
      );
      if (!mounted) return;
      showAdminMessage(context, '$displayName has been suspended');
    } catch (e) {
      if (!mounted) return;
      showAdminMessage(
        context,
        'Failed to suspend user: ${adminPermissionHint(e)}',
        isError: true,
      );
    } finally {
      if (mounted) {
        setState(() => _suspendingUserIds.remove(userId));
      }
    }
  }

  Future<void> _unsuspendUser(String userId, String displayName) async {
    if (_suspendingUserIds.contains(userId)) return;
    setState(() => _suspendingUserIds.add(userId));
    try {
      await AdminService.unsuspendUser(userId: userId);
      if (!mounted) return;
      showAdminMessage(context, '$displayName has been unsuspended');
    } catch (e) {
      if (!mounted) return;
      showAdminMessage(
        context,
        'Failed to unsuspend user: ${adminPermissionHint(e)}',
        isError: true,
      );
    } finally {
      if (mounted) {
        setState(() => _suspendingUserIds.remove(userId));
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<List<Map<String, dynamic>>>(
      stream: _highRiskStream,
      builder: (context, snapshot) {
        if (snapshot.connectionState == ConnectionState.waiting &&
            !snapshot.hasData) {
          return const Padding(
            padding: EdgeInsets.symmetric(vertical: 20),
            child: Center(child: CircularProgressIndicator()),
          );
        }
        if (snapshot.hasError) {
          return adminEmptyState(
            'Failed to load high-risk users: ${snapshot.error}',
          );
        }
        final rows = snapshot.data ?? [];
        if (rows.isEmpty) {
          return adminEmptyState('No high-risk or review-flagged users');
        }

        final cards = rows.map((data) {
          final userId = data['id']?.toString() ?? '';
          final rep = AdminService.reputationFromData(data);
          final name = (data['fullName']?.toString().isNotEmpty == true)
              ? data['fullName'].toString()
              : (data['username']?.toString().isNotEmpty == true
                  ? data['username'].toString()
                  : 'Unknown User');
          final email = data['email']?.toString() ?? '';
          final avatar = profileImageProvider(
            profileImageUrl: data['profileImageUrl']?.toString(),
            profileImageBase64: data['profileImageBase64']?.toString(),
          );
          final suspended = rep['isSuspended'] == true;
          final rate = AdminService.asDouble(rep['bullyingRate']);
          final suspensionRecommended = rep['suspensionRecommended'] == true;
          final risk = rep['riskLevel'].toString();

          return adminPanelCard(
            status: risk,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    CircleAvatar(
                      radius: 20,
                      backgroundImage: avatar,
                      backgroundColor: const Color(0xFFF1F5F9),
                      child: avatar == null
                          ? Text(
                              userInitials(name),
                              style: const TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w600,
                              ),
                            )
                          : null,
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            name,
                            style: const TextStyle(
                              fontWeight: FontWeight.w700,
                              fontSize: 14,
                              color: adminInk,
                            ),
                          ),
                          if (email.isNotEmpty)
                            Text(
                              email,
                              style: const TextStyle(
                                color: adminMuted,
                                fontSize: 12,
                              ),
                            ),
                        ],
                      ),
                    ),
                    adminRiskChip(risk),
                  ],
                ),
                if (suspensionRecommended) ...[
                  const SizedBox(height: 8),
                  adminStatusChip(
                    label: 'Suspension Recommended',
                    color: Colors.red,
                  ),
                ],
                const SizedBox(height: 10),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    adminIconMetaChip(
                      Icons.fact_check_outlined,
                      'Checked',
                      '${rep['checkedContentCount']}',
                    ),
                    adminIconMetaChip(
                      Icons.gavel_outlined,
                      'Violations',
                      '${rep['bullyingViolationCount']}',
                    ),
                    adminIconMetaChip(
                      Icons.report_outlined,
                      'Reports',
                      '${rep['reportCount']}',
                    ),
                    adminIconMetaChip(
                      Icons.percent,
                      'Rate',
                      adminFormatRate(rate),
                    ),
                    adminIconMetaChip(
                      Icons.security_outlined,
                      'Risk',
                      risk,
                    ),
                    adminIconMetaChip(
                      Icons.warning_amber_outlined,
                      'Warnings',
                      '${rep['warningCount']}',
                    ),
                    adminIconMetaChip(
                      Icons.shield_outlined,
                      'Status',
                      suspended ? 'Suspended' : 'Active',
                      valueColor: suspended ? Colors.red : Colors.green,
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                Text(
                  '${rep['bullyingViolationCount']} of '
                  '${rep['checkedContentCount']} checked items',
                  style: const TextStyle(
                    color: adminMuted,
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                if (suspended &&
                    (rep['suspensionReason'] as String).isNotEmpty) ...[
                  const SizedBox(height: 8),
                  Text(
                    'Reason: ${rep['suspensionReason']}',
                    style: const TextStyle(color: adminMuted, fontSize: 12),
                  ),
                ],
                const SizedBox(height: 10),
                const Divider(height: 1, color: adminBorder),
                const SizedBox(height: 10),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    adminActionButton(
                      label: 'Open Profile',
                      icon: Icons.person_outline,
                      style: AdminActionStyle.primary,
                      onPressed: () => adminOpenProfile(context, userId),
                    ),
                    adminActionButton(
                      label: 'Warn User',
                      icon: Icons.campaign_outlined,
                      style: AdminActionStyle.neutral,
                      loading: _warningUserIds.contains(userId),
                      onPressed: () => _warnUser(userId, name),
                    ),
                    if (!suspended)
                      adminActionButton(
                        label: 'Suspend User',
                        icon: Icons.block,
                        style: AdminActionStyle.destructive,
                        loading: _suspendingUserIds.contains(userId),
                        onPressed: () => _suspendUser(
                          userId: userId,
                          displayName: name,
                          warningCount: AdminService.asInt(rep['warningCount']),
                          reportCount: AdminService.asInt(rep['reportCount']),
                          violationCount:
                              AdminService.asInt(rep['bullyingViolationCount']),
                        ),
                      )
                    else
                      adminActionButton(
                        label: 'Unsuspend User',
                        icon: Icons.lock_open_outlined,
                        style: AdminActionStyle.primary,
                        loading: _suspendingUserIds.contains(userId),
                        onPressed: () => _unsuspendUser(userId, name),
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

class _SuspendDraft {
  final String category;
  final String reason;
  final String note;

  const _SuspendDraft({
    required this.category,
    required this.reason,
    required this.note,
  });
}

const List<String> _kSuspendCategories = [
  'Reported more than 3 times',
  'Repeated bullying comments',
  'Repeated bullying posts',
  'Multiple confirmed violations',
  'Ignored previous warnings',
  'Other',
];

class _SuspendReasonDialog extends StatefulWidget {
  final String displayName;

  const _SuspendReasonDialog({required this.displayName});

  @override
  State<_SuspendReasonDialog> createState() => _SuspendReasonDialogState();
}

class _SuspendReasonDialogState extends State<_SuspendReasonDialog> {
  String? _category;
  final TextEditingController _otherController = TextEditingController();
  final TextEditingController _noteController = TextEditingController();

  @override
  void dispose() {
    _otherController.dispose();
    _noteController.dispose();
    super.dispose();
  }

  void _submit() {
    final category = _category;
    if (category == null) {
      showAdminMessage(
        context,
        'Please select a suspension reason.',
        isError: true,
      );
      return;
    }

    final custom = _otherController.text.trim();
    if (category == 'Other' && custom.isEmpty) {
      showAdminMessage(
        context,
        'Please enter a custom reason for Other.',
        isError: true,
      );
      return;
    }

    final reason = category == 'Other' ? custom : category;
    Navigator.pop(
      context,
      _SuspendDraft(
        category: category,
        reason: reason,
        note: _noteController.text.trim(),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final isReportsReason = _category == 'Reported more than 3 times';
    final isOther = _category == 'Other';

    return AlertDialog(
      title: Text('Suspend ${widget.displayName}'),
      content: SizedBox(
        width: 420,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'Select a suspension reason',
                style: TextStyle(
                  fontWeight: FontWeight.w700,
                  color: adminInk,
                  fontSize: 13,
                ),
              ),
              const SizedBox(height: 10),
              ..._kSuspendCategories.map((label) {
                return RadioListTile<String>(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  value: label,
                  groupValue: _category,
                  title: Text(label, style: const TextStyle(fontSize: 13)),
                  onChanged: (value) => setState(() => _category = value),
                );
              }),
              if (isReportsReason) ...[
                const SizedBox(height: 8),
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: const Color(0xFFFFF7ED),
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: const Color(0xFFFDBA74)),
                  ),
                  child: const Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Icon(
                        Icons.warning_amber_rounded,
                        size: 18,
                        color: Color(0xFFD97706),
                      ),
                      SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          'Reports are not confirmed violations. '
                          'Review the evidence before suspension.',
                          style: TextStyle(
                            fontSize: 12,
                            height: 1.35,
                            color: Color(0xFF9A3412),
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
              if (isOther) ...[
                const SizedBox(height: 12),
                TextField(
                  controller: _otherController,
                  maxLines: 2,
                  decoration: const InputDecoration(
                    labelText: 'Custom reason (required)',
                    border: OutlineInputBorder(),
                  ),
                ),
              ],
              const SizedBox(height: 14),
              TextField(
                controller: _noteController,
                maxLines: 3,
                decoration: const InputDecoration(
                  labelText: 'Admin note (optional)',
                  hintText: 'Extra details for the moderation record',
                  border: OutlineInputBorder(),
                ),
              ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        ElevatedButton(
          onPressed: _submit,
          child: const Text('Continue'),
        ),
      ],
    );
  }
}

class _SuspendConfirmDialog extends StatelessWidget {
  final String displayName;
  final String reason;
  final String note;
  final int warningCount;
  final int reportCount;
  final int violationCount;

  const _SuspendConfirmDialog({
    required this.displayName,
    required this.reason,
    required this.note,
    required this.warningCount,
    required this.reportCount,
    required this.violationCount,
  });

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Confirm suspension'),
      content: SizedBox(
        width: 420,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'You are about to suspend $displayName.',
              style: const TextStyle(
                fontWeight: FontWeight.w700,
                color: adminInk,
              ),
            ),
            const SizedBox(height: 14),
            _confirmRow('User', displayName),
            _confirmRow('Reason', reason),
            if (note.isNotEmpty) _confirmRow('Admin note', note),
            _confirmRow('Warning count', '$warningCount'),
            _confirmRow('Report count', '$reportCount'),
            _confirmRow('Confirmed violations', '$violationCount'),
            const SizedBox(height: 10),
            const Text(
              'This does not delete the account. History is kept.',
              style: TextStyle(fontSize: 12, color: adminMuted),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context, false),
          child: const Text('Back'),
        ),
        ElevatedButton(
          style: ElevatedButton.styleFrom(
            backgroundColor: const Color(0xFFDC2626),
            foregroundColor: Colors.white,
          ),
          onPressed: () => Navigator.pop(context, true),
          child: const Text('Confirm Suspend'),
        ),
      ],
    );
  }

  Widget _confirmRow(String label, String value) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 140,
            child: Text(
              label,
              style: const TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w700,
                color: adminMuted,
              ),
            ),
          ),
          Expanded(
            child: Text(
              value,
              style: const TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w600,
                color: adminInk,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
