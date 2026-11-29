import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/services/firebase_bootstrap.dart';
import '../../features/agenda/presentation/agenda_screen.dart';
import '../../features/announcements/presentation/announcement_detail_screen.dart';
import '../../features/announcements/presentation/announcement_form_screen.dart';
import '../../features/authentication/data/auth_repository.dart';
import '../../features/authentication/presentation/forgot_password_screen.dart';
import '../../features/authentication/presentation/login_screen.dart';
import '../../features/authentication/presentation/register_screen.dart';
import '../../features/authentication/presentation/setup_required_screen.dart';
import '../../features/authentication/presentation/verify_email_screen.dart';
import '../../features/availability/presentation/create_proposal_screen.dart';
import '../../features/availability/presentation/my_availability_screen.dart';
import '../../features/availability/presentation/proposal_detail_screen.dart';
import '../../features/calendar/presentation/calendar_screen.dart';
import '../../features/events/presentation/complete_event_screen.dart';
import '../../features/events/presentation/event_form_screen.dart';
import '../../features/events/presentation/event_history_screen.dart';
import '../../features/events/presentation/event_report_screen.dart';
import '../../features/events/presentation/occurrence_detail_screen.dart';
import '../../features/groups/presentation/create_group_screen.dart';
import '../../features/groups/presentation/edit_group_screen.dart';
import '../../features/groups/presentation/group_detail_screen.dart';
import '../../features/groups/presentation/groups_screen.dart';
import '../../features/groups/presentation/join_group_screen.dart';
import '../../features/home/presentation/home_screen.dart';
import '../../features/notifications/presentation/notification_settings_screen.dart';
import '../../features/notifications/presentation/notifications_screen.dart';
import '../../features/profile/presentation/account_settings_screen.dart';
import '../../features/profile/presentation/edit_profile_screen.dart';
import '../../features/profile/presentation/profile_screen.dart';
import '../../features/reports/presentation/reliability_screen.dart';
import '../../features/responsibilities/presentation/handover_screen.dart';
import 'app_shell.dart';

final rootNavigatorKey = GlobalKey<NavigatorState>();

/// Re-evaluates redirects whenever the auth user changes.
class _AuthRefresh extends ChangeNotifier {
  _AuthRefresh(Ref ref) {
    ref.listen<AsyncValue<User?>>(authStateProvider, (_, _) => notifyListeners());
  }
}

const _authRoutes = {'/login', '/register', '/forgot-password'};

String? authRedirect({required bool configured, required AsyncValue<User?> auth, required Uri uri}) {
  final loc = uri.path;
  if (!configured) return loc == '/setup' ? null : '/setup';
  if (auth.isLoading && !auth.hasValue) return loc == '/splash' ? null : '/splash';
  final user = auth.asData?.value;
  if (user == null) return _authRoutes.contains(loc) ? null : '/login';
  if (!user.emailVerified) return loc == '/verify-email' ? null : '/verify-email';
  if (_authRoutes.contains(loc) || loc == '/verify-email' || loc == '/splash' || loc == '/setup' || loc == '/') return '/home';
  if (loc == '/join') return '/groups/join?${uri.query}';
  return null;
}

