import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';

import '../../services/admin_service.dart';
import '../../theme/app_theme.dart';
import '../../widgets/post_card.dart';
import '../../widgets/responsive_app_shell.dart';
import '../profile_page.dart';

// ── Shared colors ────────────────────────────────────────────────────────────

const Color adminInk = Color(0xFF0F172A);
const Color adminMuted = Color(0xFF64748B);
const Color adminBorder = Color(0xFFE2E8F0);
const Color adminPrimary = AppTheme.seedColor;
const Color adminPageBg = Color(0xFFF8FAFC);

// ── Action style ─────────────────────────────────────────────────────────────

enum AdminActionStyle { primary, neutral, destructive }

// ── Auth + isAdmin shell ─────────────────────────────────────────────────────

/// Gates the page behind Firebase auth + [AdminService.isAdminStream], then
/// wraps content in [ResponsiveAppShell] with `activeRoute: '/admin'`.
class AdminAuthShell extends StatefulWidget {
  final String title;
  final Widget child;

  const AdminAuthShell({
    super.key,
    required this.title,
    required this.child,
  });

  @override
  State<AdminAuthShell> createState() => _AdminAuthShellState();
}

class _AdminAuthShellState extends State<AdminAuthShell> {
  bool _loggedAdminAuth = false;

  @override
  Widget build(BuildContext context) {
    final user = FirebaseAuth.instance.currentUser;
    if (user == null) {
      Future.microtask(() {
        if (!context.mounted) return;
        Navigator.pushReplacementNamed(context, '/login');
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

        if (!_loggedAdminAuth) {
          _loggedAdminAuth = true;
          AdminService.debugLogAdminIdentity();
        }

        return ResponsiveAppShell(
          activeRoute: '/admin',
          title: widget.title,
          backgroundColor: adminPageBg,
          child: widget.child,
        );
      },
    );
  }
}

// ── Back bar ─────────────────────────────────────────────────────────────────

class AdminBackToDashboardBar extends StatelessWidget {
  const AdminBackToDashboardBar({super.key});

  @override
  Widget build(BuildContext context) {
    return Align(
      alignment: Alignment.centerLeft,
      child: TextButton.icon(
        onPressed: () {
          final nav = Navigator.of(context);
          var landed = false;
          nav.popUntil((route) {
            if (route.settings.name == '/admin') {
              landed = true;
              return true;
            }
            return route.isFirst;
          });
          if (!landed) {
            nav.pushReplacementNamed('/admin');
          }
        },
        icon: const Icon(Icons.arrow_back, size: 18),
        label: const Text('Back to Admin Dashboard'),
        style: TextButton.styleFrom(
          foregroundColor: adminPrimary,
          visualDensity: VisualDensity.compact,
        ),
      ),
    );
  }
}

/// Scrollable page body with standard padding used by admin subpages.
class AdminPageScaffold extends StatelessWidget {
  final List<Widget> children;
  final bool showBackBar;

  const AdminPageScaffold({
    super.key,
    required this.children,
    this.showBackBar = true,
  });

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final wide = constraints.maxWidth >= 900;
        return SingleChildScrollView(
          padding: EdgeInsets.symmetric(
            horizontal: wide ? 28 : 16,
            vertical: 20,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (showBackBar) ...[
                const AdminBackToDashboardBar(),
                const SizedBox(height: 8),
              ],
              ...children,
            ],
          ),
        );
      },
    );
  }
}

/// Large rounded white panel used on admin detail pages.
class AdminContentShell extends StatelessWidget {
  final List<Widget> children;

  const AdminContentShell({super.key, required this.children});

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(18, 18, 18, 20),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: adminBorder),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.04),
            blurRadius: 14,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: children,
      ),
    );
  }
}

// ── Format / message helpers ─────────────────────────────────────────────────

void showAdminMessage(
  BuildContext context,
  String message, {
  bool isError = false,
}) {
  ScaffoldMessenger.of(context).showSnackBar(
    SnackBar(
      content: Text(message),
      backgroundColor: isError ? Colors.red.shade700 : null,
    ),
  );
}

