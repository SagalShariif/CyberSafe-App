import 'package:flutter/material.dart';

import 'public_safety_badge.dart';

class ConversationTile extends StatelessWidget {
  static const Color primaryPurple = Color(0xFF5548F5);

  final String displayName;
  final String lastMessagePreview;
  final String timeLabel;
  final int unreadCount;
  final bool isSelected;
  final bool isOnline;
  final bool lastMessageIsBullying;
  final VoidCallback onTap;
  final ImageProvider? avatarImage;
  final VoidCallback? onProfileTap;
  final Map<String, dynamic>? safetyUserData;

  const ConversationTile({
    super.key,
    required this.displayName,
    required this.lastMessagePreview,
    required this.timeLabel,
    required this.unreadCount,
    required this.isSelected,
    required this.onTap,
    this.isOnline = false,
    this.lastMessageIsBullying = false,
    this.avatarImage,
    this.onProfileTap,
    this.safetyUserData,
  });

  @override
  Widget build(BuildContext context) {
    return Material(
      color: isSelected
          ? primaryPurple.withValues(alpha: 0.08)
          : Colors.transparent,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
          child: Row(
            children: [
              GestureDetector(
                onTap: onProfileTap,
                child: Stack(
                  clipBehavior: Clip.none,
                  children: [
                    CircleAvatar(
                      radius: 26,
                      backgroundColor: primaryPurple,
                      backgroundImage: avatarImage,
                      child: avatarImage == null
                          ? Text(
                              displayName.isNotEmpty
                                  ? displayName[0].toUpperCase()
                                  : '?',
                              style: const TextStyle(
                                color: Colors.white,
                                fontWeight: FontWeight.w700,
                                fontSize: 18,
                              ),
                            )
                          : null,
                    ),
                    if (isOnline)
                      Positioned(
                        right: 0,
                        bottom: 0,
                        child: Container(
                          width: 12,
                          height: 12,
                          decoration: BoxDecoration(
                            color: const Color(0xFF22C55E),
                            shape: BoxShape.circle,
                            border: Border.all(color: Colors.white, width: 2),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Flexible(
                          child: GestureDetector(
                            onTap: onProfileTap,
                            child: Text(
                              displayName,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontWeight: unreadCount > 0
                                    ? FontWeight.w700
                                    : FontWeight.w600,
                                fontSize: 15,
                                color: const Color(0xFF0F172A),
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(width: 6),
                        PublicSafetyBadge.fromData(safetyUserData),
                        if (timeLabel.isNotEmpty) ...[
                          const SizedBox(width: 6),
                          Text(
                            timeLabel,
                            style: TextStyle(
                              fontSize: 12,
                              color: unreadCount > 0
                                  ? primaryPurple
                                  : const Color(0xFF94A3B8),
                              fontWeight: unreadCount > 0
                                  ? FontWeight.w600
                                  : FontWeight.w400,
                            ),
                          ),
                        ],
                      ],
                    ),
                    const SizedBox(height: 4),
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            lastMessageIsBullying
                                ? 'Potentially harmful message'
                                : lastMessagePreview.isEmpty
                                ? 'No messages yet'
                                : lastMessagePreview,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 13,
                              color: unreadCount > 0
                                  ? const Color(0xFF334155)
                                  : const Color(0xFF64748B),
                              fontWeight: unreadCount > 0
                                  ? FontWeight.w500
                                  : FontWeight.w400,
                            ),
                          ),
                        ),
                        if (unreadCount > 0)
                          Container(
                            margin: const EdgeInsets.only(left: 8),
                            padding: const EdgeInsets.symmetric(
                              horizontal: 8,
                              vertical: 3,
                            ),
                            decoration: BoxDecoration(
                              color: primaryPurple,
                              borderRadius: BorderRadius.circular(12),
                            ),
                            child: Text(
                              unreadCount > 99 ? '99+' : '$unreadCount',
                              style: const TextStyle(
                                color: Colors.white,
                                fontSize: 11,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ),
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
