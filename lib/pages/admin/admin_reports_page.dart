import 'package:flutter/material.dart';

import 'admin_reports_panel.dart';
import 'admin_shared.dart';

class AdminReportsPage extends StatelessWidget {
  const AdminReportsPage({super.key});

  @override
  Widget build(BuildContext context) {
    return AdminAuthShell(
      title: 'User Reports',
      child: LayoutBuilder(
        builder: (context, constraints) {
          final wide = constraints.maxWidth >= 900;
          return AdminPageScaffold(
            children: [
              const Text(
                'User Reports',
                style: TextStyle(
                  fontSize: 24,
                  fontWeight: FontWeight.w800,
                  color: adminInk,
                  letterSpacing: -0.3,
                ),
              ),
              const SizedBox(height: 6),
              const Text(
                'Reports submitted by users for review.',
                style: TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w500,
                  color: adminMuted,
                ),
              ),
              const SizedBox(height: 16),
              AdminContentShell(
                children: [
                  AdminReportsPanel(wide: wide),
                ],
              ),
            ],
          );
        },
      ),
    );
  }
}