final routerProvider = Provider<GoRouter>((ref) {
  final refresh = _AuthRefresh(ref);
  ref.onDispose(refresh.dispose);
  final boot = ref.read(firebaseBootstrapProvider);

  return GoRouter(
    navigatorKey: rootNavigatorKey,
    initialLocation: '/splash',
    refreshListenable: refresh,
    redirect: (context, state) => authRedirect(configured: boot.configured, auth: ref.read(authStateProvider), uri: state.uri),
    routes: [
      GoRoute(path: '/splash', builder: (_, _) => const _Splash()),
      GoRoute(
        path: '/setup',
        builder: (_, _) => SetupRequiredScreen(error: boot.error ?? 'Firebase not configured'),
      ),
      GoRoute(path: '/login', builder: (_, _) => const LoginScreen()),
      GoRoute(path: '/register', builder: (_, _) => const RegisterScreen()),
      GoRoute(path: '/forgot-password', builder: (_, _) => const ForgotPasswordScreen()),
      GoRoute(path: '/verify-email', builder: (_, _) => const VerifyEmailScreen()),
      GoRoute(
        path: '/join',
        builder: (_, s) => JoinGroupScreen(initialCode: s.uri.queryParameters['code']),
      ),
      StatefulShellRoute.indexedStack(
        builder: (context, state, shell) => AppShell(shell: shell),
        branches: [
          StatefulShellBranch(
            routes: [GoRoute(path: '/home', builder: (_, _) => const HomeScreen())],
          ),
          StatefulShellBranch(
            routes: [GoRoute(path: '/calendar', builder: (_, _) => const CalendarScreen())],
          ),
          StatefulShellBranch(
            routes: [GoRoute(path: '/agenda', builder: (_, _) => const AgendaScreen())],
          ),
          StatefulShellBranch(
            routes: [
              GoRoute(
                path: '/groups',
                builder: (_, s) => GroupsScreen(initialTab: s.uri.queryParameters['tab']),
              ),
            ],
          ),
          StatefulShellBranch(
            routes: [GoRoute(path: '/profile', builder: (_, _) => const ProfileScreen())],
          ),
        ],
      ),
      GoRoute(path: '/notifications', builder: (_, _) => const NotificationsScreen()),
      GoRoute(path: '/notifications/settings', builder: (_, _) => const NotificationSettingsScreen()),
      GoRoute(path: '/groups/new', builder: (_, _) => const CreateGroupScreen()),
      GoRoute(
        path: '/groups/join',
        builder: (_, s) => JoinGroupScreen(initialCode: s.uri.queryParameters['code']),
      ),
      GoRoute(
        path: '/groups/:groupId',
        builder: (_, s) => GroupDetailScreen(groupId: s.pathParameters['groupId']!, initialTab: s.uri.queryParameters['tab']),
        routes: [
          GoRoute(
            path: 'edit',
            builder: (_, s) => EditGroupScreen(groupId: s.pathParameters['groupId']!),
          ),
          GoRoute(
            path: 'history',
            builder: (_, s) => EventHistoryScreen(groupId: s.pathParameters['groupId']!),
          ),
          GoRoute(
            path: 'reliability',
            builder: (_, s) => ReliabilityScreen(groupId: s.pathParameters['groupId']!),
          ),
          GoRoute(
            path: 'announcements/new',
            builder: (_, s) => AnnouncementFormScreen(groupId: s.pathParameters['groupId']!),
          ),
          GoRoute(
            path: 'availability/new',
            builder: (_, s) => CreateProposalScreen(groupId: s.pathParameters['groupId']!),
          ),
        ],
      ),
      GoRoute(
        path: '/events/new',
        builder: (_, s) => EventFormScreen(groupId: s.uri.queryParameters['groupId'], initialDate: DateTime.tryParse(s.uri.queryParameters['date'] ?? '')),
      ),
      GoRoute(
        path: '/occurrence/:id',
        builder: (_, s) => OccurrenceDetailScreen(occurrenceId: s.pathParameters['id']!),
        routes: [
          GoRoute(
            path: 'edit',
            builder: (_, s) => EventFormScreen(occurrenceId: s.pathParameters['id'], seriesScope: s.uri.queryParameters['scope'] == 'series'),
          ),
          GoRoute(
            path: 'complete',
            builder: (_, s) => CompleteEventScreen(occurrenceId: s.pathParameters['id']!),
          ),
          GoRoute(
            path: 'report',
            builder: (_, s) => EventReportScreen(occurrenceId: s.pathParameters['id']!),
          ),
        ],
      ),
      GoRoute(
        path: '/handover/:id',
        builder: (_, s) => HandoverScreen(handoverId: s.pathParameters['id']!),
      ),
      GoRoute(
        path: '/announcement/:id',
        builder: (_, s) => AnnouncementDetailScreen(announcementId: s.pathParameters['id']!),
        routes: [
          GoRoute(
            path: 'edit',
            builder: (_, s) => AnnouncementFormScreen(announcementId: s.pathParameters['id']),
          ),
        ],
      ),
      GoRoute(
        path: '/availability/:id',
        builder: (_, s) => ProposalDetailScreen(proposalId: s.pathParameters['id']!),
      ),
      GoRoute(path: '/profile/edit', builder: (_, _) => const EditProfileScreen()),
      GoRoute(path: '/profile/availability', builder: (_, _) => const MyAvailabilityScreen()),
      GoRoute(path: '/profile/account', builder: (_, _) => const AccountSettingsScreen()),
    ],
    errorBuilder: (context, state) => Scaffold(
      appBar: AppBar(),
      body: Center(child: Text('Page not found: ${state.uri.path}')),
    ),
  );
});

class _Splash extends StatelessWidget {
  const _Splash();
  @override
  Widget build(BuildContext context) => const Scaffold(body: Center(child: CircularProgressIndicator(strokeWidth: 2.5)));
}
