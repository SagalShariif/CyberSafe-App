import 'package:flutter/material.dart';

/// Public-only safety helpers for peer-facing UI.
///
/// May use only [riskLevel] and [isSuspended]. Never expose warning counts,
/// violation counts, rates, suspension reasons, reporters, or admin notes.

/// True only when the account is High Risk or suspended.
bool isPubliclyFlagged(Map<String, dynamic>? userData) {
  if (userData == null) return false;
  final risk = userData['riskLevel']?.toString().trim() ?? '';
  final suspended = userData['isSuspended'] == true;
  return risk == 'High' || suspended;
}

String publicRiskLevel(Map<String, dynamic>? userData) {
  final risk = userData?['riskLevel']?.toString().trim() ?? '';
  return risk.isNotEmpty ? risk : 'Low';
}

bool isPubliclySuspended(Map<String, dynamic>? userData) {
  return userData?['isSuspended'] == true;
}

/// Short public warning copy for flagged accounts; null if not flagged.
String? publicSafetyWarningMessage(Map<String, dynamic>? userData) {
  if (!isPubliclyFlagged(userData)) return null;
  if (isPubliclySuspended(userData)) {
    return 'This account is currently suspended.';
  }
  return 'This account is marked as High Risk.';
}

String? publicSafetyBannerMessage(Map<String, dynamic>? userData) {
  if (!isPubliclyFlagged(userData)) return null;
  if (isPubliclySuspended(userData)) {
    return 'This account is currently suspended.';
  }
  return 'Safety warning: This account is marked as High Risk.';
}

/// Confirms before sending a friend request to a flagged account.
/// Returns true when the caller should proceed with [sendRequest].
Future<bool> confirmSendFriendRequestIfFlagged({
  required BuildContext context,
  required Map<String, dynamic>? userData,
}) async {
  if (!isPubliclyFlagged(userData)) return true;

  final confirmed = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: const Text('Send friend request?'),
      content: const Text(
        'This account has a safety warning. Do you still want to send a friend request?',
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(ctx, false),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(ctx, true),
          style: FilledButton.styleFrom(
            backgroundColor: const Color(0xFF5548F5),
            foregroundColor: Colors.white,
          ),
          child: const Text('Send Anyway'),
        ),
      ],
    ),
  );
  return confirmed == true;
}
