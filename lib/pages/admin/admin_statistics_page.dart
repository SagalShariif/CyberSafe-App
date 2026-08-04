import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';

import '../../services/admin_service.dart';
import '../../utils/media_helpers.dart';
import 'admin_flagged_comments_panel.dart';
import 'admin_reports_panel.dart';
import 'admin_shared.dart';

enum StatisticsSection { users, posts, comments, flagged, reports }

class AdminStatisticsPage extends StatefulWidget {
  const AdminStatisticsPage({super.key});

  @override
  State<AdminStatisticsPage> createState() => _AdminStatisticsPageState();
}

class _AdminStatisticsPageState extends State<AdminStatisticsPage> {
  Map<String, int>? _stats;
  bool _loadingStats = true;
  StatisticsSection? selectedStatisticsSection;
  final Set<StatisticsSection> _mountedSections = <StatisticsSection>{};

  Stream<QuerySnapshot<Map<String, dynamic>>>? _usersStream;
  Stream<QuerySnapshot<Map<String, dynamic>>>? _postsStream;
  Stream<QuerySnapshot<Map<String, dynamic>>>? _commentsStream;

  @override
  void initState() {
    super.initState();
    _loadStats();
    AdminService.debugLogAdminIdentity();
  }

  Future<void> _loadStats({bool showSpinner = false}) async {
    if (showSpinner && mounted) {
      setState(() => _loadingStats = true);
    }
    try {
      final stats = await AdminService.getStats();
      if (mounted) {
        setState(() {
          _stats = stats;
          _loadingStats = false;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() => _loadingStats = false);
        showAdminMessage(
          context,
          'Failed to load stats: $e',
          isError: true,
        );
      }
    }
  }

  void _selectSection(StatisticsSection section) {
    setState(() {
      if (selectedStatisticsSection == section) {
        selectedStatisticsSection = null;
        return;
      }
      selectedStatisticsSection = section;
      _mountedSections.add(section);
      switch (section) {
        case StatisticsSection.users:
          _usersStream ??= AdminService.statisticsUsersStream();
          break;
        case StatisticsSection.posts:
          _postsStream ??= AdminService.statisticsPostsStream();
          break;
        case StatisticsSection.comments:
          _commentsStream ??= AdminService.statisticsCommentsStream();
          break;
        case StatisticsSection.flagged:
        case StatisticsSection.reports:
          break;
      }
    });
  }

  String _sectionTitle(StatisticsSection section) {
    switch (section) {
      case StatisticsSection.users:
        return 'All Users';
      case StatisticsSection.posts:
        return 'All Posts';
      case StatisticsSection.comments:
        return 'All Comments';
      case StatisticsSection.flagged:
        return 'Flagged Comments';
      case StatisticsSection.reports:
        return 'User Reports';
    }
  }

  String _postTypeLabel(Map<String, dynamic> post) {
    final fileType = post['fileType']?.toString().toLowerCase() ?? '';
    final hasText = (post['text']?.toString().trim() ?? '').isNotEmpty;
    if (fileType == 'video') return hasText ? 'text + video' : 'video';
    if (fileType == 'image') return hasText ? 'text + image' : 'image';
    if (hasText) return 'text';
    return 'unknown';
  }

  String _mediaTypeLabel(Map<String, dynamic> post) {
    final fileType = post['fileType']?.toString().toLowerCase() ?? '';
    if (fileType == 'video') return 'video';
    if (fileType == 'image') return 'image';
    return 'none';
  }

  String _previewText(String? text, {int max = 120}) {
    final t = (text ?? '').trim().replaceAll(RegExp(r'\s+'), ' ');
    if (t.isEmpty) return '(no text)';
    if (t.length <= max) return t;
    return '${t.substring(0, max)}…';
  }

  @override
  Widget build(BuildContext context) {
    return AdminAuthShell(
      title: 'Statistics',
      child: LayoutBuilder(
        builder: (context, constraints) {
          final wide = constraints.maxWidth >= 900;
          return AdminPageScaffold(
            children: [
              Row(
                children: [
                  const Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Statistics',
                          style: TextStyle(
                            fontSize: 24,
                            fontWeight: FontWeight.w800,
                            color: adminInk,
                            letterSpacing: -0.3,
                          ),
                        ),
                        SizedBox(height: 4),
                        Text(
                          'Tap a card to explore related content below.',
                          style: TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w500,
                            color: adminMuted,
                          ),
                        ),
                      ],
                    ),
                  ),
                  OutlinedButton.icon(
                    onPressed: () => _loadStats(showSpinner: true),
                    icon: const Icon(Icons.refresh, size: 16),
                    label: const Text('Refresh'),
                    style: OutlinedButton.styleFrom(
                      foregroundColor: adminPrimary,
                      side: const BorderSide(color: adminPrimary),
                      visualDensity: VisualDensity.compact,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 18),
              AdminContentShell(
                children: [
                  LayoutBuilder(
                    builder: (context, inner) =>
                        _buildStatCards(inner.maxWidth),
                  ),
                  if (selectedStatisticsSection != null) ...[
                    const SizedBox(height: 22),
                    _buildDetailHeader(selectedStatisticsSection!),
                    const SizedBox(height: 12),
                  ],
                  _buildMountedDetails(wide: wide),
                ],
              ),
            ],
          );
        },
      ),
    );
  }

  Widget _buildStatCards(double maxWidth) {
    final users = _stats?['users'];
    final posts = _stats?['posts'];
    final comments = _stats?['comments'];
    final flagged = _stats?['flaggedComments'];
    final reports = _stats?['reports'];

    final cards = [
      _StatSelectCard(
        label: 'Users',
        value: users,
        loading: _loadingStats && users == null,
        icon: Icons.people_alt_rounded,
        accent: const Color(0xFF5548F5),
        background: const Color(0xFFF5F3FF),
        selected: selectedStatisticsSection == StatisticsSection.users,
        onTap: () => _selectSection(StatisticsSection.users),
      ),
      _StatSelectCard(
        label: 'Posts',
        value: posts,
        loading: _loadingStats && posts == null,
        icon: Icons.article_rounded,
        accent: const Color(0xFF0EA5E9),
        background: const Color(0xFFF0F9FF),
        selected: selectedStatisticsSection == StatisticsSection.posts,
        onTap: () => _selectSection(StatisticsSection.posts),
      ),
      _StatSelectCard(
        label: 'Comments',
        value: comments,
        loading: _loadingStats && comments == null,
        icon: Icons.chat_bubble_rounded,
        accent: const Color(0xFF10B981),
        background: const Color(0xFFECFDF5),
        selected: selectedStatisticsSection == StatisticsSection.comments,
        onTap: () => _selectSection(StatisticsSection.comments),
      ),
      _StatSelectCard(
        label: 'Flagged Comments',
        value: flagged,
        loading: _loadingStats && flagged == null,
        icon: Icons.flag_rounded,
        accent: const Color(0xFFF59E0B),
        background: const Color(0xFFFFF7ED),
        selected: selectedStatisticsSection == StatisticsSection.flagged,
        onTap: () => _selectSection(StatisticsSection.flagged),
      ),
      _StatSelectCard(
        label: 'Reports',
        value: reports,
        loading: _loadingStats && reports == null,
        icon: Icons.report_rounded,
        accent: const Color(0xFFEF4444),
        background: const Color(0xFFFFF1F2),
        selected: selectedStatisticsSection == StatisticsSection.reports,
        onTap: () => _selectSection(StatisticsSection.reports),
      ),
    ];

    final int columns;
    if (maxWidth >= 1100) {
      columns = 5;
    } else if (maxWidth >= 900) {
      columns = 3;
    } else if (maxWidth >= 600) {
      columns = 2;
    } else {
      columns = 1;
    }

    if (columns == 1) {
      return Column(
        children: [
          for (var i = 0; i < cards.length; i++) ...[
            if (i > 0) const SizedBox(height: 10),
            cards[i],
          ],
        ],
      );
    }

    final spacing = 12.0;
    final itemWidth = (maxWidth - spacing * (columns - 1)) / columns;
    return Wrap(
      spacing: spacing,
      runSpacing: spacing,
      children: cards
          .map((card) => SizedBox(width: itemWidth, child: card))
          .toList(),
    );
  }

  Widget _buildDetailHeader(StatisticsSection section) {
    return Row(
      children: [
        Container(
          width: 4,
          height: 22,
          decoration: BoxDecoration(
            color: adminPrimary,
            borderRadius: BorderRadius.circular(4),
          ),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: Text(
            _sectionTitle(section),
            style: const TextStyle(
              fontSize: 18,
              fontWeight: FontWeight.w800,
              color: adminInk,
              letterSpacing: -0.2,
            ),
          ),
        ),
        TextButton.icon(
          onPressed: () => setState(() => selectedStatisticsSection = null),
          icon: const Icon(Icons.close, size: 16),
          label: const Text('Close'),
          style: TextButton.styleFrom(foregroundColor: adminMuted),
        ),
      ],
    );
  }

  Widget _buildMountedDetails({required bool wide}) {
    if (_mountedSections.isEmpty) {
      return const SizedBox.shrink();
    }
    return AnimatedSize(
      duration: const Duration(milliseconds: 200),
      curve: Curves.easeOutCubic,
      alignment: Alignment.topCenter,
      child: Column(
        children: [
          for (final section in StatisticsSection.values)
            if (_mountedSections.contains(section))
              Visibility(
                visible: selectedStatisticsSection == section,
                maintainState: true,
                maintainAnimation: true,
                maintainSize: false,
                child: _buildDetailSection(section, wide: wide),
              ),
        ],
      ),
    );
  }

  Widget _buildDetailSection(
    StatisticsSection section, {
    required bool wide,
  }) {
    switch (section) {
      case StatisticsSection.users:
        return _buildUsersDetail(wide: wide);
      case StatisticsSection.posts:
        return _buildPostsDetail(wide: wide);
      case StatisticsSection.comments:
        return _buildCommentsDetail(wide: wide);
      case StatisticsSection.flagged:
        return AdminFlaggedCommentsPanel(wide: wide);
      case StatisticsSection.reports:
        return AdminReportsPanel(wide: wide);
    }
  }

  Widget _sectionLoading() {
    return const Padding(
      padding: EdgeInsets.symmetric(vertical: 28),
      child: Center(
        child: SizedBox(
          width: 28,
          height: 28,
          child: CircularProgressIndicator(strokeWidth: 2.5),
        ),
      ),
    );
  }

  Widget _buildUsersDetail({required bool wide}) {
    return StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
      stream: _usersStream,
      builder: (context, snapshot) {
        if (!snapshot.hasData &&
            snapshot.connectionState == ConnectionState.waiting) {
          return _sectionLoading();
        }
        if (snapshot.hasError) {
          return adminEmptyState(
            'Failed to load users: ${adminPermissionHint(snapshot.error!)}',
          );
        }
        final docs = snapshot.data?.docs ?? [];
        if (docs.isEmpty) return adminEmptyState('No users found');

        final cards = docs.map((doc) {
          final data = doc.data();
          final rep = AdminService.reputationFromData(data);
          final name = data['displayName']?.toString().trim().isNotEmpty == true
              ? data['displayName'].toString()
              : (data['name']?.toString().trim().isNotEmpty == true
                  ? data['name'].toString()
                  : 'User');
          final email = data['email']?.toString() ?? '';
          final avatar = profileImageProvider(
            profileImageUrl: data['profileImageUrl']?.toString(),
            profileImageBase64: data['profileImageBase64']?.toString(),
          );
          final rate = AdminService.asDouble(rep['bullyingRate']);
          final suspended = rep['isSuspended'] == true;

          return adminPanelCard(
            compact: true,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    CircleAvatar(
                      radius: 22,
                      backgroundColor: adminPrimary.withValues(alpha: 0.12),
                      backgroundImage: avatar,
                      child: avatar == null
                          ? Text(
                              userInitials(name),
                              style: const TextStyle(
                                color: adminPrimary,
                                fontWeight: FontWeight.w800,
                              ),
                            )
                          : null,
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: 14,
                              fontWeight: FontWeight.w800,
                              color: adminInk,
                            ),
                          ),
                          if (email.isNotEmpty)
                            Text(
                              email,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontSize: 12,
                                color: adminMuted,
                              ),
                            ),
                        ],
                      ),
                    ),
                    adminRiskChip('${rep['riskLevel']}'),
                  ],
                ),
                const SizedBox(height: 10),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    adminIconMetaChip(Icons.badge_outlined, 'ID', doc.id),
                    adminIconMetaChip(
                      Icons.warning_amber_outlined,
                      'Warnings',
                      '${rep['warningCount']}',
                    ),
                    adminIconMetaChip(
                      Icons.percent,
                      'Rate',
                      adminFormatRate(rate),
                    ),
                    adminIconMetaChip(
                      Icons.shield_outlined,
                      'Status',
                      suspended ? 'Suspended' : 'Active',
                      valueColor: suspended ? Colors.red : Colors.green,
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                const Divider(height: 1, color: adminBorder),
                const SizedBox(height: 10),
                adminActionButton(
                  label: 'Open Profile',
                  icon: Icons.person_outline,
                  style: AdminActionStyle.primary,
                  onPressed: () => adminOpenProfile(context, doc.id),
                ),
              ],
            ),
          );
        }).toList();

        return adminResponsiveCardGrid(
          wide: wide,
          useModerationBreakpoints: true,
          children: cards,
        );
      },
    );
  }

  Widget _buildPostsDetail({required bool wide}) {
    return StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
      stream: _postsStream,
      builder: (context, snapshot) {
        if (!snapshot.hasData &&
            snapshot.connectionState == ConnectionState.waiting) {
          return _sectionLoading();
        }
        if (snapshot.hasError) {
          return adminEmptyState('Failed to load posts: ${snapshot.error}');
        }
        final docs = snapshot.data?.docs ?? [];
        if (docs.isEmpty) return adminEmptyState('No posts found');

        final cards = docs.map((doc) {
          final data = doc.data();
          final author = data['userName']?.toString().trim().isNotEmpty == true
              ? data['userName'].toString()
              : (data['userId']?.toString() ?? 'Unknown');
          final userId = data['userId']?.toString() ?? '';
          final postType = _postTypeLabel(data);
          final mediaType = _mediaTypeLabel(data);

          return adminPanelCard(
            compact: true,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  _previewText(data['text']?.toString()),
                  maxLines: 3,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 13,
                    height: 1.35,
                    fontWeight: FontWeight.w600,
                    color: adminInk,
                  ),
                ),
                const SizedBox(height: 10),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    adminIconMetaChip(
                      Icons.person_outline,
                      'Author',
                      author,
                    ),
                    adminIconMetaChip(
                      Icons.tag,
                      'Post ID',
                      doc.id,
                    ),
                    adminIconMetaChip(
                      Icons.category_outlined,
                      'Type',
                      postType,
                    ),
                    adminIconMetaChip(
                      Icons.perm_media_outlined,
                      'Media',
                      mediaType,
                    ),
                    adminIconMetaChip(
                      Icons.schedule,
                      'Date',
                      adminFormatTime(data['createdAt']),
                    ),
                    if (userId.isNotEmpty)
                      adminIconMetaChip(
                        Icons.badge_outlined,
                        'User ID',
                        userId,
                      ),
                  ],
                ),
                const SizedBox(height: 10),
                const Divider(height: 1, color: adminBorder),
                const SizedBox(height: 10),
                adminActionButton(
                  label: 'Open Post',
                  icon: Icons.open_in_new,
                  style: AdminActionStyle.primary,
                  onPressed: () => adminOpenPostSheet(context, doc.id),
                ),
              ],
            ),
          );
        }).toList();

        return adminResponsiveCardGrid(
          wide: wide,
          useModerationBreakpoints: true,
          children: cards,
        );
      },
    );
  }

  Widget _buildCommentsDetail({required bool wide}) {
    return StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
      stream: _commentsStream,
      builder: (context, snapshot) {
        if (!snapshot.hasData &&
            snapshot.connectionState == ConnectionState.waiting) {
          return _sectionLoading();
        }
        if (snapshot.hasError) {
          return adminEmptyState(
            'Failed to load comments: ${snapshot.error}',
          );
        }
        final docs = snapshot.data?.docs ?? [];
        if (docs.isEmpty) return adminEmptyState('No comments found');

        final cards = docs.map((doc) {
          final data = doc.data();
          final raw = data['text']?.toString() ?? '';
          final isBullying = data['isBullying'] == true;
          final censoredStored = data['censoredText']?.toString().trim();
          final preview = isBullying
              ? ((censoredStored != null && censoredStored.isNotEmpty)
                  ? censoredStored
                  : AdminService.censorText(raw))
              : _previewText(raw);
          final author = data['userName']?.toString().trim().isNotEmpty == true
              ? data['userName'].toString()
              : (data['userId']?.toString() ?? 'Unknown');
          final userId = data['userId']?.toString() ?? '';
          final postId = data['postId']?.toString();
          final prediction = data['prediction']?.toString() ??
              (isBullying ? 'bullying' : 'safe');
          final confidence = data['confidence'];

          return adminPanelCard(
            compact: true,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(
                      child: Text(
                        preview.isEmpty ? '(no preview)' : preview,
                        style: const TextStyle(
                          fontSize: 13,
                          height: 1.35,
                          fontWeight: FontWeight.w600,
                          color: adminInk,
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    adminStatusChip(
                      label: isBullying ? 'Bullying' : 'Safe',
                      color: isBullying ? Colors.red : Colors.green,
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    adminIconMetaChip(
                      Icons.person_outline,
                      'Author',
                      author,
                    ),
                    if (postId != null)
                      adminIconMetaChip(
                        Icons.article_outlined,
                        'Post',
                        postId,
                      ),
                    adminIconMetaChip(
                      Icons.psychology_outlined,
                      'Prediction',
                      prediction,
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
                      Icons.gavel_outlined,
                      'Bullying',
                      isBullying ? 'Yes' : 'No',
                      valueColor: isBullying ? Colors.red : Colors.green,
                    ),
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
                    if (userId.isNotEmpty)
                      adminActionButton(
                        label: 'Open Profile',
                        icon: Icons.person_outline,
                        style: AdminActionStyle.primary,
                        onPressed: () => adminOpenProfile(context, userId),
                      ),
                  ],
                ),
              ],
            ),
          );
        }).toList();

        return adminResponsiveCardGrid(
          wide: wide,
          useModerationBreakpoints: true,
          children: cards,
        );
      },
    );
  }
}