String adminPermissionHint(Object error) {
  final text = error.toString();
  if (text.contains('permission-denied') ||
      text.contains('PERMISSION_DENIED')) {
    return '$error\n\n'
        'Likely cause: local firestore.rules are not deployed yet, '
        'or users/{uid}.isAdmin is not true for this account. '
        'Check debug console for AdminAuth logs.';
  }
  return text;
}

String adminFormatTime(dynamic timestamp) {
  if (timestamp is! Timestamp) return 'Unknown';
  final date = timestamp.toDate();
  return '${date.day}/${date.month}/${date.year} '
      '${date.hour}:${date.minute.toString().padLeft(2, '0')}';
}

String adminFormatRate(double rate) {
  return '${(rate * 100).toStringAsFixed(1)}%';
}

String adminFormatConfidence(dynamic confidence) {
  if (confidence == null) return 'N/A';
  if (confidence is num) {
    final value = confidence.toDouble();
    if (value <= 1) return '${(value * 100).toStringAsFixed(0)}%';
    return '${value.toStringAsFixed(0)}%';
  }
  return confidence.toString();
}

Future<void> adminOpenProfile(BuildContext context, String userId) async {
  if (userId.isEmpty || userId == 'Unknown') return;
  await Navigator.push(
    context,
    MaterialPageRoute(builder: (_) => ProfilePage(userId: userId)),
  );
}

Future<void> adminOpenPostSheet(BuildContext context, String postId) async {
  await showModalBottomSheet(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.white,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
    ),
    builder: (ctx) => FutureBuilder<DocumentSnapshot>(
      future: FirebaseFirestore.instance.collection('posts').doc(postId).get(),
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
            child: Center(child: Text('Post not found')),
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

// ── Layout grids ─────────────────────────────────────────────────────────────

Widget adminResponsiveCardGrid({
  required bool wide,
  required List<Widget> children,
  double minWidth = 320,
  bool useModerationBreakpoints = false,
}) {
  return LayoutBuilder(
    builder: (context, constraints) {
      final maxW = constraints.maxWidth;
      final int columns;
      if (useModerationBreakpoints) {
        if (maxW >= 900) {
          columns = 3;
        } else if (maxW >= 600) {
          columns = 2;
        } else {
          columns = 1;
        }
      } else {
        columns = wide ? (maxW / (minWidth + 12)).floor().clamp(1, 3) : 1;
      }
      if (columns <= 1) {
        return Column(
          children: [
            for (var i = 0; i < children.length; i++) ...[
              if (i > 0) const SizedBox(height: 10),
              children[i],
            ],
          ],
        );
      }
      final itemWidth = (maxW - 12 * (columns - 1)) / columns;
      return Wrap(
        spacing: 12,
        runSpacing: 12,
        children: children
            .map((child) => SizedBox(width: itemWidth, child: child))
            .toList(),
      );
    },
  );
}

/// 2×2 on desktop/tablet (≥700), 1 column on mobile — for landing cards.
Widget adminLandingGrid({required List<Widget> children}) {
  return LayoutBuilder(
    builder: (context, constraints) {
      final maxW = constraints.maxWidth;
      final columns = maxW >= 700 ? 2 : 1;
      if (columns <= 1) {
        return Column(
          children: [
            for (var i = 0; i < children.length; i++) ...[
              if (i > 0) const SizedBox(height: 14),
              children[i],
            ],
          ],
        );
      }
      const spacing = 16.0;
      final itemWidth = (maxW - spacing) / 2;
      return Wrap(
        spacing: spacing,
        runSpacing: spacing,
        children: children
            .map((child) => SizedBox(width: itemWidth, child: child))
            .toList(),
      );
    },
  );
}

// ── Empty / stat / chips / buttons ───────────────────────────────────────────

Widget adminEmptyState(String message) {
  return Container(
    width: double.infinity,
    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 18),
    decoration: BoxDecoration(
      color: Colors.white,
      borderRadius: BorderRadius.circular(16),
      border: Border.all(color: adminBorder),
    ),
    child: Text(
      message,
      style: const TextStyle(color: adminMuted, fontSize: 13),
    ),
  );
}

Widget adminStatCard(String label, int value, IconData icon, {Color? color}) {
  final accent = color ?? adminPrimary;
  return Container(
    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
    decoration: BoxDecoration(
      color: const Color(0xFFF5F3FF),
      borderRadius: BorderRadius.circular(16),
      border: Border.all(color: accent.withValues(alpha: 0.35)),
      boxShadow: [
        BoxShadow(
          color: Colors.black.withValues(alpha: 0.04),
          blurRadius: 8,
          offset: const Offset(0, 2),
        ),
      ],
    ),
    child: Row(
      children: [
        Container(
          width: 36,
          height: 36,
          decoration: BoxDecoration(
            color: accent.withValues(alpha: 0.12),
            borderRadius: BorderRadius.circular(10),
          ),
          child: Icon(icon, color: accent, size: 18),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                value.toString(),
                style: const TextStyle(
                  fontSize: 20,
                  fontWeight: FontWeight.w800,
                  color: adminInk,
                  height: 1.1,
                ),
              ),
              Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  color: adminMuted,
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ),
        ),
      ],
    ),
  );
}

