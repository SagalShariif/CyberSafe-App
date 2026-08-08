import 'package:flutter/material.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:livekit_client/livekit_client.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'firebase_options.dart';
import 'config/supabase_config.dart';

import 'pages/register_page.dart';
import 'widgets/auth_gate.dart';
import 'pages/feed_page.dart';
import 'pages/create_post_page.dart';
import 'pages/profile_page.dart';
import 'pages/notifications_page.dart';
import 'pages/friend_requests_page.dart';
import 'pages/messages_page.dart';
import 'pages/admin_page.dart';
import 'pages/admin/admin_statistics_page.dart';
import 'pages/admin/admin_high_risk_users_page.dart';
import 'pages/admin/admin_flagged_comments_page.dart';
import 'pages/admin/admin_reports_page.dart';
import 'pages/activity_page.dart';
import 'pages/settings_page.dart';
import 'pages/live_moderation_page.dart';
import 'pages/live_lobby_page.dart';
import 'pages/safety_warnings_page.dart';
import 'theme/app_theme.dart';
import 'theme/theme_controller.dart';
import 'utils/post_navigation.dart';
import 'pages/calls_history_page.dart';
import 'widgets/call_history_host.dart';
import 'widgets/incoming_call_host.dart';

final GlobalKey<NavigatorState> appNavigatorKey = GlobalKey<NavigatorState>();

void main() async {
  WidgetsFlutterBinding.ensureInitialized();

  await Firebase.initializeApp(options: DefaultFirebaseOptions.currentPlatform);

  final app = Firebase.app();
  debugPrint(
    'Firebase initialized: projectId=${app.options.projectId}, appId=${app.options.appId}',
  );

  // Once per process — required before LiveKit Room APIs (calls + Live).
  await LiveKitClient.initialize();
  debugPrint('LiveKitClient.initialize complete');

  if (SupabaseConfig.isConfigured) {
    await Supabase.initialize(
      url: SupabaseConfig.url,
      publishableKey: SupabaseConfig.publishableKey,
    );
    debugPrint('Supabase initialized: url=${SupabaseConfig.url}');
  } else {
    debugPrint(
      'Supabase not configured — set url/publishableKey in lib/config/supabase_config.dart',
    );
  }

  await ThemeController.instance.load();

  runApp(const CyberSafeApp());
}

class CyberSafeApp extends StatelessWidget {
  const CyberSafeApp({super.key});

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: ThemeController.instance,
      builder: (context, _) {
        return MaterialApp(
          title: 'CyberSafe',
          debugShowCheckedModeBanner: false,
          navigatorKey: appNavigatorKey,
          theme: AppTheme.light,
          darkTheme: AppTheme.dark,
          themeMode: ThemeController.instance.themeMode,
          builder: (context, child) {
            return IncomingCallHost(
              navigatorKey: appNavigatorKey,
              child: CallHistoryHost(
                child: child ?? const SizedBox.shrink(),
              ),
            );
          },
          home: const AuthGate(),
          routes: {
            '/login': (context) => const AuthGate(),
            '/register': (context) => const RegisterPage(),
            '/feed': (context) => const FeedPage(),
            '/create-post': (context) => const CreatePostPage(),
            '/profile': (context) => const ProfilePage(),
            '/notifications': (context) => const NotificationsPage(),
            '/friend-requests': (context) => const FriendRequestsPage(),
            '/messages': (context) => const MessagesPage(),
            '/calls': (context) => const CallsHistoryPage(),
            '/activity': (context) => const ActivityPage(),
            '/admin': (context) => const AdminPage(),
            '/admin/statistics': (context) => const AdminStatisticsPage(),
            '/admin/high-risk-users': (context) =>
                const AdminHighRiskUsersPage(),
            '/admin/flagged-comments': (context) =>
                const AdminFlaggedCommentsPage(),
            '/admin/reports': (context) => const AdminReportsPage(),
            '/settings': (context) => const SettingsPage(),
            '/live-moderation': (context) => const LiveModerationPage(),
            '/live': (context) => const LiveLobbyPage(),
            '/safety-warnings': (context) => const SafetyWarningsPage(),
          },
          onGenerateRoute: (settings) {
            final name = settings.name ?? '';
            final match = RegExp(r'^/post/([^/]+)/?$').firstMatch(name);
            if (match != null) {
              final postId = Uri.decodeComponent(match.group(1)!);
              return MaterialPageRoute<void>(
                settings: settings,
                builder: (_) => PostDeepLinkPage(postId: postId),
              );
            }
            return null;
          },
        );
      },
    );
  }
}
