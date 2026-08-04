import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';

import '../services/admin_service.dart';
import '../services/user_service.dart';
import '../widgets/responsive_app_shell.dart';

class SafetyWarningsPage extends StatefulWidget {
  const SafetyWarningsPage({super.key});

  @override
  State<SafetyWarningsPage> createState() => _SafetyWarningsPageState();
}

class _SafetyWarningsPageState extends State<SafetyWarningsPage> {
  StreamSubscription<DocumentSnapshot<Map<String, dynamic>>>? _userSub;
  StreamSubscription<QuerySnapshot<Map<String, dynamic>>>? _warningsSub;

  Map<String, dynamic>? _userData;
  List<QueryDocumentSnapshot<Map<String, dynamic>>> _warnings = [];
  List<_ViolationItem> _violations = [];

  bool _userLoading = true;
  bool _warningsLoading = true;
  bool _violationsLoading = true;

  String? _userError;
  String? _warningsError;
  String? _violationsError;

  bool _markedRead = false;
  String? _lastViolationIdsKey;
  bool _violationsLoadStarted = false;

  static const _loadTimeout = Duration(seconds: 12);

  @override
  void initState() {
    super.initState();
    final userId = FirebaseAuth.instance.currentUser?.uid;
    if (userId == null) return;
    _startIndependentLoads(userId);
  }

  void _startIndependentLoads(String userId) {
    _userSub = UserService.userStream(userId).listen(
      (snap) {
        if (!mounted) return;
        setState(() {
          _userData = snap.data();
          _userLoading = false;
          _userError = null;
        });
        unawaited(_loadViolationsFromUserDoc(userId, snap.data()));
      },
      onError: (Object e) {
        if (!mounted) return;
        setState(() {
          _userLoading = false;
          _userError = e.toString();
          _violationsLoading = false;
          _violationsError ??= e.toString();
        });
      },
    );

    Future<void>.delayed(_loadTimeout, () {
      if (!mounted) return;
      if (_userLoading) {
        setState(() {
          _userLoading = false;
          _userError ??= 'Timed out loading account summary.';
        });
      }
      if (_warningsLoading) {
        setState(() {
          _warningsLoading = false;
          _warningsError ??= 'Timed out loading warnings.';
        });
      }
      if (_violationsLoading && !_violationsLoadStarted) {
        setState(() {
          _violationsLoading = false;
          _violationsError ??= 'Timed out loading violation history.';
        });
      }
    });

    _warningsSub = AdminService.warningsStream(userId).listen(
      (snap) {
        if (!mounted) return;
        setState(() {
          _warnings = snap.docs;
          _warningsLoading = false;
          _warningsError = null;
        });
        unawaited(_markWarningsReadInBackground(userId, snap.docs));
      },
      onError: (Object e) {
        debugPrint('[SafetyWarnings] warnings stream error: $e');
        if (!mounted) return;
        setState(() {
          _warningsLoading = false;
          _warningsError = e.toString();
        });
      },
    );
  }

  Future<void> _loadViolationsFromUserDoc(
    String userId,
    Map<String, dynamic>? data,
  ) async {
    final ids = AdminService.asIntListIds(data?['confirmedViolationCommentIds']);
    final key = ids.join('|');
    if (_lastViolationIdsKey == key && _violationsLoadStarted) {
      return;
    }
    _lastViolationIdsKey = key;
    _violationsLoadStarted = true;

    if (ids.isEmpty) {
      if (!mounted) return;
      setState(() {
        _violations = [];
        _violationsLoading = false;
        _violationsError = null;
      });
      return;
    }

    if (mounted) {
      setState(() {
        _violationsLoading = true;
        _violationsError = null;
      });
    }

    try {
      final items = await AdminService.loadConfirmedViolationsForUser(
        userId: userId,
        commentIds: ids,
      ).timeout(_loadTimeout);

      if (!mounted) return;
      setState(() {
        _violations = items
            .map(
              (m) => _ViolationItem(
                preview: m['preview']?.toString() ?? '',
                moderation: m['moderation']?.toString() ?? 'confirmed',
                createdAt: m['createdAt'],
              ),
            )
            .toList();
        _violationsLoading = false;
        _violationsError = null;
      });
    } on TimeoutException {
      if (!mounted) return;
      setState(() {
        _violationsLoading = false;
        _violationsError = 'Timed out loading violation history.';
      });
    } catch (e) {
      debugPrint('[SafetyWarnings] violations error: $e');
      if (!mounted) return;
      setState(() {
        _violationsLoading = false;
        _violationsError = e.toString();
      });
    }
  }

  Future<void> _markWarningsReadInBackground(
    String userId,
    List<QueryDocumentSnapshot<Map<String, dynamic>>> docs,
  ) async {
    if (_markedRead) return;
    final hasUnread = docs.any((d) => d.data()['status'] == 'unread');
    if (!hasUnread) {
      _markedRead = true;
      return;
    }
    _markedRead = true;
    try {
      await AdminService.markAllUnreadWarningsRead(userId);
    } catch (e) {
      debugPrint('[SafetyWarnings] mark read failed: $e');
      // Non-fatal: list already visible; badge may remain until next open.
    }
  }

