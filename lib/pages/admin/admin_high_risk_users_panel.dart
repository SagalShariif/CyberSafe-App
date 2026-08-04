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

  Future<void> _suspendUser(String userId, String displayName) async {
    if (_suspendingUserIds.contains(userId) ||
        _warningUserIds.contains(userId)) {
      return;
    }
    final controller = TextEditingController();
    final reason = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Suspend $displayName'),
        content: TextField(
          controller: controller,
          maxLines: 3,
          decoration: const InputDecoration(
            labelText: 'Suspension reason',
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
            child: const Text('Suspend'),
          ),
        ],
      ),
    );
    if (reason == null) return;
    if (!mounted) return;
    if (reason.isEmpty) {
      showAdminMessage(
        context,
        'Suspension reason is required.',
        isError: true,
      );
      return;
    }
    setState(() => _suspendingUserIds.add(userId));
    try {
      await AdminService.suspendUser(userId: userId, reason: reason);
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
                        onPressed: () => _suspendUser(userId, name),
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