Widget adminStatusChip({required String label, required Color color}) {
  return Container(
    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
    decoration: BoxDecoration(
      color: color.withValues(alpha: 0.12),
      borderRadius: BorderRadius.circular(999),
      border: Border.all(color: color.withValues(alpha: 0.35)),
    ),
    child: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(Icons.circle, size: 7, color: color),
        const SizedBox(width: 5),
        Text(
          label,
          style: TextStyle(
            color: color,
            fontWeight: FontWeight.w700,
            fontSize: 11,
          ),
        ),
      ],
    ),
  );
}

Widget adminRiskChip(String level) {
  final Color color;
  switch (level) {
    case 'High':
      color = Colors.red;
      break;
    case 'Medium':
      color = Colors.orange;
      break;
    default:
      color = Colors.green;
  }
  return adminStatusChip(label: level, color: color);
}

Widget adminModerationStatusChip(String status) {
  final normalized = status.toLowerCase();
  Color color;
  String label;
  switch (normalized) {
    case 'confirmed':
    case 'revealed':
      color = const Color(0xFF16A34A);
      label = normalized == 'revealed' ? 'Revealed' : 'Confirmed';
      break;
    case 'dismissed':
      color = const Color(0xFF64748B);
      label = 'Dismissed';
      break;
    default:
      color = const Color(0xFFD97706);
      label = 'Pending';
  }
  return adminStatusChip(label: label, color: color);
}

Widget adminIconMetaChip(
  IconData icon,
  String label,
  String value, {
  Color? valueColor,
}) {
  return Container(
    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
    decoration: BoxDecoration(
      color: const Color(0xFFF8FAFC),
      borderRadius: BorderRadius.circular(8),
      border: Border.all(color: adminBorder),
    ),
    child: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icon, size: 13, color: adminMuted),
        const SizedBox(width: 5),
        Text(
          '$label: ',
          style: const TextStyle(
            color: adminMuted,
            fontSize: 11,
            fontWeight: FontWeight.w600,
          ),
        ),
        ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 160),
          child: Text(
            value,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              color: valueColor ?? adminInk,
              fontSize: 11,
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
      ],
    ),
  );
}

Widget adminActionButton({
  required String label,
  required IconData icon,
  required AdminActionStyle style,
  required VoidCallback onPressed,
  bool loading = false,
}) {
  final Color foreground;
  final Color borderColor;
  final Color background;
  switch (style) {
    case AdminActionStyle.destructive:
      foreground = const Color(0xFFDC2626);
      borderColor = const Color(0xFFFECACA);
      background = const Color(0xFFFFF1F2);
      break;
    case AdminActionStyle.primary:
      foreground = adminPrimary;
      borderColor = adminPrimary.withValues(alpha: 0.35);
      background = adminPrimary.withValues(alpha: 0.06);
      break;
    case AdminActionStyle.neutral:
      foreground = adminMuted;
      borderColor = adminBorder;
      background = Colors.white;
      break;
  }

  return _HoverActionButton(
    label: label,
    icon: icon,
    foreground: foreground,
    borderColor: borderColor,
    background: background,
    loading: loading,
    onPressed: loading ? null : onPressed,
  );
}

