import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';

import '../services/user_service.dart';
import '../utils/public_safety.dart';

/// Compact High Risk / Suspended badges for peer-facing lists and cards.
///
/// Shows nothing for normal / Low / Medium users. Never displays private
/// moderation fields (counts, reasons, notes, reporters).
class PublicSafetyBadge extends StatelessWidget {
  final Map<String, dynamic>? userData;
  final String? userId;
  final bool compact;

  const PublicSafetyBadge({
    super.key,
    this.userData,
    this.userId,
    this.compact = true,
  });

  /// Resolve from an already-loaded user map (preferred — no extra query).
  const PublicSafetyBadge.fromData(
    Map<String, dynamic>? data, {
    super.key,
    this.compact = true,
  }) : userData = data,
       userId = null;

  /// Resolve via cached [UserService.userStream] when only an id is available.
  const PublicSafetyBadge.fromUserId(
    String id, {
    super.key,
    this.compact = true,
  }) : userId = id,
       userData = null;

  @override
  Widget build(BuildContext context) {
    if (userData != null) {
      return _Badges(userData: userData, compact: compact);
    }
    final id = userId?.trim() ?? '';
    if (id.isEmpty) return const SizedBox.shrink();

    return StreamBuilder<DocumentSnapshot<Map<String, dynamic>>>(
      stream: UserService.userStream(id),
      builder: (context, snap) {
        return _Badges(userData: snap.data?.data(), compact: compact);
      },
    );
  }
}

class _Badges extends StatelessWidget {
  final Map<String, dynamic>? userData;
  final bool compact;

  const _Badges({required this.userData, required this.compact});

  @override
  Widget build(BuildContext context) {
    if (!isPubliclyFlagged(userData)) return const SizedBox.shrink();

    final high = publicRiskLevel(userData) == 'High';
    final suspended = isPubliclySuspended(userData);
    final padH = compact ? 7.0 : 9.0;
    final padV = compact ? 3.0 : 4.0;
    final fontSize = compact ? 10.0 : 11.0;

    return Wrap(
      spacing: 6,
      runSpacing: 4,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        if (high)
          _Chip(
            label: 'High Risk',
            color: const Color(0xFFC2410C),
            padH: padH,
            padV: padV,
            fontSize: fontSize,
          ),
        if (suspended)
          _Chip(
            label: 'Suspended',
            color: const Color(0xFFB91C1C),
            padH: padH,
            padV: padV,
            fontSize: fontSize,
          ),
      ],
    );
  }
}

class _Chip extends StatelessWidget {
  final String label;
  final Color color;
  final double padH;
  final double padV;
  final double fontSize;

  const _Chip({
    required this.label,
    required this.color,
    required this.padH,
    required this.padV,
    required this.fontSize,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: EdgeInsets.symmetric(horizontal: padH, vertical: padV),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: color.withValues(alpha: 0.35)),
      ),
      child: Text(
        label,
        style: TextStyle(
          color: color,
          fontSize: fontSize,
          fontWeight: FontWeight.w700,
        ),
      ),
    );
  }
}

/// Inline warning strip for friend-request cards and profiles.
class PublicSafetyBanner extends StatelessWidget {
  final Map<String, dynamic>? userData;
  final bool useProfileWording;

  const PublicSafetyBanner({
    super.key,
    required this.userData,
    this.useProfileWording = false,
  });

  @override
  Widget build(BuildContext context) {
    final message = useProfileWording
        ? publicSafetyBannerMessage(userData)
        : publicSafetyWarningMessage(userData);
    if (message == null) return const SizedBox.shrink();

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
      decoration: BoxDecoration(
        color: const Color(0xFFB45309).withValues(alpha: 0.10),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: const Color(0xFFB45309).withValues(alpha: 0.28),
        ),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Padding(
            padding: EdgeInsets.only(top: 1),
            child: Icon(
              Icons.warning_amber_rounded,
              size: 18,
              color: Color(0xFFB45309),
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              useProfileWording ? message : 'Warning: $message',
              style: const TextStyle(
                color: Color(0xFF92400E),
                fontSize: 13,
                fontWeight: FontWeight.w600,
                height: 1.4,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
