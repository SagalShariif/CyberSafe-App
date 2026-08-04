import 'package:flutter/material.dart';

import 'admin_high_risk_users_panel.dart';
import 'admin_shared.dart';

class AdminHighRiskUsersPage extends StatelessWidget {
  const AdminHighRiskUsersPage({super.key});

  @override
  Widget build(BuildContext context) {
    return AdminAuthShell(
      title: 'High-Risk Users',
      child: LayoutBuilder(
        builder: (context, constraints) {
          final wide = constraints.maxWidth >= 900;
          return AdminPageScaffold(
            children: [
              const Text(
                'High-Risk Users',
                style: TextStyle(
                  fontSize: 24,
                  fontWeight: FontWeight.w800,
                  color: adminInk,
                  letterSpacing: -0.3,
                ),
              ),
              const SizedBox(height: 6),
              const Text(
                'Users flagged for elevated bullying risk or review.',
                style: TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w500,
                  color: adminMuted,
                ),
              ),
              const SizedBox(height: 16),
              AdminContentShell(
                children: [
                  AdminHighRiskUsersPanel(wide: wide),
                ],
              ),
            ],
          );
        },
      ),
    );
  }
}