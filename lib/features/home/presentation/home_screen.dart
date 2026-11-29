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
import '../../agenda/data/agenda_providers.dart';
import '../../agenda/domain/agenda.dart';
import '../../announcements/data/announcement_repository.dart';
import '../../announcements/domain/announcement.dart';
import '../../authentication/data/auth_repository.dart';
import '../../events/data/event_repository.dart';
import '../../events/domain/event_models.dart';
import '../../groups/data/group_repository.dart';
import '../../responsibilities/data/responsibility_repository.dart';
import '../../responsibilities/domain/handover.dart';
import '../../tasks/data/task_repository.dart';
import '../../tasks/domain/event_task.dart';

class HomeScreen extends ConsumerWidget {
  const HomeScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final user = ref.watch(currentUserProvider).asData?.value;
    final now = DateTime.now();
    final today = dateOnly(now);
    final todayOcc = ref.watch(occurrencesInRangeProvider((from: today, to: today.add(const Duration(days: 1)))));
    final agenda = ref.watch(agendaProvider);
    final handovers = ref.watch(incomingHandoversProvider).asData?.value ?? const <Handover>[];
    final tasks = ref.watch(myTasksProvider).asData?.value ?? const <EventTask>[];
    final memberships = ref.watch(myMembershipsProvider);

    final items = agenda.asData?.value ?? const <AgendaItem>[];
    final direct = items.where((i) => i.kind == AgendaKind.responsible).take(3).toList();
    final todays = (todayOcc.asData?.value ?? const <Occurrence>[]).where((o) => o.status != EventStatus.cancelled).toList();

