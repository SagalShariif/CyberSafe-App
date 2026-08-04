import 'package:flutter/material.dart';

/// Shared top chrome for host and viewer livestream stages.
class LiveHeaderOverlay extends StatelessWidget {
  final ImageProvider? avatarImage;
  final String displayName;
  final String initials;
  final int viewerCount;
  final VoidCallback? onClose;
  final VoidCallback? onViewerCountTap;
  final String closeTooltip;

  const LiveHeaderOverlay({
    super.key,
    required this.displayName,
    required this.initials,
    required this.viewerCount,
    this.avatarImage,
    this.onClose,
    this.onViewerCountTap,
    this.closeTooltip = 'Close',
  });

  @override
  Widget build(BuildContext context) {
    final name = displayName.trim().isEmpty ? 'Host' : displayName.trim();
    final label = initials.trim().isEmpty ? '?' : initials.trim();

    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 4, 12, 0),
      child: Row(
        children: [
          IconButton(
            icon: const Icon(Icons.close_rounded, color: Colors.white, size: 22),
            tooltip: closeTooltip,
            onPressed: onClose,
          ),
          CircleAvatar(
            radius: 17,
            backgroundColor: const Color(0xFF334155),
            backgroundImage: avatarImage,
            child: avatarImage == null
                ? Text(
                    label,
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                    ),
                  )
                : null,
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              name,
              style: const TextStyle(
                color: Colors.white,
                fontWeight: FontWeight.w700,
                fontSize: 15.5,
                letterSpacing: -0.1,
              ),
              overflow: TextOverflow.ellipsis,
            ),
          ),
          const SizedBox(width: 8),
          const _LiveBadge(),
          const SizedBox(width: 6),
          _ViewerCountChip(
            count: viewerCount,
            onTap: onViewerCountTap,
          ),
        ],
      ),
    );
  }
}

class _LiveBadge extends StatefulWidget {
  const _LiveBadge();

  @override
  State<_LiveBadge> createState() => _LiveBadgeState();
}

class _LiveBadgeState extends State<_LiveBadge>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;
  late final Animation<double> _pulse;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1400),
    )..repeat(reverse: true);
    _pulse = Tween<double>(begin: 0.88, end: 1.0).animate(
      CurvedAnimation(parent: _controller, curve: Curves.easeInOut),
    );
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return FadeTransition(
      opacity: _pulse,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3.5),
        decoration: BoxDecoration(
          color: const Color(0xFFDC2626),
          borderRadius: BorderRadius.circular(6),
        ),
        child: const Text(
          'LIVE',
          style: TextStyle(
            color: Colors.white,
            fontWeight: FontWeight.w800,
            fontSize: 10.5,
            letterSpacing: 0.5,
            height: 1.1,
          ),
        ),
      ),
    );
  }
}

class _ViewerCountChip extends StatelessWidget {
  final int count;
  final VoidCallback? onTap;

  const _ViewerCountChip({
    required this.count,
    this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final interactive = onTap != null;
    final content = Padding(
      padding: EdgeInsets.symmetric(
        horizontal: interactive ? 10 : 8,
        vertical: 6,
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            Icons.visibility_rounded,
            size: 15,
            color: Colors.white.withValues(alpha: 0.88),
          ),
          const SizedBox(width: 5),
          AnimatedSwitcher(
            duration: const Duration(milliseconds: 220),
            switchInCurve: Curves.easeOut,
            switchOutCurve: Curves.easeIn,
            transitionBuilder: (child, animation) {
              return FadeTransition(
                opacity: animation,
                child: SlideTransition(
                  position: Tween<Offset>(
                    begin: const Offset(0, 0.25),
                    end: Offset.zero,
                  ).animate(animation),
                  child: child,
                ),
              );
            },
            child: Text(
              '$count',
              key: ValueKey<int>(count),
              style: TextStyle(
                color: Colors.white.withValues(alpha: 0.92),
                fontSize: 13,
                fontWeight: FontWeight.w600,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
          ),
          if (interactive) ...[
            const SizedBox(width: 2),
            Icon(
              Icons.expand_more_rounded,
              size: 16,
              color: Colors.white.withValues(alpha: 0.72),
            ),
          ],
        ],
      ),
    );

    if (!interactive) {
      return DecoratedBox(
        decoration: BoxDecoration(
          color: Colors.white.withValues(alpha: 0.10),
          borderRadius: BorderRadius.circular(20),
        ),
        child: content,
      );
    }

    return Material(
      color: Colors.white.withValues(alpha: 0.10),
      borderRadius: BorderRadius.circular(20),
      child: InkWell(
        borderRadius: BorderRadius.circular(20),
        onTap: onTap,
        child: content,
      ),
    );
  }
}