Widget adminPanelCard({
  required Widget child,
  String status = 'pending',
  bool compact = false,
}) {
  debugPrint('[AdminDebug] panelCard status=$status compact=$compact');
  final pad = compact
      ? const EdgeInsets.fromLTRB(11, 9, 11, 9)
      : const EdgeInsets.fromLTRB(14, 12, 14, 12);
  return _ModerationHoverCard(
    padding: pad,
    borderColor: adminBorder,
    child: child,
  );
}

// ── Landing menu card ────────────────────────────────────────────────────────

class AdminMetric {
  final String label;
  final String value;

  const AdminMetric({required this.label, required this.value});
}

class AdminLandingCard extends StatefulWidget {
  final IconData icon;
  final String title;
  final String? summary;
  final List<AdminMetric>? metrics;
  final Color accent;
  final Color background;
  final VoidCallback onTap;

  const AdminLandingCard({
    super.key,
    required this.icon,
    required this.title,
    this.summary,
    this.metrics,
    required this.accent,
    required this.background,
    required this.onTap,
  });

  @override
  State<AdminLandingCard> createState() => _AdminLandingCardState();
}

class _AdminLandingCardState extends State<AdminLandingCard>
    with SingleTickerProviderStateMixin {
  late final AnimationController _hoverController = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 200),
  );
  late final Animation<double> _lift =
      Tween<double>(begin: 0, end: -4).animate(
    CurvedAnimation(parent: _hoverController, curve: Curves.easeOutCubic),
  );

  @override
  void dispose() {
    _hoverController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => _hoverController.forward(),
      onExit: (_) => _hoverController.reverse(),
      child: AnimatedBuilder(
        animation: _hoverController,
        builder: (context, child) {
          final t = _hoverController.value;
          return Transform.translate(
            offset: Offset(0, _lift.value),
            child: Material(
              color: Colors.transparent,
              child: InkWell(
                onTap: widget.onTap,
                borderRadius: BorderRadius.circular(20),
                child: Container(
                  width: double.infinity,
                  constraints: const BoxConstraints(minHeight: 168),
                  padding: const EdgeInsets.fromLTRB(22, 22, 22, 20),
                  decoration: BoxDecoration(
                    color: widget.background,
                    borderRadius: BorderRadius.circular(20),
                    border: Border.all(
                      color: widget.accent.withValues(alpha: 0.28),
                    ),
                    boxShadow: [
                      BoxShadow(
                        color: widget.accent.withValues(
                          alpha: 0.10 + (0.14 * t),
                        ),
                        blurRadius: 12 + (10 * t),
                        offset: Offset(0, 4 + (4 * t)),
                      ),
                    ],
                  ),
                  child: child,
                ),
              ),
            ),
          );
        },
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Container(
                  width: 48,
                  height: 48,
                  decoration: BoxDecoration(
                    color: widget.accent.withValues(alpha: 0.14),
                    borderRadius: BorderRadius.circular(14),
                  ),
                  child: Icon(widget.icon, color: widget.accent, size: 24),
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Text(
                    widget.title,
                    style: const TextStyle(
                      fontSize: 18,
                      fontWeight: FontWeight.w800,
                      color: adminInk,
                      letterSpacing: -0.2,
                    ),
                  ),
                ),
                Icon(
                  Icons.arrow_forward_rounded,
                  color: widget.accent,
                  size: 22,
                ),
              ],
            ),
            const SizedBox(height: 16),
            if (widget.metrics != null && widget.metrics!.isNotEmpty)
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: widget.metrics!
                    .map(
                      (m) => Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 6,
                        ),
                        decoration: BoxDecoration(
                          color: Colors.white.withValues(alpha: 0.72),
                          borderRadius: BorderRadius.circular(999),
                          border: Border.all(
                            color: widget.accent.withValues(alpha: 0.18),
                          ),
                        ),
                        child: Text.rich(
                          TextSpan(
                            children: [
                              TextSpan(
                                text: '${m.label}: ',
                                style: TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w600,
                                  color: adminMuted,
                                ),
                              ),
                              TextSpan(
                                text: m.value,
                                style: TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w800,
                                  color: widget.accent,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    )
                    .toList(),
              )
            else
              Text(
                widget.summary ?? '',
                maxLines: 3,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontSize: 13,
                  height: 1.4,
                  fontWeight: FontWeight.w600,
                  color: adminMuted,
                ),
              ),
            const SizedBox(height: 14),
            Text(
              'View details',
              style: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w700,
                color: widget.accent,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

// ── Private hover widgets ────────────────────────────────────────────────────

class _ModerationHoverCard extends StatefulWidget {
  final Widget child;
  final EdgeInsets padding;
  final Color borderColor;

  const _ModerationHoverCard({
    required this.child,
    required this.padding,
    required this.borderColor,
  });

  @override
  State<_ModerationHoverCard> createState() => _ModerationHoverCardState();
}

class _ModerationHoverCardState extends State<_ModerationHoverCard>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 200),
  );
  late final Animation<double> _lift = Tween<double>(begin: 0, end: -4).animate(
    CurvedAnimation(parent: _controller, curve: Curves.easeOutCubic),
  );

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return MouseRegion(
      onEnter: (_) => _controller.forward(),
      onExit: (_) => _controller.reverse(),
      child: AnimatedBuilder(
        animation: _controller,
        builder: (context, child) {
          final t = _controller.value;
          return Transform.translate(
            offset: Offset(0, _lift.value),
            child: Container(
              width: double.infinity,
              padding: widget.padding,
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: widget.borderColor),
                boxShadow: [
                  BoxShadow(
                    color: Colors.black.withValues(alpha: 0.03 + (0.07 * t)),
                    blurRadius: 8 + (8 * t),
                    offset: Offset(0, 2 + (4 * t)),
                  ),
                ],
              ),
              child: child,
            ),
          );
        },
        child: widget.child,
      ),
    );
  }
}

