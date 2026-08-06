import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';

import '../services/user_service.dart';
import '../utils/media_helpers.dart';

const callShellAccent = Color(0xFF5548F5);

class CallPeerAvatar extends StatelessWidget {
  final String userId;
  final double radius;

  const CallPeerAvatar({
    super.key,
    required this.userId,
    this.radius = 56,
  });

  @override
  Widget build(BuildContext context) {
    if (userId.isEmpty) {
      return CircleAvatar(
        radius: radius,
        backgroundColor: callShellAccent,
        child: Icon(Icons.person, color: Colors.white, size: radius * 0.7),
      );
    }

    return StreamBuilder<DocumentSnapshot<Map<String, dynamic>>>(
      stream: UserService.userStream(userId),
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
          radius: radius,
          backgroundColor: callShellAccent,
          backgroundImage: avatar,
          child: avatar == null
              ? Text(
                  name.isNotEmpty ? name[0].toUpperCase() : '?',
                  style: TextStyle(
                    color: Colors.white,
                    fontWeight: FontWeight.w700,
                    fontSize: radius * 0.55,
                  ),
                )
              : null,
        );
      },
    );
  }
}

class CallPeerName extends StatelessWidget {
  final String userId;
  final String fallback;

  const CallPeerName({
    super.key,
    required this.userId,
    this.fallback = 'Friend',
  });

  @override
  Widget build(BuildContext context) {
    if (userId.isEmpty) {
      return Text(
        fallback,
        style: const TextStyle(
          color: Colors.white,
          fontSize: 24,
          fontWeight: FontWeight.w700,
        ),
      );
    }

    return StreamBuilder<DocumentSnapshot<Map<String, dynamic>>>(
      stream: UserService.userStream(userId),
      builder: (context, snap) {
        final data = snap.data?.data();
        final fullName = data?['fullName']?.toString().trim() ?? '';
        final username = data?['username']?.toString().trim() ?? '';
        final name = fullName.isNotEmpty
            ? fullName
            : (username.isNotEmpty ? username : fallback);
        return Text(
          name,
          textAlign: TextAlign.center,
          style: const TextStyle(
            color: Colors.white,
            fontSize: 24,
            fontWeight: FontWeight.w700,
          ),
        );
      },
    );
  }
}

class CallRoundButton extends StatelessWidget {
  final Color color;
  final IconData icon;
  final String label;
  final VoidCallback? onPressed;
  final bool showSpinner;

  const CallRoundButton({
    super.key,
    required this.color,
    required this.icon,
    required this.label,
    required this.onPressed,
    this.showSpinner = false,
  });

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        Material(
          color: onPressed == null && !showSpinner
              ? color.withValues(alpha: 0.45)
              : color,
          shape: const CircleBorder(),
          child: InkWell(
            customBorder: const CircleBorder(),
            onTap: showSpinner ? null : onPressed,
            child: SizedBox(
              width: 68,
              height: 68,
              child: showSpinner
                  ? const Padding(
                      padding: EdgeInsets.all(18),
                      child: CircularProgressIndicator(
                        strokeWidth: 2.5,
                        color: Colors.white,
                      ),
                    )
                  : Icon(icon, color: Colors.white, size: 30),
            ),
          ),
        ),
        const SizedBox(height: 10),
        Text(
          label,
          style: TextStyle(
            color: Colors.white.withValues(alpha: 0.85),
            fontSize: 13,
          ),
        ),
      ],
    );
  }
}
