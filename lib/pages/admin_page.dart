import 'package:flutter/material.dart';
import 'package:firebase_auth/firebase_auth.dart';

import '../services/admin_service.dart';
import '../widgets/responsive_app_shell.dart';
import 'admin/admin_shared.dart';

/// Admin hub — four large containers that open detail pages.
class AdminPage extends StatefulWidget {
  const AdminPage({super.key});

  @override
  State<AdminPage> createState() => _AdminPageState();
}

class _AdminPageState extends State<AdminPage> {
  Map<String, int>? _stats;
  bool _loadingStats = true;

  Stream<bool>? _isAdminStream;
  String? _boundUid;

  @override
  void initState() {
    super.initState();
    _loadStats();
  }

  void _ensureStreams(String uid) {
    if (_boundUid == uid && _isAdminStream != null) return;
    _boundUid = uid;
    _isAdminStream = AdminService.isAdminStream(uid);
  }

  Future<void> _loadStats() async {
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

  void _open(String route) {
    Navigator.of(context).pushNamed(route);
  }

  @override
  Widget build(BuildContext context) {
    final user = FirebaseAuth.instance.currentUser;
    if (user == null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!context.mounted) return;
        Navigator.pushReplacementNamed(context, '/login');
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
            activeRoute: '/admin',
            title: 'Admin',
            child: Center(
              child: Text(
                'Access denied. Admin privileges required.',
                style: TextStyle(color: adminMuted, fontSize: 16),
              ),
            ),
          );
        }

        final users = _stats?['users'];
        final posts = _stats?['posts'];
        final comments = _stats?['comments'];
        final flagged = _stats?['flaggedComments'];
        final reports = _stats?['reports'];

        return ResponsiveAppShell(
          activeRoute: '/admin',
          title: 'Admin Dashboard',
          backgroundColor: adminPageBg,
          child: SingleChildScrollView(
            padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 22),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'Admin Dashboard',
                  style: TextStyle(
                    fontSize: 26,
                    fontWeight: FontWeight.w800,
                    color: adminInk,
                    letterSpacing: -0.4,
                  ),
                ),
                const SizedBox(height: 6),
                const Text(
                  'Choose a section to review moderation data and take action.',
                  style: TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w500,
                    color: adminMuted,
                  ),
                ),
                const SizedBox(height: 22),
                if (_loadingStats && _stats == null)
                  const Padding(
                    padding: EdgeInsets.symmetric(vertical: 48),
                    child: Center(child: CircularProgressIndicator()),
                  )
                else
                  adminLandingGrid(
                    children: [
                      AdminLandingCard(
                        icon: Icons.insights_rounded,
                        title: 'Statistics',
                        accent: const Color(0xFF5548F5),
                        background: const Color(0xFFF5F3FF),
                        metrics: [
                          AdminMetric(
                            label: 'Users',
                            value: '${users ?? 0}',
                          ),
                          AdminMetric(
                            label: 'Posts',
                            value: '${posts ?? 0}',
                          ),
                          AdminMetric(
                            label: 'Comments',
                            value: '${comments ?? 0}',
                          ),
                        ],
                        onTap: () => _open('/admin/statistics'),
                      ),
                      AdminLandingCard(
                        icon: Icons.priority_high_rounded,
                        title: 'High-Risk Users',
                        accent: const Color(0xFFEF4444),
                        background: const Color(0xFFFFF1F2),
                        summary:
                            'Review users with elevated violations, warnings, or suspension status.',
                        onTap: () => _open('/admin/high-risk-users'),
                      ),
                      AdminLandingCard(
                        icon: Icons.flag_rounded,
                        title: 'Flagged Comments',
                        accent: const Color(0xFFF59E0B),
                        background: const Color(0xFFFFF7ED),
                        metrics: [
                          AdminMetric(
                            label: 'Flagged',
                            value: '${flagged ?? 0}',
                          ),
                        ],
                        onTap: () => _open('/admin/flagged-comments'),
                      ),
                      AdminLandingCard(
                        icon: Icons.report_rounded,
                        title: 'User Reports',
                        accent: const Color(0xFF0EA5E9),
                        background: const Color(0xFFF0F9FF),
                        metrics: [
                          AdminMetric(
                            label: 'Reports',
                            value: '${reports ?? 0}',
                          ),
                        ],
                        onTap: () => _open('/admin/reports'),
                      ),
                    ],
                  ),
              ],
            ),
          ),
        );
      },
    );
  }
}