class _StatSelectCard extends StatefulWidget {
  final String label;
  final int? value;
  final bool loading;
  final IconData icon;
  final Color accent;
  final Color background;
  final bool selected;
  final VoidCallback onTap;

  const _StatSelectCard({
    required this.label,
    required this.value,
    required this.loading,
    required this.icon,
    required this.accent,
    required this.background,
    required this.selected,
    required this.onTap,
  });

  @override
  State<_StatSelectCard> createState() => _StatSelectCardState();
}

class _StatSelectCardState extends State<_StatSelectCard>
    with SingleTickerProviderStateMixin {
  late final AnimationController _hoverController = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 200),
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
          final selectedBoost = widget.selected ? 1.0 : t;
          return Transform.translate(
            offset: Offset(0, -3 * selectedBoost),
            child: Material(
              color: Colors.transparent,
              child: InkWell(
                onTap: widget.onTap,
                borderRadius: BorderRadius.circular(16),
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 200),
                  curve: Curves.easeOutCubic,
                  width: double.infinity,
                  padding: const EdgeInsets.fromLTRB(14, 14, 14, 12),
                  decoration: BoxDecoration(
                    color: widget.background,
                    borderRadius: BorderRadius.circular(16),
                    border: Border.all(
                      color: widget.selected
                          ? widget.accent
                          : widget.accent.withValues(alpha: 0.28),
                      width: widget.selected ? 2 : 1,
                    ),
                    boxShadow: [
                      BoxShadow(
                        color: widget.accent.withValues(
                          alpha: widget.selected
                              ? 0.22
                              : 0.08 + (0.12 * t),
                        ),
                        blurRadius: widget.selected ? 16 : 10 + (6 * t),
                        offset: Offset(0, widget.selected ? 6 : 3 + (3 * t)),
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
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              children: [
                Container(
                  width: 36,
                  height: 36,
                  decoration: BoxDecoration(
                    color: widget.accent.withValues(alpha: 0.14),
                    borderRadius: BorderRadius.circular(11),
                  ),
                  child: Icon(widget.icon, color: widget.accent, size: 18),
                ),
                const Spacer(),
                if (widget.selected)
                  Icon(
                    Icons.check_circle_rounded,
                    size: 18,
                    color: widget.accent,
                  ),
              ],
            ),
            const SizedBox(height: 12),
            if (widget.loading)
              SizedBox(
                width: 18,
                height: 18,
                child: CircularProgressIndicator(
                  strokeWidth: 2,
                  color: widget.accent,
                ),
              )
            else
              Text(
                '${widget.value ?? 0}',
                style: TextStyle(
                  fontSize: 22,
                  fontWeight: FontWeight.w800,
                  color: adminInk,
                  height: 1.05,
                  letterSpacing: -0.4,
                ),
              ),
            const SizedBox(height: 4),
            Text(
              widget.label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w700,
                color: widget.selected ? widget.accent : adminMuted,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