  @override
  void dispose() {
    _userSub?.cancel();
    _warningsSub?.cancel();
    super.dispose();
  }

  String _formatDate(dynamic timestamp) {
    if (timestamp is! Timestamp) return 'Unknown date';
    final d = timestamp.toDate();
    final hh = d.hour.toString().padLeft(2, '0');
    final mm = d.minute.toString().padLeft(2, '0');
    return '${d.day}/${d.month}/${d.year} $hh:$mm';
  }

  @override
  Widget build(BuildContext context) {
    final user = FirebaseAuth.instance.currentUser;
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;

    if (user == null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        Navigator.pushReplacementNamed(context, '/login');
      });
      return const Scaffold(body: Center(child: CircularProgressIndicator()));
    }

    final rep = AdminService.reputationFromData(_userData);
    final rate = AdminService.asDouble(rep['bullyingRate']);
    final suspended = rep['isSuspended'] == true;
    final reason = (rep['suspensionReason'] as String?) ?? '';

    return ResponsiveAppShell(
      activeRoute: '/safety-warnings',
      title: 'Safety & Warnings',
      backgroundColor: theme.scaffoldBackgroundColor,
      child: ListView(
        padding: const EdgeInsets.fromLTRB(20, 20, 20, 40),
        children: [
          Text(
            'Safety & Warnings',
            style: TextStyle(
              fontSize: 24,
              fontWeight: FontWeight.w800,
              color: scheme.onSurface,
              letterSpacing: -0.4,
            ),
          ),
          const SizedBox(height: 6),
          Text(
            'Review your account safety status, admin warnings, and confirmed violations.',
            style: TextStyle(
              fontSize: 14,
              color: scheme.onSurfaceVariant,
              height: 1.4,
            ),
          ),
          const SizedBox(height: 20),
          if (suspended) ...[
            _SuspensionBanner(reason: reason),
            const SizedBox(height: 16),
          ],
          _SectionCard(
            title: 'Account summary',
            child: _userLoading
                ? const _SectionLoader()
                : _userError != null
                    ? _EmptyNote(text: _userError!)
                    : Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          _MetaChip(
                            label: 'Risk level',
                            value: '${rep['riskLevel']}',
                          ),
                          _MetaChip(
                            label: 'Bullying rate',
                            value: '${(rate * 100).toStringAsFixed(1)}%',
                            emphasize: rate >= 0.25,
                          ),
                          _MetaChip(
                            label: 'Checked content',
                            value: '${rep['checkedContentCount']}',
                          ),
                          _MetaChip(
                            label: 'Confirmed violations',
                            value: '${rep['bullyingViolationCount']}',
                          ),
                          _MetaChip(
                            label: 'Warnings',
                            value: '${rep['warningCount']}',
                          ),
                          _MetaChip(
                            label: 'Suspension',
                            value: suspended ? 'Suspended' : 'Active',
                            emphasize: suspended,
                          ),
                        ],
                      ),
          ),
          if (suspended && reason.isNotEmpty) ...[
            const SizedBox(height: 12),
            _SectionCard(
              title: 'Suspension reason',
              child: Text(
                reason,
                style: TextStyle(
                  fontSize: 14,
                  height: 1.4,
                  color: scheme.onSurface,
                ),
              ),
            ),
          ],
          const SizedBox(height: 20),
          Text(
            'Warning history',
            style: TextStyle(
              fontSize: 18,
              fontWeight: FontWeight.w800,
              color: scheme.onSurface,
            ),
          ),
          const SizedBox(height: 10),
          if (_warningsLoading)
            const _SectionLoader()
          else if (_warningsError != null)
            _EmptyNote(text: 'Unable to load warnings: $_warningsError')
          else if (_warnings.isEmpty)
            const _EmptyNote(text: 'No warnings received.')
          else
            ..._warnings.map((doc) {
              final data = doc.data();
              final message = data['message']?.toString() ?? 'Warning';
              final status = data['status']?.toString() ?? 'unread';
              final unread = status == 'unread';
              final relatedType = data['relatedContentType']?.toString();
              final relatedId = data['relatedContentId']?.toString();
              final violationId = data['violationId']?.toString();
              final relatedParts = <String>[];
              if (relatedType != null && relatedType.isNotEmpty) {
                relatedParts.add(
                  relatedId != null && relatedId.isNotEmpty
                      ? '$relatedType ($relatedId)'
                      : relatedType,
                );
              } else if (relatedId != null && relatedId.isNotEmpty) {
                relatedParts.add(relatedId);
              }
              if (violationId != null && violationId.isNotEmpty) {
                relatedParts.add('violation $violationId');
              }

              return Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: _SectionCard(
                  title: null,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              message,
                              style: TextStyle(
                                fontSize: 14,
                                fontWeight: FontWeight.w600,
                                height: 1.4,
                                color: scheme.onSurface,
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          _StatusPill(
                            label: unread ? 'Unread' : 'Read',
                            color: unread ? Colors.orange : Colors.green,
                          ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      Text(
                        _formatDate(data['createdAt']),
                        style: TextStyle(
                          fontSize: 12,
                          color: scheme.onSurfaceVariant,
                        ),
                      ),
                      if (relatedParts.isNotEmpty) ...[
                        const SizedBox(height: 6),
                        Text(
                          'Related: ${relatedParts.join(' · ')}',
                          style: TextStyle(
                            fontSize: 12,
                            color: scheme.onSurfaceVariant,
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              );
            }),
          const SizedBox(height: 20),
          Text(
            'Violation history',
            style: TextStyle(
              fontSize: 18,
              fontWeight: FontWeight.w800,
              color: scheme.onSurface,
            ),
          ),
          const SizedBox(height: 6),
          Text(
            'Confirmed bullying content only. Previews are censored.',
            style: TextStyle(
              fontSize: 13,
              color: scheme.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: 10),
          if (_violationsLoading)
            const _SectionLoader()
          else if (_violationsError != null)
            _EmptyNote(text: _violationsError!)
          else if (_violations.isEmpty)
            const _EmptyNote(text: 'No confirmed violations yet.')
          else
            ..._violations.map((item) {
              return Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: _SectionCard(
                  title: null,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        item.preview.isEmpty ? '(no preview)' : item.preview,
                        style: TextStyle(
                          fontSize: 14,
                          height: 1.4,
                          color: scheme.onSurface,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      const SizedBox(height: 8),
                      Wrap(
                        spacing: 8,
                        runSpacing: 6,
                        children: [
                          const _MetaChip(label: 'Type', value: 'comment'),
                          _MetaChip(label: 'Status', value: item.moderation),
                          _MetaChip(
                            label: 'Date',
                            value: _formatDate(item.createdAt),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              );
            }),
        ],
      ),
    );
  }
}

class _ViolationItem {
  final String preview;
  final String moderation;
  final dynamic createdAt;

  const _ViolationItem({
    required this.preview,
    required this.moderation,
    required this.createdAt,
  });
}

class _SectionLoader extends StatelessWidget {
  const _SectionLoader();

  @override
  Widget build(BuildContext context) {
    return const Padding(
      padding: EdgeInsets.symmetric(vertical: 16),
      child: Center(
        child: SizedBox(
          width: 22,
          height: 22,
          child: CircularProgressIndicator(strokeWidth: 2.4),
        ),
      ),
    );
  }
}

class _SuspensionBanner extends StatelessWidget {
  final String reason;

  const _SuspensionBanner({required this.reason});

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: const Color(0xFFFFF1F2),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: const Color(0xFFFECACA)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Row(
            children: [
              Icon(Icons.block, color: Color(0xFFDC2626), size: 20),
              SizedBox(width: 8),
              Expanded(
                child: Text(
                  'Your account is suspended',
                  style: TextStyle(
                    fontWeight: FontWeight.w800,
                    color: Color(0xFF991B1B),
                    fontSize: 15,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            reason.trim().isEmpty
                ? 'You can still log in and view your profile, but you cannot create posts or comments.'
                : 'Reason: $reason\nYou can still log in and view your profile, but you cannot create posts or comments.',
            style: const TextStyle(
              fontSize: 13,
              height: 1.4,
              color: Color(0xFF7F1D1D),
            ),
          ),
        ],
      ),
    );
  }
}

class _SectionCard extends StatelessWidget {
  final String? title;
  final Widget child;

  const _SectionCard({required this.title, required this.child});

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: scheme.surface,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: scheme.outlineVariant.withValues(alpha: 0.5)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (title != null) ...[
            Text(
              title!,
              style: TextStyle(
                fontSize: 16,
                fontWeight: FontWeight.w800,
                color: scheme.onSurface,
              ),
            ),
            const SizedBox(height: 12),
          ],
          child,
        ],
      ),
    );
  }
}

class _MetaChip extends StatelessWidget {
  final String label;
  final String value;
  final bool emphasize;

  const _MetaChip({
    required this.label,
    required this.value,
    this.emphasize = false,
  });

  @override
  Widget build(BuildContext context) {
    final color = emphasize ? Colors.red.shade700 : const Color(0xFF334155);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: emphasize
            ? Colors.red.withValues(alpha: 0.08)
            : const Color(0xFFF1F5F9),
        borderRadius: BorderRadius.circular(999),
      ),
      child: Text.rich(
        TextSpan(
          children: [
            TextSpan(
              text: '$label: ',
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w600,
                color: color.withValues(alpha: 0.75),
              ),
            ),
            TextSpan(
              text: value,
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w800,
                color: color,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _StatusPill extends StatelessWidget {
  final String label;
  final Color color;

  const _StatusPill({required this.label, required this.color});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(999),
      ),
      child: Text(
        label,
        style: TextStyle(
          fontSize: 11,
          fontWeight: FontWeight.w700,
          color: color,
        ),
      ),
    );
  }
}

class _EmptyNote extends StatelessWidget {
  final String text;

  const _EmptyNote({required this.text});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 12),
      child: Text(
        text,
        style: TextStyle(
          color: Theme.of(context).colorScheme.onSurfaceVariant,
          fontSize: 13,
        ),
      ),
    );
  }
}
