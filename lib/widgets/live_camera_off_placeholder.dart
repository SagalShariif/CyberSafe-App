import 'package:flutter/material.dart';

/// Neutral camera-off placeholder for host preview / viewer remote video.
class LiveCameraOffPlaceholder extends StatelessWidget {
  final String message;
  final ImageProvider? avatarImage;
  final String? initials;

  const LiveCameraOffPlaceholder({
    super.key,
    required this.message,
    this.avatarImage,
    this.initials,
  });

  @override
  Widget build(BuildContext context) {
    final label = (initials == null || initials!.trim().isEmpty)
        ? null
        : initials!.trim();

    return ColoredBox(
      color: const Color(0xFF111827),
      child: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            CircleAvatar(
              radius: 36,
              backgroundColor: const Color(0xFF334155),
              backgroundImage: avatarImage,
              child: avatarImage == null
                  ? (label != null
                      ? Text(
                          label,
                          style: const TextStyle(
                            color: Colors.white,
                            fontWeight: FontWeight.w700,
                            fontSize: 18,
                          ),
                        )
                      : const Icon(
                          Icons.videocam_off_outlined,
                          color: Colors.white70,
                          size: 32,
                        ))
                  : null,
            ),
            const SizedBox(height: 14),
            Text(
              message,
              textAlign: TextAlign.center,
              style: TextStyle(
                color: Colors.white.withValues(alpha: 0.85),
                fontSize: 15,
                fontWeight: FontWeight.w600,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
