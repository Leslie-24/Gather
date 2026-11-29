import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../app/theme/app_colors.dart';
import '../../../app/theme/app_theme.dart';
import '../../../core/widgets/cards.dart';
import '../../../core/widgets/feedback.dart';
import '../../../core/widgets/gather_header.dart';
import '../../../core/widgets/states.dart';
import '../../authentication/data/auth_repository.dart';

const _prefs = [
  ('push', 'Push notifications', 'Master switch for this device. In-app notifications are always kept.'),
  ('responsibilities', 'Responsibilities', 'Assignments, confirmations, handovers and rescue alerts'),
  ('events', 'Events', 'Reminders, invitations, changes and cancellations'),
  ('tasks', 'Tasks', 'New assignments, upcoming deadlines and overdue tasks'),
  ('announcements', 'Announcements', 'New announcements and acknowledgment reminders'),
  ('availability', 'Availability', 'New polls and confirmed times'),
  ('reports', 'Reports', 'Completion reports and missed-event notices'),
  ('groups', 'Groups', 'Invitations and new members'),
];

class NotificationSettingsScreen extends ConsumerWidget {
  const NotificationSettingsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final user = ref.watch(currentUserProvider);
    return Scaffold(
      appBar: const DetailAppBar(title: 'Notification preferences'),
      body: AsyncView(
        value: user,
        data: (u) {
          if (u == null) return const SizedBox.shrink();
          final m = u.prefs.toMap();
          return ListView(
            padding: const EdgeInsets.all(AppSpacing.margin),
            children: [
              GCard(
                padding: const EdgeInsets.symmetric(vertical: 6),
                child: Column(
                  children: [
                    for (final p in _prefs)
                      SwitchListTile(
                        value: m[p.$1] as bool,
                        title: Text(p.$2, style: AppText.labelLg),
                        subtitle: Text(p.$3, style: AppText.bodySm),
                        onChanged: p.$1 != 'push' && m['push'] == false
                            ? null
                            : (v) => runAction(context, () => ref.read(authRepositoryProvider).updatePrefs(u.id, u.prefs.copyWithKey(p.$1, v))),
                      ),
                  ],
                ),
              ),
              const SizedBox(height: 12),
              Text('Android may also require notification permission for Gather in system settings.', style: AppText.bodySm),
            ],
          );
        },
      ),
    );
  }
}