class _HoverActionButton extends StatefulWidget {
  final String label;
  final IconData icon;
  final Color foreground;
  final Color borderColor;
  final Color background;
  final VoidCallback? onPressed;
  final bool loading;

  const _HoverActionButton({
    required this.label,
    required this.icon,
    required this.foreground,
    required this.borderColor,
    required this.background,
    required this.onPressed,
    this.loading = false,
  });

  @override
  State<_HoverActionButton> createState() => _HoverActionButtonState();
}

class _HoverActionButtonState extends State<_HoverActionButton> {
  bool _hovering = false;

  @override
  Widget build(BuildContext context) {
    final disabled = widget.onPressed == null || widget.loading;
    return MouseRegion(
      onEnter: (_) {
        if (!disabled) setState(() => _hovering = true);
      },
      onExit: (_) => setState(() => _hovering = false),
      child: AnimatedScale(
        scale: !disabled && _hovering ? 1.03 : 1.0,
        duration: const Duration(milliseconds: 160),
        curve: Curves.easeOut,
        child: OutlinedButton.icon(
          onPressed: disabled ? null : widget.onPressed,
          icon: widget.loading
              ? SizedBox(
                  width: 14,
                  height: 14,
                  child: CircularProgressIndicator(
                    strokeWidth: 2,
                    color: widget.foreground,
                  ),
                )
              : Icon(widget.icon, size: 14),
          label: Text(widget.label),
          style: OutlinedButton.styleFrom(
            foregroundColor: widget.foreground,
            backgroundColor: _hovering && !disabled
                ? Color.alphaBlend(
                    widget.foreground.withValues(alpha: 0.08),
                    widget.background,
                  )
                : widget.background,
            side: BorderSide(color: widget.borderColor),
            padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 7),
            visualDensity: VisualDensity.compact,
            textStyle: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(8),
            ),
          ),
        ),
      ),
    );
  }
}
