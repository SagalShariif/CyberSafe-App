import 'package:flutter/material.dart';

import 'admin_flagged_comments_panel.dart';
import 'admin_shared.dart';

class AdminFlaggedCommentsPage extends StatelessWidget {
  const AdminFlaggedCommentsPage({super.key});

  @override
  Widget build(BuildContext context) {
    return AdminAuthShell(
      title: 'Flagged Comments',
      child: LayoutBuilder(
        builder: (context, constraints) {
          final wide = constraints.maxWidth >= 900;
          return AdminPageScaffold(
            children: [
              const Text(
                'Flagged Comments',
                style: TextStyle(
                  fontSize: 24,
                  fontWeight: FontWeight.w800,
                  color: adminInk,
                  letterSpacing: -0.3,
                ),
              ),
              const SizedBox(height: 6),
              const Text(
                'ML-flagged comments awaiting moderation.',
                style: TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w500,
                  color: adminMuted,
                ),
              ),
              const SizedBox(height: 16),
              AdminContentShell(
                children: [
                  AdminFlaggedCommentsPanel(wide: wide),
                ],
              ),
            ],
          );
        },
      ),
    );
  }
}