    return Scaffold(
      appBar: const GatherHeader(section: 'Home'),
      body: RefreshIndicator(
        onRefresh: () async => ref.invalidate(myMembershipsProvider),
        child: ListView(
          padding: const EdgeInsets.fromLTRB(AppSpacing.margin, 16, AppSpacing.margin, AppSpacing.navClearance),
          children: [
            Row(
              children: [
                const Icon(Icons.eco_outlined, size: 16, color: AppColors.onSurfaceVariant),
                const SizedBox(width: 6),
                Text(Fmt.dayLong(now), style: AppText.bodyMd.copyWith(color: AppColors.onSurfaceVariant)),
              ],
            ),
            const SizedBox(height: 4),
            Text('${Fmt.greeting(now)}, ${user?.firstName ?? ''}', style: AppText.headlineXl),
            const SizedBox(height: 14),
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: [
                  _Counter(dot: AppColors.forest, value: todays.length, label: 'Events Today', onTap: () => context.go('/calendar')),
                  const SizedBox(width: 8),
                  _Counter(
                    dot: const Color(0xFFF2A65A),
                    value: items.where((i) => i.kind == AgendaKind.responsible).length,
                    label: 'Direct Roles',
                    onTap: () => context.go('/agenda'),
                  ),
                  const SizedBox(width: 8),
                  _Counter(
                    icon: Icons.swap_horiz,
                    value: handovers.length,
                    label: 'Handovers',
                    urgent: handovers.isNotEmpty,
                    onTap: () => context.go('/agenda'),
                  ),
                ],
              ),
            ),
            if (memberships.asData?.value.isEmpty ?? false) ...[
              const SizedBox(height: 24),
              GCard(
                child: EmptyState(
                  icon: Icons.groups_2_outlined,
                  title: 'Start by joining a group',
                  message: 'Create a group for your family, choir, cooperative or committee — or join one with an invitation code.',
                  actionLabel: 'Join with a code',
                  onAction: () => context.push('/groups/join'),
                ),
              ),
            ],
            for (final h in handovers.take(2)) ...[const SizedBox(height: 16), _HandoverCard(h: h)],
            if (direct.isNotEmpty) ...[
              SectionHeader(
                title: 'Direct Responsibilities',
                icon: Icons.shield_outlined,
                trailing: '${direct.length} Active',
                onTrailing: () => context.go('/agenda'),
              ),
              for (final i in direct) ...[_ResponsibilityCard(item: i), const SizedBox(height: 12)],
            ],
            const _AnnouncementsStrip(),
            SectionHeader(title: "Today's Schedule", icon: Icons.view_agenda_outlined, trailing: 'Full Day', onTrailing: () => context.go('/calendar')),
            AsyncView(
              value: todayOcc,
              data: (_) => todays.isEmpty
                  ? const GCard(
                      child: EmptyState(
                        icon: Icons.wb_sunny_outlined,
                        title: 'A clear day',
                        message: 'Nothing scheduled across your groups today.',
                        compact: true,
                      ),
                    )
                  : GCard(
                      child: Column(
                        children: [
                          for (var i = 0; i < todays.length; i++) ...[if (i > 0) const SizedBox(height: 16), _ScheduleRow(occ: todays[i], uid: user?.id ?? '')],
                        ],
                      ),
                    ),
            ),
            SectionHeader(title: 'Immediate Tasks', icon: Icons.checklist_rounded, trailing: tasks.isEmpty ? null : '${tasks.length} open'),
            if (tasks.isEmpty)
              const GCard(
                child: EmptyState(icon: Icons.task_alt, title: 'All caught up', message: 'No tasks are assigned to you right now.', compact: true),
              )
            else
              GCard(
                child: Column(children: [for (final t in tasks.take(4)) _TaskRow(task: t)]),
              ),
            const _ActivityPulse(),
            const SizedBox(height: 20),
            Row(
              children: [
                Expanded(
                  child: PrimaryButton(label: 'New Event', icon: Icons.add_circle_outline, onPressed: () => context.push('/events/new')),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: SecondaryButton(label: 'New Group', icon: Icons.group_add_outlined, onPressed: () => context.push('/groups/new')),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _Counter extends StatelessWidget {
  const _Counter({required this.value, required this.label, this.dot, this.icon, this.urgent = false, this.onTap});
  final int value;
  final String label;
  final Color? dot;
  final IconData? icon;
  final bool urgent;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final bg = urgent ? AppColors.coralBg : AppColors.lightGreen;
    final fg = urgent ? AppColors.coral : AppColors.charcoal;
    return Material(
      color: bg,
      shape: const StadiumBorder(),
      child: InkWell(
        customBorder: const StadiumBorder(),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
          child: Row(
            children: [
              if (dot != null)
                Container(
                  width: 8,
                  height: 8,
                  decoration: BoxDecoration(color: dot, shape: BoxShape.circle),
                ),
              if (icon != null) Icon(icon, size: 16, color: fg),
              const SizedBox(width: 8),
              Text('$value', style: AppText.labelLg.copyWith(color: fg)),
              const SizedBox(width: 6),
              Text(label, style: AppText.bodyMd.copyWith(color: fg)),
            ],
          ),
        ),
      ),
    );
  }
}

class _HandoverCard extends ConsumerWidget {
  const _HandoverCard({required this.h});
  final Handover h;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return GCard(
      rail: const Color(0xFFF2A65A),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const StatusPill('Transfer Request', tone: PillTone.pending, uppercase: true),
              const SizedBox(width: 8),
              Expanded(
                child: Text(h.groupName, style: AppText.bodyMd, overflow: TextOverflow.ellipsis),
              ),
              MemberAvatar(name: h.fromName, photoUrl: h.fromPhotoUrl, size: 40),
            ],
          ),
          const SizedBox(height: 8),
          Text(h.eventTitle, style: AppText.headlineMd),
          const SizedBox(height: 4),
          Text(
            '${h.fromName} requested transfer of the ${h.roleLabel.toLowerCase()} role to you · ${Fmt.dateTime(h.start)}',
            style: AppText.bodyMd.copyWith(color: AppColors.onSurfaceVariant),
          ),
          if (h.reason.isNotEmpty)
            Text(
              '“${h.reason}”',
              style: AppText.bodyMd.copyWith(fontStyle: FontStyle.italic, color: AppColors.onSurfaceVariant),
            ),
          const SizedBox(height: 12),
          Row(
            children: [
              PrimaryButton(label: 'Review & Accept', icon: Icons.verified_outlined, expand: false, onPressed: () => context.push('/handover/${h.id}')),
              const SizedBox(width: 8),
              SecondaryButton(
                label: 'Decline',
                expand: false,
                onPressed: () async {
                  final note = await promptText(context, title: 'Decline handover', hint: 'Optional note for ${h.fromName}', confirm: 'Decline');
                  if (note == null || !context.mounted) return;
                  await runAction(
                    context,
                    () => ref.read(responsibilityRepositoryProvider).respondHandover(h.id, accept: false, note: note),
                    success: 'Handover declined.',
                  );
                },
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _ResponsibilityCard extends StatelessWidget {
  const _ResponsibilityCard({required this.item});
  final AgendaItem item;

  @override
  Widget build(BuildContext context) {
    final status = ResponsibilityStatus.parse(item.status);
    return GCard(
      rail: AppColors.railFor(item.groupId),
      onTap: () => context.push('/occurrence/${item.occurrenceId}'),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const StatusPill('Lead Organizer', tone: PillTone.confirmed, uppercase: true, icon: Icons.circle),
              const Spacer(),
              const Icon(Icons.schedule, size: 15, color: AppColors.onSurfaceVariant),
              const SizedBox(width: 4),
              Text('${Fmt.relativeDay(item.start)}, ${Fmt.time(item.start)}', style: AppText.monoTime),
            ],
          ),
          const SizedBox(height: 8),
          Text(item.title, style: AppText.headlineMd),
          const SizedBox(height: 2),
          Row(
            children: [
              const Icon(Icons.place_outlined, size: 15, color: AppColors.onSurfaceVariant),
              const SizedBox(width: 4),
              Expanded(
                child: Text(
                  [item.location, item.groupName].where((s) => s.isNotEmpty).join(' · '),
                  style: AppText.bodyMd.copyWith(color: AppColors.onSurfaceVariant),
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ],
          ),
          if (status != ResponsibilityStatus.confirmed) ...[const SizedBox(height: 10), ResponsibilityPill(status)],
        ],
      ),
    );
  }
}

class _ScheduleRow extends StatelessWidget {
  const _ScheduleRow({required this.occ, required this.uid});
  final Occurrence occ;
  final String uid;

  @override
  Widget build(BuildContext context) {
    final lead = occ.isResponsible(uid);
    return InkWell(
      onTap: () => context.push('/occurrence/${occ.id}'),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(width: 76, child: Text(Fmt.time(occ.start), style: AppText.monoTime)),
          Padding(
            padding: const EdgeInsets.only(top: 4, right: 12),
            child: Container(
              width: 10,
              height: 10,
              decoration: BoxDecoration(color: AppColors.railFor(occ.groupId), shape: BoxShape.circle),
            ),
          ),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(occ.title, style: AppText.headlineSm),
                Text('${occ.groupName} · ${occ.location.isNotEmpty ? occ.location : Fmt.duration(occ.end.difference(occ.start))}', style: AppText.bodySm),
              ],
            ),
          ),
          if (lead) const StatusPill('Your Lead', tone: PillTone.responsible),
        ],
      ),
    );
  }
}

