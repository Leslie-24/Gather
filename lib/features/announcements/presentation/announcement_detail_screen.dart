import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../app/theme/app_colors.dart';
import '../../../app/theme/app_theme.dart';
import '../../../core/utils/formatters.dart';
import '../../../core/widgets/avatars.dart';
import '../../../core/widgets/buttons.dart';
import '../../../core/widgets/cards.dart';
import '../../../core/widgets/feedback.dart';
import '../../../core/widgets/gather_header.dart';
import '../../../core/widgets/states.dart';
import '../../../core/widgets/status_chip.dart';
import '../../authentication/data/auth_repository.dart';
import '../../groups/data/group_repository.dart';
import '../data/announcement_repository.dart';
import '../domain/announcement.dart';

class AnnouncementDetailScreen extends ConsumerStatefulWidget {
  const AnnouncementDetailScreen({super.key, required this.announcementId});
  final String announcementId;

  @override
  ConsumerState<AnnouncementDetailScreen> createState() => _AnnouncementDetailScreenState();
}

class _AnnouncementDetailScreenState extends ConsumerState<AnnouncementDetailScreen> {
  bool _marked = false;

  void _markSeen(Announcement a) {
    if (_marked) return;
    final user = ref.read(currentUserProvider).asData?.value;
    if (user == null || a.authorId == user.id) return;
    _marked = true;
    ref.read(announcementRepositoryProvider).markSeen(a, user.id, user.displayName);
  }

  @override
  Widget build(BuildContext context) {
    final a = ref.watch(announcementProvider(widget.announcementId));
    final user = ref.watch(currentUserProvider).asData?.value;
    return Scaffold(
      appBar: const DetailAppBar(title: 'Announcement'),
      body: AsyncView(
        value: a,
        data: (a) {
          if (a == null) return const EmptyState(icon: Icons.campaign_outlined, title: 'Announcement removed', message: 'It was deleted by an administrator.');
          WidgetsBinding.instance.addPostFrameCallback((_) => _markSeen(a));
          final me = ref.watch(myMembershipProvider(a.groupId));
          final isAdmin = me?.role.isAdmin ?? false;
          final receipt = ref.watch(myReceiptProvider(a.id)).asData?.value;
          return ListView(
            padding: const EdgeInsets.all(AppSpacing.margin),
            children: [
              GCard(
                rail: a.pinned ? AppColors.peachDeep : AppColors.forest,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        StatusPill(a.groupName, icon: Icons.groups_outlined),
                        const Spacer(),
                        if (a.createdAt != null) Text(Fmt.ago(a.createdAt!), style: AppText.bodySm),
                      ],
                    ),
                    const SizedBox(height: 10),
                    Text(a.title, style: AppText.headlineLg),
                    const SizedBox(height: 8),
                    SelectableText(a.body, style: AppText.bodyLg),
                    const SizedBox(height: 12),
                    Row(
                      children: [
                        MemberAvatar(name: a.authorName, size: 26),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            'Posted by ${a.authorName}${a.audience == 'selected' ? ' · ${a.targetUserIds.length} selected members' : ''}',
                            style: AppText.bodySm,
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 16),
              if (a.requireAck && user != null && a.authorId != user.id && a.isTargeted(user.id))
                receipt?.acknowledged ?? false
                    ? InsetPanel(
                        color: AppColors.lightGreen,
                        child: Row(
                          children: [
                            const Icon(Icons.verified, color: AppColors.forest),
                            const SizedBox(width: 8),
                            Text(
                              'You acknowledged this${receipt!.acknowledgedAt != null ? ' ${Fmt.ago(receipt.acknowledgedAt!)}' : ''}.',
                              style: AppText.labelLg,
                            ),
                          ],
                        ),
                      )
                    : PrimaryButton(
                        label: 'Acknowledge',
                        icon: Icons.check,
                        onPressed: () => runAction(
                          context,
                          () => ref.read(announcementRepositoryProvider).acknowledge(a, user.id, user.displayName),
                          success: 'Acknowledged.',
                        ),
                      ),
              if (isAdmin || a.authorId == user?.id) ...[
                const SizedBox(height: 16),
                _Receipts(a: a),
                const SizedBox(height: 16),
                Row(
                  children: [
                    if (isAdmin)
                      Expanded(
                        child: SecondaryButton(label: 'Edit', icon: Icons.edit_outlined, onPressed: () => context.push('/announcement/${a.id}/edit')),
                      ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: GhostButton(
                        label: 'Delete',
                        icon: Icons.delete_outline,
                        color: AppColors.coral,
                        onPressed: () async {
                          if (!await confirmDialog(context, title: 'Delete announcement?', message: a.title, confirm: 'Delete', destructive: true)) return;
                          if (!context.mounted) return;
                          final ok = await runAction(
                            context,
                            () => ref.read(announcementRepositoryProvider).delete(a.id).then((_) => true),
                            success: 'Deleted.',
                          );
                          if (ok == true && context.mounted) context.pop();
                        },
                      ),
                    ),
                  ],
                ),
              ],
            ],
          );
        },
      ),
    );
  }
}

class _Receipts extends ConsumerWidget {
  const _Receipts({required this.a});
  final Announcement a;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final members = ref.watch(groupMembersProvider(a.groupId)).asData?.value ?? const [];
    final receipts = ref.watch(receiptsProvider((groupId: a.groupId, announcementId: a.id)));
    return GCard(
      child: AsyncView(
        value: receipts,
        loading: const LoadingView(padding: 16),
        data: (list) {
          final rows = receiptStatuses(a, [for (final m in members) (userId: m.userId, name: m.displayName)], list);
          final ack = rows.where((r) => r.status == ReceiptStatus.acknowledged).length;
          final seen = rows.where((r) => r.status == ReceiptStatus.seen).length;
          final unseen = rows.where((r) => r.status == ReceiptStatus.notSeen).length;
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('Receipts', style: AppText.headlineSm),
              const SizedBox(height: 10),
              Row(
                children: [
                  Expanded(
                    child: StatTile(label: 'Acknowledged', value: '$ack'),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: StatTile(label: 'Seen only', value: '$seen'),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: StatTile(label: 'Not seen', value: '$unseen'),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              LabeledProgress(value: rows.isEmpty ? 0 : ack / rows.length),
              const SizedBox(height: 8),
              for (final r in rows)
                ListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  leading: MemberAvatar(name: r.name, size: 30),
                  title: Text(r.name, style: AppText.labelLg),
                  subtitle: r.at == null ? null : Text(Fmt.ago(r.at!), style: AppText.bodySm),
                  trailing: StatusPill(
                    r.status.label,
                    tone: switch (r.status) {
                      ReceiptStatus.acknowledged => PillTone.confirmed,
                      ReceiptStatus.seen => PillTone.pending,
                      ReceiptStatus.notSeen => PillTone.muted,
                    },
                  ),
                ),
            ],
          );
        },
      ),
    );
  }
}
