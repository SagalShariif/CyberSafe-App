import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';

import '../models/call_history_entry.dart';
import '../services/call_history_service.dart';
import '../services/call_service.dart';
import '../services/user_service.dart';
import '../utils/media_helpers.dart';
import '../widgets/responsive_app_shell.dart';
import 'outgoing_call_page.dart';

class CallsHistoryPage extends StatefulWidget {
  const CallsHistoryPage({super.key});

  @override
  State<CallsHistoryPage> createState() => _CallsHistoryPageState();
}

class _CallsHistoryPageState extends State<CallsHistoryPage> {
  static const Color _accent = Color(0xFF5548F5);
  static const Color _missedRed = Color(0xFFE53935);

  final TextEditingController _searchController = TextEditingController();
  String _searchQuery = '';
  bool _startingCall = false;
  bool _clearing = false;

  /// Cached peer display names for search filtering.
  final Map<String, String> _peerNames = {};

  @override
  void initState() {
    super.initState();
    final uid = FirebaseAuth.instance.currentUser?.uid;
    if (uid != null && uid.isNotEmpty) {
      // Backfill after rules/deploy fixes or first open.
      CallHistoryService.syncFromExistingCalls(uid);
    }
  }

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  Future<void> _confirmClearAll(String ownerId) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Clear call history?'),
        content: const Text(
          'This removes all call history from your account. '
          'It does not affect your friends.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            style: TextButton.styleFrom(foregroundColor: _missedRed),
            child: const Text('Clear all'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;

    setState(() => _clearing = true);
    try {
      await CallHistoryService.clearAll(ownerId);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Call history cleared')),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Could not clear history: $e')),
      );
    } finally {
      if (mounted) setState(() => _clearing = false);
    }
  }

  Future<void> _deleteEntry(String ownerId, CallHistoryEntry entry) async {
    try {
      await CallHistoryService.deleteEntry(
        ownerId: ownerId,
        callId: entry.callId,
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Could not delete: $e')),
      );
    }
  }

  Future<void> _callAgain(CallHistoryEntry entry) async {
    if (_startingCall) return;
    final callerId = FirebaseAuth.instance.currentUser?.uid;
    if (callerId == null || callerId.isEmpty || entry.peerUserId.isEmpty) {
      return;
    }

    setState(() => _startingCall = true);
    try {
      final call = await CallService.startCall(
        callerId: callerId,
        receiverId: entry.peerUserId,
        type: entry.type,
      );
      if (!mounted) return;
      await Navigator.of(context, rootNavigator: true).push(
        MaterialPageRoute<void>(
          fullscreenDialog: true,
          builder: (_) => OutgoingCallPage(callId: call.id),
        ),
      );
    } catch (e) {
      if (!mounted) return;
      final message = e
          .toString()
          .replaceFirst('Bad state: ', '')
          .replaceFirst('StateError: ', '');
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(message)),
      );
    } finally {
      if (mounted) {
        setState(() => _startingCall = false);
      } else {
        _startingCall = false;
      }
    }
  }

  List<CallHistoryEntry> _filter(
    List<CallHistoryEntry> entries,
    String query,
  ) {
    final q = query.trim().toLowerCase();
    if (q.isEmpty) return entries;
    return entries.where((e) {
      final name = (_peerNames[e.peerUserId] ?? '').toLowerCase();
      return name.contains(q);
    }).toList(growable: false);
  }

  @override
  Widget build(BuildContext context) {
    final user = FirebaseAuth.instance.currentUser;
    if (user == null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        Navigator.pushReplacementNamed(context, '/login');
      });
      return const Scaffold(body: Center(child: CircularProgressIndicator()));
    }

    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    return ResponsiveAppShell(
      activeRoute: '/calls',
      title: 'Calls',
      backgroundColor: theme.scaffoldBackgroundColor,
      actions: [
        PopupMenuButton<String>(
          icon: const Icon(Icons.more_vert),
          onSelected: (value) {
            if (value == 'clear') {
              _confirmClearAll(user.uid);
            }
          },
          itemBuilder: (context) => const [
            PopupMenuItem(
              value: 'clear',
              child: Text('Clear call history'),
            ),
          ],
        ),
      ],
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
            child: TextField(
              controller: _searchController,
              onChanged: (value) => setState(() => _searchQuery = value),
              decoration: InputDecoration(
                hintText: 'Search calls...',
                prefixIcon: Icon(
                  Icons.search,
                  color: colorScheme.onSurfaceVariant,
                ),
                suffixIcon: _searchQuery.isEmpty
                    ? null
                    : IconButton(
                        icon: const Icon(Icons.close, size: 20),
                        onPressed: () {
                          _searchController.clear();
                          setState(() => _searchQuery = '');
                        },
                      ),
                filled: true,
                fillColor: colorScheme.surfaceContainerHighest,
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(14),
                  borderSide: BorderSide(color: colorScheme.outlineVariant),
                ),
                enabledBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(14),
                  borderSide: BorderSide(color: colorScheme.outlineVariant),
                ),
                focusedBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(14),
                  borderSide: const BorderSide(color: _accent, width: 1.5),
                ),
                contentPadding: const EdgeInsets.symmetric(vertical: 0),
              ),
            ),
          ),
          if (_clearing || _startingCall)
            const LinearProgressIndicator(
              minHeight: 2,
              color: _accent,
            ),
          Expanded(
            child: StreamBuilder<List<CallHistoryEntry>>(
              stream: CallHistoryService.historyStream(user.uid),
              builder: (context, snapshot) {
                if (snapshot.hasError) {
                  return Center(
                    child: Padding(
                      padding: const EdgeInsets.all(24),
                      child: Text(
                        'Could not load call history.\n${snapshot.error}',
                        textAlign: TextAlign.center,
                        style: TextStyle(color: colorScheme.onSurfaceVariant),
                      ),
                    ),
                  );
                }

                if (snapshot.connectionState == ConnectionState.waiting &&
                    !snapshot.hasData) {
                  return const Center(
                    child: CircularProgressIndicator(color: _accent),
                  );
                }

                final all = snapshot.data ?? const <CallHistoryEntry>[];
                final filtered = _filter(all, _searchQuery);

                if (all.isEmpty) {
                  return _EmptyState(
                    icon: Icons.call_outlined,
                    title: 'No calls yet',
                    subtitle:
                        'Your voice and video calls will appear here when they end.',
                  );
                }

                if (filtered.isEmpty) {
                  return const _EmptyState(
                    icon: Icons.search_off_outlined,
                    title: 'No matching calls',
                    subtitle: 'Try a different name.',
                  );
                }

                return ListView.separated(
                  physics: const BouncingScrollPhysics(
                    parent: AlwaysScrollableScrollPhysics(),
                  ),
                  padding: const EdgeInsets.only(bottom: 24),
                  itemCount: filtered.length,
                  separatorBuilder: (_, __) => Divider(
                    height: 1,
                    indent: 78,
                    color: theme.dividerColor.withValues(alpha: 0.6),
                  ),
                  itemBuilder: (context, index) {
                    final entry = filtered[index];
                    return _CallHistoryTile(
                      entry: entry,
                      accent: _accent,
                      missedRed: _missedRed,
                      onNameResolved: (peerId, name) {
                        if (_peerNames[peerId] == name) return;
                        _peerNames[peerId] = name;
                        if (_searchQuery.trim().isNotEmpty && mounted) {
                          setState(() {});
                        }
                      },
                      onTap: _startingCall ? null : () => _callAgain(entry),
                      onDelete: () => _deleteEntry(user.uid, entry),
                    );
                  },
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}

class _EmptyState extends StatelessWidget {
  final IconData icon;
  final String title;
  final String subtitle;

  const _EmptyState({
    required this.icon,
    required this.title,
    required this.subtitle,
  });

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(
              icon,
              size: 72,
              color: colorScheme.onSurfaceVariant.withValues(alpha: 0.45),
            ),
            const SizedBox(height: 16),
            Text(
              title,
              style: TextStyle(
                fontSize: 18,
                fontWeight: FontWeight.w700,
                color: colorScheme.onSurface,
              ),
            ),
            const SizedBox(height: 8),
            Text(
              subtitle,
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 14,
                color: colorScheme.onSurfaceVariant,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _CallHistoryTile extends StatelessWidget {
  final CallHistoryEntry entry;
  final Color accent;
  final Color missedRed;
  final void Function(String peerId, String name)? onNameResolved;
  final VoidCallback? onTap;
  final VoidCallback onDelete;

  const _CallHistoryTile({
    required this.entry,
    required this.accent,
    required this.missedRed,
    required this.onNameResolved,
    required this.onTap,
    required this.onDelete,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final highlightMissed = entry.isMissed;
    final labelColor = highlightMissed ? missedRed : colorScheme.onSurface;
    final subColor =
        highlightMissed ? missedRed.withValues(alpha: 0.9) : const Color(0xFF64748B);

    return Dismissible(
      key: ValueKey('call_history_${entry.callId}'),
      direction: DismissDirection.endToStart,
      background: Container(
        alignment: Alignment.centerRight,
        padding: const EdgeInsets.only(right: 20),
        color: missedRed,
        child: const Icon(Icons.delete_outline, color: Colors.white),
      ),
      confirmDismiss: (_) async {
        final ok = await showDialog<bool>(
          context: context,
          builder: (ctx) => AlertDialog(
            title: const Text('Delete call?'),
            content: const Text('Remove this call from your history?'),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx, false),
                child: const Text('Cancel'),
              ),
              TextButton(
                onPressed: () => Navigator.pop(ctx, true),
                style: TextButton.styleFrom(foregroundColor: missedRed),
                child: const Text('Delete'),
              ),
            ],
          ),
        );
        return ok == true;
      },
      onDismissed: (_) => onDelete(),
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
            child: Row(
              children: [
                _PeerAvatar(peerUserId: entry.peerUserId, accent: accent),
                const SizedBox(width: 12),
                Expanded(
                  child: StreamBuilder<DocumentSnapshot<Map<String, dynamic>>>(
                    stream: UserService.userStream(entry.peerUserId),
                    builder: (context, snap) {
                      final data = snap.data?.data();
                      final name =
                          data?['fullName']?.toString().trim().isNotEmpty ==
                                  true
                              ? data!['fullName'].toString()
                              : (data?['username']?.toString().trim().isNotEmpty ==
                                      true
                                  ? data!['username'].toString()
                                  : 'User');
                      WidgetsBinding.instance.addPostFrameCallback((_) {
                        onNameResolved?.call(entry.peerUserId, name);
                      });

                      return Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 15,
                              fontWeight: FontWeight.w600,
                              color: labelColor,
                            ),
                          ),
                          const SizedBox(height: 4),
                          Row(
                            children: [
                              Icon(
                                _directionIcon(entry),
                                size: 16,
                                color: subColor,
                              ),
                              const SizedBox(width: 4),
                              Flexible(
                                child: Text(
                                  _subtitle(entry),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontSize: 13,
                                    color: subColor,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ],
                      );
                    },
                  ),
                ),
                const SizedBox(width: 8),
                Column(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    Text(
                      _formatWhen(entry.endedAt ?? entry.createdAt),
                      style: const TextStyle(
                        fontSize: 12,
                        color: Color(0xFF94A3B8),
                      ),
                    ),
                    const SizedBox(height: 6),
                    Icon(
                      entry.isVideo
                          ? Icons.videocam_outlined
                          : Icons.call_outlined,
                      size: 22,
                      color: accent,
                    ),
                  ],
                ),
                IconButton(
                  tooltip: 'Delete',
                  onPressed: () async {
                    final ok = await showDialog<bool>(
                      context: context,
                      builder: (ctx) => AlertDialog(
                        title: const Text('Delete call?'),
                        content: const Text(
                          'Remove this call from your history?',
                        ),
                        actions: [
                          TextButton(
                            onPressed: () => Navigator.pop(ctx, false),
                            child: const Text('Cancel'),
                          ),
                          TextButton(
                            onPressed: () => Navigator.pop(ctx, true),
                            style: TextButton.styleFrom(
                              foregroundColor: missedRed,
                            ),
                            child: const Text('Delete'),
                          ),
                        ],
                      ),
                    );
                    if (ok == true) onDelete();
                  },
                  icon: Icon(
                    Icons.delete_outline,
                    size: 20,
                    color: colorScheme.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  IconData _directionIcon(CallHistoryEntry entry) {
    if (entry.isMissed) {
      return entry.isOutgoing ? Icons.call_missed_outgoing : Icons.call_missed;
    }
    if (entry.isOutgoing) return Icons.call_made;
    return Icons.call_received;
  }

  String _subtitle(CallHistoryEntry entry) {
    final kind = entry.isVideo ? 'Video' : 'Voice';
    if (entry.outcome == CallHistoryEntry.outcomeAnswered) {
      final duration = _formatDuration(entry.durationSeconds);
      if (entry.isOutgoing) {
        return duration == null
            ? 'Outgoing $kind'
            : 'Outgoing $kind · $duration';
      }
      return duration == null
          ? 'Incoming $kind'
          : 'Incoming $kind · $duration';
    }
    if (entry.outcome == CallHistoryEntry.outcomeMissed) {
      return 'Missed $kind';
    }
    if (entry.outcome == CallHistoryEntry.outcomeDeclined) {
      return 'Declined $kind';
    }
    if (entry.outcome == CallHistoryEntry.outcomeCancelled) {
      return 'Cancelled $kind';
    }
    return kind;
  }

  String? _formatDuration(int? seconds) {
    if (seconds == null) return null;
    final s = seconds < 0 ? 0 : seconds;
    final m = s ~/ 60;
    final rem = s % 60;
    if (m >= 60) {
      final h = m ~/ 60;
      final mins = m % 60;
      return '${h}h ${mins.toString().padLeft(2, '0')}m';
    }
    return '${m.toString().padLeft(2, '0')}:${rem.toString().padLeft(2, '0')}';
  }

  String _formatWhen(DateTime? when) {
    if (when == null) return '';
    final now = DateTime.now();
    final local = when.toLocal();
    final today = DateTime(now.year, now.month, now.day);
    final day = DateTime(local.year, local.month, local.day);
    final time = _formatTimeOfDay(local);
    if (day == today) return time;
    if (day == today.subtract(const Duration(days: 1))) {
      return 'Yesterday';
    }
    if (now.difference(local).inDays < 7) {
      const weekdays = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
      return weekdays[local.weekday - 1];
    }
    return '${local.day}/${local.month}/${local.year}';
  }

  String _formatTimeOfDay(DateTime dt) {
    final hour = dt.hour % 12 == 0 ? 12 : dt.hour % 12;
    final minute = dt.minute.toString().padLeft(2, '0');
    final period = dt.hour >= 12 ? 'PM' : 'AM';
    return '$hour:$minute $period';
  }
}

class _PeerAvatar extends StatelessWidget {
  final String peerUserId;
  final Color accent;

  const _PeerAvatar({required this.peerUserId, required this.accent});

  @override
  Widget build(BuildContext context) {
    if (peerUserId.isEmpty) {
      return CircleAvatar(
        radius: 26,
        backgroundColor: accent,
        child: const Icon(Icons.person, color: Colors.white),
      );
    }

    return StreamBuilder<DocumentSnapshot<Map<String, dynamic>>>(
      stream: UserService.userStream(peerUserId),
      builder: (context, snap) {
        final data = snap.data?.data();
        final name = data?['fullName']?.toString().trim().isNotEmpty == true
            ? data!['fullName'].toString()
            : (data?['username']?.toString() ?? 'User');
        final avatar = profileImageProvider(
          profileImageUrl: data?['profileImageUrl']?.toString(),
          profileImageBase64: data?['profileImageBase64']?.toString(),
        );
        return CircleAvatar(
          radius: 26,
          backgroundColor: accent,
          backgroundImage: avatar,
          child: avatar == null
              ? Text(
                  name.isNotEmpty ? name[0].toUpperCase() : '?',
                  style: const TextStyle(
                    color: Colors.white,
                    fontWeight: FontWeight.w700,
                    fontSize: 18,
                  ),
                )
              : null,
        );
      },
    );
  }
}