class _TaskRow extends ConsumerWidget {
  const _TaskRow({required this.task});
  final EventTask task;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final user = ref.watch(currentUserProvider).asData?.value;
    final overdue = task.isOverdue();
    return InkWell(
      onTap: () => context.push('/occurrence/${task.occurrenceId}'),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Checkbox(
              value: task.completed,
              onChanged: user == null
                  ? null
                  : (v) => runAction(
                      context,
                      () => ref.read(taskRepositoryProvider).setCompleted(task, completed: v ?? false, uid: user.id, name: user.displayName),
                    ),
            ),
            Expanded(
              child: Padding(
                padding: const EdgeInsets.only(top: 10),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(task.title, style: AppText.bodyLg),
                    const SizedBox(height: 4),
                    Wrap(
                      spacing: 8,
                      children: [
                        if (task.eventTitle != null) StatusPill(task.eventTitle!),
                        if (task.dueAt != null)
                          Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(Icons.timer_outlined, size: 14, color: overdue ? AppColors.coral : AppColors.muted),
                              const SizedBox(width: 2),
                              Text(
                                '${overdue ? 'Overdue' : 'Due'} ${Fmt.relativeDay(task.dueAt!)} ${Fmt.time(task.dueAt!)}',
                                style: AppText.labelMd.copyWith(color: overdue ? AppColors.coral : AppColors.muted),
                              ),
                            ],
                          ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _AnnouncementsStrip extends ConsumerWidget {
  const _AnnouncementsStrip();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final uid = ref.watch(currentUidProvider) ?? '';
    final list = (ref.watch(myAnnouncementsProvider).asData?.value ?? const <Announcement>[])
        .where((a) => a.requireAck && a.authorId != uid && a.isTargeted(uid))
        .take(3)
        .toList();
    if (list.isEmpty) return const SizedBox.shrink();
    return Column(children: [for (final a in list) _AckCard(a: a)]);
  }
}

class _AckCard extends ConsumerWidget {
  const _AckCard({required this.a});
  final Announcement a;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final receipt = ref.watch(myReceiptProvider(a.id)).asData?.value;
    if (receipt?.acknowledged ?? false) return const SizedBox.shrink();
    final user = ref.watch(currentUserProvider).asData?.value;
    return Padding(
      padding: const EdgeInsets.only(top: 16),
      child: GCard(
        color: AppColors.lightGreen,
        onTap: () => context.push('/announcement/${a.id}'),
        child: Row(
          children: [
            Container(
              width: 40,
              height: 40,
              decoration: const BoxDecoration(color: AppColors.charcoal, shape: BoxShape.circle),
              child: const Icon(Icons.campaign_outlined, color: AppColors.white, size: 20),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(a.title, style: AppText.labelLg, maxLines: 2, overflow: TextOverflow.ellipsis),
                  Text(a.groupName, style: AppText.bodySm),
                ],
              ),
            ),
            PillAction(
              label: 'Acknowledge (${a.ackCount}/${a.targetCount})',
              icon: Icons.check,
              onPressed: user == null
                  ? null
                  : () =>
                        runAction(context, () => ref.read(announcementRepositoryProvider).acknowledge(a, user.id, user.displayName), success: 'Acknowledged.'),
            ),
          ],
        ),
      ),
    );
  }
}

class _ActivityPulse extends ConsumerWidget {
  const _ActivityPulse();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final logs = ref.watch(activityProvider).asData?.value ?? const [];
    if (logs.isEmpty) return const SizedBox.shrink();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SectionHeader(title: 'Group Activity Pulse', icon: Icons.donut_large_outlined, trailing: 'Live'),
        for (final l in logs.take(4))
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: GCard(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
              onTap: l.occurrenceId == null ? () => context.push('/groups/${l.groupId}') : () => context.push('/occurrence/${l.occurrenceId}'),
              child: Row(
                children: [
                  MemberAvatar(name: l.actorName, size: 34),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(l.message, style: AppText.bodyMd, maxLines: 1, overflow: TextOverflow.ellipsis),
                        Text(l.createdAt == null ? '' : Fmt.ago(l.createdAt!), style: AppText.bodySm),
                      ],
                    ),
                  ),
                  const Icon(Icons.chevron_right, color: AppColors.muted),
                ],
              ),
            ),
          ),
      ],
    );
  }
}
