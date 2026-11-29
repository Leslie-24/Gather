import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../app/theme/app_colors.dart';
import '../../../app/theme/app_theme.dart';
import '../../../core/utils/formatters.dart';
import '../../../core/widgets/feedback.dart';
import '../../../core/widgets/gather_header.dart';
import '../../../core/widgets/states.dart';
import '../../authentication/data/auth_repository.dart';
import '../data/notification_repository.dart';
import '../domain/app_notification.dart';

class NotificationsScreen extends ConsumerWidget {
  const NotificationsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final uid = ref.watch(currentUidProvider);
    final list = ref.watch(notificationsProvider);
    final limit = ref.watch(notificationLimitProvider);
    final repo = ref.read(notificationRepositoryProvider);
    return Scaffold(
      appBar: DetailAppBar(
        title: 'Notifications',
        actions: [
          IconButton(tooltip: 'Preferences', onPressed: () => context.push('/notifications/settings'), icon: const Icon(Icons.tune)),
          TextButton(
            onPressed: uid == null ? null : () => runAction(context, () => repo.markAllRead(uid), success: 'All caught up.'),
            child: const Text('Mark all read'),
          ),
        ],
      ),
      body: AsyncView(
        value: list,
        data: (items) {
          if (items.isEmpty) {
            return const EmptyState(
              icon: Icons.notifications_none_rounded,
              title: 'No notifications',
              message: 'Reminders, handover requests and announcements will appear here.',
            );
          }
          return NotificationListener<ScrollNotification>(
            onNotification: (n) {
              if (n.metrics.pixels > n.metrics.maxScrollExtent - 200 && items.length >= limit) {
                ref.read(notificationLimitProvider.notifier).more();
              }
              return false;
            },
            child: ListView.separated(
              padding: const EdgeInsets.symmetric(vertical: 8),
              itemCount: items.length,
              separatorBuilder: (_, _) => const Divider(indent: 72),
              itemBuilder: (_, i) => _Tile(n: items[i], uid: uid!),
            ),
          );
        },
      ),
    );
  }
}

class _Tile extends ConsumerWidget {
  const _Tile({required this.n, required this.uid});
  final AppNotification n;
  final String uid;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final repo = ref.read(notificationRepositoryProvider);
    return Dismissible(
      key: ValueKey(n.id),
      direction: DismissDirection.endToStart,
      background: Container(
        alignment: Alignment.centerRight,
        padding: const EdgeInsets.only(right: 24),
        color: AppColors.coralBg,
        child: const Icon(Icons.delete_outline, color: AppColors.coral),
      ),
      onDismissed: (_) => repo.delete(uid, n.id),
      child: ListTile(
        tileColor: n.read ? null : AppColors.lightGreen.withValues(alpha: 0.5),
        leading: CircleAvatar(
          backgroundColor: n.isUrgent ? AppColors.coralBg : AppColors.lightGreen,
          child: Icon(n.icon, color: n.isUrgent ? AppColors.coral : AppColors.forest, size: 20),
        ),
        title: Text(n.title, style: n.read ? AppText.labelLg.copyWith(fontWeight: FontWeight.w500) : AppText.labelLg),
        subtitle: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(n.body, style: AppText.bodyMd.copyWith(color: AppColors.onSurfaceVariant)),
            if (n.createdAt != null) Text(Fmt.ago(n.createdAt!), style: AppText.bodySm),
          ],
        ),
        trailing: n.read
            ? null
            : Container(
                width: 8,
                height: 8,
                decoration: const BoxDecoration(color: AppColors.forest, shape: BoxShape.circle),
              ),
        onTap: () {
          if (!n.read) repo.markRead(uid, n.id);
          if (n.route.startsWith('/')) context.push(n.route);
        },
      ),
    );
  }
}
