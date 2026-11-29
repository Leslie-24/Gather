import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:share_plus/share_plus.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../app/theme/app_colors.dart';
import '../../../app/theme/app_theme.dart';
import '../../../core/utils/formatters.dart';
import '../../../core/widgets/avatars.dart';
import '../../../core/widgets/buttons.dart';
import '../../../core/widgets/cards.dart';
import '../../../core/widgets/feedback.dart';
import '../../../core/widgets/gather_header.dart';
import '../../../core/widgets/pickers.dart';
import '../../../core/widgets/states.dart';
import '../../../core/widgets/status_chip.dart';
import '../../announcements/data/announcement_repository.dart';
import '../../authentication/data/auth_repository.dart';
import '../../groups/data/group_repository.dart';
import '../../groups/domain/group_models.dart';
import '../../responsibilities/data/responsibility_repository.dart';
import '../../responsibilities/presentation/handover_request_sheet.dart';
import '../../tasks/data/task_repository.dart';
import '../../tasks/domain/event_task.dart';
import '../../tasks/presentation/task_editor_sheet.dart';
import '../data/event_repository.dart';
import '../domain/event_models.dart';

class OccurrenceDetailScreen extends ConsumerWidget {
  const OccurrenceDetailScreen({super.key, required this.occurrenceId});
  final String occurrenceId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final occ = ref.watch(occurrenceProvider(occurrenceId));
    return occ.when(
      loading: () => const Scaffold(body: LoadingView()),
      error: (e, _) => Scaffold(
        appBar: AppBar(),
        body: ErrorView(error: e),
      ),
      data: (o) {
        if (o == null) {
          return Scaffold(
            appBar: AppBar(),
            body: const EmptyState(icon: Icons.event_busy_outlined, title: 'Event not found', message: 'It may have been deleted or rescheduled.'),
          );
        }
        return _Detail(occ: o);
      },
    );
  }
}

class _Detail extends ConsumerWidget {
  const _Detail({required this.occ});
  final Occurrence occ;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final uid = ref.watch(currentUidProvider) ?? '';
    final me = ref.watch(myMembershipProvider(occ.groupId));
    final isAdmin = me?.role.isAdmin ?? false;
    final canManage = isAdmin || occ.createdBy == uid || occ.primaryId == uid || occ.backupId == uid;
    final canEdit = isAdmin || occ.createdBy == uid;
    final key = (groupId: occ.groupId, occurrenceId: occ.id);

    return Scaffold(
      appBar: DetailAppBar(
        title: 'Event details',
        actions: [
          IconButton(
            tooltip: 'Share',
            icon: const Icon(Icons.ios_share),
            onPressed: () => SharePlus.instance.share(
              ShareParams(
                text:
                    '${occ.title}\n${Fmt.dayLong(occ.start)} · ${Fmt.timeRange(occ.start, occ.end)}${occ.location.isNotEmpty ? '\n${occ.location}' : ''}\n${occ.groupName} on Gather',
              ),
            ),
          ),
          if (canEdit && occ.isUpcoming)
            PopupMenuButton<String>(
              onSelected: (v) => _menu(context, ref, v),
              itemBuilder: (_) => [
                const PopupMenuItem(value: 'edit', child: Text('Edit event')),
                const PopupMenuItem(value: 'cancel', child: Text('Cancel event')),
                if (occ.isRecurring) const PopupMenuItem(value: 'cancelSeries', child: Text('Cancel entire series')),
                const PopupMenuItem(value: 'delete', child: Text('Delete event permanently')),
              ],
            ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(AppSpacing.margin, 12, AppSpacing.margin, 32),
        children: [
          _PinnedNotice(groupId: occ.groupId),
          _Overview(occ: occ),
          const SizedBox(height: 16),
          _AccountabilityHub(occ: occ, uid: uid, isAdmin: isAdmin),
          const SizedBox(height: 16),
          _RsvpCard(occ: occ),
          const SizedBox(height: 16),
          _Readiness(occ: occ, canManage: canManage),
          const SizedBox(height: 16),
          _History(k: key),
          const SizedBox(height: 20),
          if (occ.status == EventStatus.completed)
            PrimaryButton(label: 'View Event Report', icon: Icons.assignment_turned_in_outlined, onPressed: () => context.push('/occurrence/${occ.id}/report'))
          else if (canManage && occ.hasStarted && (occ.status == EventStatus.upcoming || occ.status == EventStatus.missed))
            PrimaryButton(
              label: occ.status == EventStatus.missed ? 'File Late Report' : 'Mark Event Complete & File Report',
              icon: Icons.task_alt,
              onPressed: () => context.push('/occurrence/${occ.id}/complete'),
            ),
          if (canEdit && occ.isUpcoming) ...[
            const SizedBox(height: 10),
            SecondaryButton(label: 'Edit Event Details', icon: Icons.edit_calendar_outlined, onPressed: () => _menu(context, ref, 'edit')),
          ],
        ],
      ),
    );
  }

  Future<void> _menu(BuildContext context, WidgetRef ref, String v) async {
    final repo = ref.read(eventRepositoryProvider);
    switch (v) {
      case 'edit':
        if (!occ.isRecurring) {
          context.push('/occurrence/${occ.id}/edit');
          return;
        }
        final scope = await showModalBottomSheet<String>(
          context: context,
          builder: (ctx) => SafeArea(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text('Edit recurring event', style: AppText.headlineSm),
                ListTile(leading: const Icon(Icons.event), title: const Text('This event only'), onTap: () => Navigator.pop(ctx, 'occurrence')),
                ListTile(leading: const Icon(Icons.repeat), title: const Text('This and all future events'), onTap: () => Navigator.pop(ctx, 'series')),
              ],
            ),
          ),
        );
        if (scope != null && context.mounted) context.push('/occurrence/${occ.id}/edit?scope=$scope');
      case 'cancel':
        final reason = await promptText(context, title: 'Cancel this event?', hint: 'Reason (shared with the group)', confirm: 'Cancel event');
        if (reason == null || !context.mounted) return;
        await runAction(context, () => repo.cancelOccurrence(occ.id, reason), success: 'Event cancelled.');
      case 'cancelSeries':
        final reason = await promptText(context, title: 'Cancel all upcoming events in this series?', hint: 'Reason', confirm: 'Cancel series');
        if (reason == null || !context.mounted) return;
        await runAction(context, () => repo.cancelSeries(occ.eventId, reason), success: 'Series cancelled.');
      case 'delete':
        final ok = await confirmDialog(
          context,
          title: 'Delete permanently?',
          message: 'This deletes the event${occ.isRecurring ? ' series' : ''}, its tasks, RSVPs and reports. This cannot be undone.',
          confirm: 'Delete',
          destructive: true,
        );
        if (!ok || !context.mounted) return;
        final done = await runAction(context, () => repo.deleteEvent(occ.eventId).then((_) => true), success: 'Event deleted.');
        if (done == true && context.mounted) context.pop();
    }
  }
}

class _PinnedNotice extends ConsumerWidget {
  const _PinnedNotice({required this.groupId});
  final String groupId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final list = ref.watch(groupAnnouncementsProvider(groupId)).asData?.value ?? const [];
    final pinned = list.where((a) => a.pinned).firstOrNull;
    if (pinned == null) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(bottom: 16),
      child: GCard(
        color: const Color(0xFFFBD9C4),
        borderColor: const Color(0x33D97706),
        onTap: () => context.push('/announcement/${pinned.id}'),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Container(
              width: 36,
              height: 36,
              decoration: const BoxDecoration(color: AppColors.peachDeep, shape: BoxShape.circle),
              child: const Icon(Icons.push_pin, color: AppColors.white, size: 18),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(child: Eyebrow('Pinned notice', color: AppColors.peachDeep)),
                      if (pinned.updatedAt != null) Text('Updated ${Fmt.ago(pinned.updatedAt!)}', style: AppText.labelSm.copyWith(color: AppColors.peachDeep)),
                    ],
                  ),
                  Text(pinned.title, style: AppText.labelLg.copyWith(color: AppColors.peachDeep)),
                  if (pinned.requireAck)
                    Padding(
                      padding: const EdgeInsets.only(top: 6),
                      child: Row(
                        children: [
                          const Icon(Icons.verified_outlined, size: 14, color: AppColors.peachDeep),
                          const SizedBox(width: 4),
                          Text('${pinned.ackCount}/${pinned.targetCount} read receipted', style: AppText.labelMd.copyWith(color: AppColors.peachDeep)),
                          const Spacer(),
                          Text('View Receipts ›', style: AppText.labelMd.copyWith(color: AppColors.peachDeep)),
                        ],
                      ),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _Overview extends ConsumerWidget {
  const _Overview({required this.occ});
  final Occurrence occ;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final group = ref.watch(groupProvider(occ.groupId)).asData?.value;
    return GCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Flexible(child: StatusPill('${occ.groupName}${group != null ? ' (${group.memberCount} members)' : ''}', icon: Icons.groups_outlined)),
              const Spacer(),
              StatusPill('${Fmt.duration(occ.end.difference(occ.start))} session', tone: PillTone.muted),
            ],
          ),
          const SizedBox(height: 10),
          Text(occ.title, style: AppText.headlineLg),
          if (occ.description.isNotEmpty) ...[
            const SizedBox(height: 4),
            Text(occ.description, style: AppText.bodyMd.copyWith(color: AppColors.onSurfaceVariant)),
          ],
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              EventStatusPill(occ.status),
              if (occ.isRecurring) const StatusPill('Recurring', icon: Icons.repeat),
              if (occ.isException) const StatusPill('Edited occurrence', tone: PillTone.muted),
            ],
          ),
          if (occ.status == EventStatus.cancelled && (occ.cancelReason ?? '').isNotEmpty) ...[
            const SizedBox(height: 8),
            Text('Cancelled: ${occ.cancelReason}', style: AppText.bodyMd.copyWith(color: AppColors.coral)),
          ],
          const SizedBox(height: 12),
          InfoRow(icon: Icons.calendar_month_outlined, label: 'Date & schedule', value: '${Fmt.dayLong(occ.start)} · ${Fmt.timeRange(occ.start, occ.end)}'),
          if (occ.location.isNotEmpty) ...[
            const SizedBox(height: 8),
            InfoRow(
              icon: Icons.place_outlined,
              label: 'Location',
              value: occ.location,
              trailing: TextButton.icon(
                onPressed: () => launchUrl(
                  Uri.parse('https://www.google.com/maps/search/?api=1&query=${Uri.encodeComponent(occ.location)}'),
                  mode: LaunchMode.externalApplication,
                ),
                icon: const Icon(Icons.open_in_new, size: 16),
                label: const Text('Map'),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _AccountabilityHub extends ConsumerWidget {
  const _AccountabilityHub({required this.occ, required this.uid, required this.isAdmin});
  final Occurrence occ;
  final String uid;
  final bool isAdmin;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final repo = ref.read(responsibilityRepositoryProvider);
    final members = ref.watch(groupMembersProvider(occ.groupId)).asData?.value ?? const <Membership>[];
    final photo = {for (final m in members) m.userId: m.photoUrl};
    final handovers = ref.watch(occurrenceHandoversProvider((groupId: occ.groupId, occurrenceId: occ.id))).asData?.value ?? const [];
    final pending = handovers.where((h) => h.isPending).toList();
    final isLead = occ.isResponsible(uid);
    final isBackup = occ.isBackup(uid);
    final canAssign = isAdmin || occ.createdBy == uid;
    final upcoming = occ.isUpcoming;
    final rs = occ.responsibilityStatus;
    final canClaim = upcoming && !isLead && (rs == ResponsibilityStatus.replacementNeeded || (rs == ResponsibilityStatus.atRisk && (isBackup || isAdmin)));

    Future<void> assign(String role) async {
      final m = await pickMember(context, members: members, title: role == 'primary' ? 'Assign lead' : 'Assign backup', allowNone: true);
      if (m == null || !context.mounted) return;
      await runAction(context, () => repo.assign(occ.id, role, m.userId.isEmpty ? null : m.userId), success: 'Responsibility updated.');
    }

    return GCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 8,
                height: 8,
                decoration: BoxDecoration(color: rs.needsAttention ? AppColors.coral : AppColors.forest, shape: BoxShape.circle),
              ),
              const SizedBox(width: 8),
              Expanded(child: Text('Accountability Hub', style: AppText.headlineMd)),
              ResponsibilityPill(rs),
            ],
          ),
          const SizedBox(height: 12),
          _PersonRow(
            name: occ.primaryName ?? 'No lead assigned',
            photoUrl: occ.primaryId == null ? null : photo[occ.primaryId],
            role: 'Primary Coordinator',
            you: isLead,
            trailing: occ.primaryId == null
                ? const StatusPill('Open', tone: PillTone.urgent)
                : (rs == ResponsibilityStatus.confirmed || rs == ResponsibilityStatus.reassigned)
                ? const StatusPill('Prepared', tone: PillTone.confirmed, icon: Icons.check_circle_outline)
                : const StatusPill('Unconfirmed', tone: PillTone.pending),
            onEdit: canAssign && upcoming ? () => assign('primary') : null,
          ),
          const SizedBox(height: 8),
          _PersonRow(
            name: occ.backupName ?? 'No backup',
            photoUrl: occ.backupId == null ? null : photo[occ.backupId],
            role: 'Designated Backup',
            you: isBackup,
            trailing: occ.backupId == null ? null : const StatusPill('Standing by', tone: PillTone.muted, icon: Icons.hourglass_empty),
            onEdit: canAssign && upcoming ? () => assign('backup') : null,
          ),
          if (pending.isNotEmpty) ...[
            const SizedBox(height: 10),
            for (final h in pending)
              InsetPanel(
                color: AppColors.amberBg,
                onTap: () => context.push('/handover/${h.id}'),
                child: Row(
                  children: [
                    const Icon(Icons.sync, size: 18, color: AppColors.amberText),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        'Awaiting ${h.toName}\'s acceptance (${h.roleLabel.toLowerCase()} handover from ${h.fromName})',
                        style: AppText.labelMd.copyWith(color: AppColors.amberText),
                      ),
                    ),
                    if (h.fromUserId == uid)
                      TextButton(
                        onPressed: () => runAction(context, () => repo.cancelHandover(h.id), success: 'Request cancelled.'),
                        child: const Text('Cancel'),
                      ),
                  ],
                ),
              ),
          ],
          if (upcoming) ...[
            const SizedBox(height: 12),
            if (isLead && rs == ResponsibilityStatus.awaitingConfirmation) ...[
              PrimaryButton(
                label: 'Confirm I will lead',
                icon: Icons.verified_outlined,
                onPressed: () => runAction(context, () => repo.confirm(occ.id), success: 'Confirmed — thank you!'),
              ),
              const SizedBox(height: 8),
            ],
            if (canClaim) ...[
              PrimaryButton(
                label: isBackup ? 'Step in as lead' : 'Claim this responsibility',
                icon: Icons.front_hand_outlined,
                onPressed: () => runAction(context, () => repo.claim(occ.id), success: 'You are now responsible.'),
              ),
              const SizedBox(height: 8),
            ],
            if ((isLead || isBackup) && pending.where((h) => h.fromUserId == uid).isEmpty)
              SecondaryButton(
                label: 'Transfer Responsibility',
                icon: Icons.swap_horiz,
                onPressed: () => showHandoverRequest(context, occ: occ, role: isLead ? 'primary' : 'backup'),
              ),
            if (isLead && rs != ResponsibilityStatus.atRisk && rs != ResponsibilityStatus.replacementNeeded) ...[
              const SizedBox(height: 4),
              GhostButton(
                label: "I can't make it",
                icon: Icons.do_not_disturb_on_outlined,
                color: AppColors.coral,
                onPressed: () async {
                  final reason = await promptText(context, title: "Can't lead this event?", hint: 'Let the group know why (optional)', confirm: 'Notify group');
                  if (reason == null || !context.mounted) return;
                  await runAction(context, () => repo.decline(occ.id, reason), success: 'Your backup and administrators have been alerted.');
                },
              ),
            ],
            const SizedBox(height: 10),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Icon(Icons.shield_outlined, size: 16, color: AppColors.onSurfaceVariant),
                const SizedBox(width: 8),
                Expanded(
                  child: Text.rich(
                    TextSpan(
                      style: AppText.bodySm.copyWith(color: AppColors.onSurfaceVariant),
                      children: [
                        TextSpan(text: 'Automatic Rescue Armed: ', style: AppText.labelMd),
                        TextSpan(
                          text: occ.confirmationDeadline == null
                              ? 'unconfirmed responsibilities are escalated automatically.'
                              : 'if unconfirmed by ${Fmt.dateTime(occ.confirmationDeadline!)}, the responsibility is marked At Risk, administrators are alerted${occ.backupName != null ? ' and ${occ.backupName} is asked to step in' : ''}.',
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}

class _PersonRow extends StatelessWidget {
  const _PersonRow({required this.name, required this.role, required this.you, this.photoUrl, this.trailing, this.onEdit});
  final String name;
  final String role;
  final bool you;
  final String? photoUrl;
  final Widget? trailing;
  final VoidCallback? onEdit;

  @override
  Widget build(BuildContext context) {
    return InsetPanel(
      onTap: onEdit,
      child: Row(
        children: [
          MemberAvatar(name: name, photoUrl: photoUrl, size: 40),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Flexible(
                      child: Text(name, style: AppText.labelLg, overflow: TextOverflow.ellipsis),
                    ),
                    if (you) ...[const SizedBox(width: 6), const StatusPill('You', tone: PillTone.muted)],
                  ],
                ),
                Text(role, style: AppText.bodySm),
              ],
            ),
          ),
          ?trailing,
          if (onEdit != null)
            const Padding(
              padding: EdgeInsets.only(left: 4),
              child: Icon(Icons.edit_outlined, size: 16, color: AppColors.muted),
            ),
        ],
      ),
    );
  }
}

class _RsvpCard extends ConsumerWidget {
  const _RsvpCard({required this.occ});
  final Occurrence occ;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final user = ref.watch(currentUserProvider).asData?.value;
    final att = ref.watch(attendanceProvider((groupId: occ.groupId, occurrenceId: occ.id))).asData?.value ?? const <Attendance>[];
    final group = ref.watch(groupProvider(occ.groupId)).asData?.value;
    final mine = att.where((a) => a.userId == user?.id).firstOrNull;
    final going = att.where((a) => a.rsvp == Rsvp.going).toList();
    final total = group?.memberCount ?? 0;
    final quorum = total == 0 ? 0 : (going.length / total * 100).round();
    return GCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Text('RSVP & Headcount', style: AppText.headlineMd),
              const SizedBox(width: 8),
              StatusPill('${att.length} Total', tone: PillTone.confirmed),
            ],
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: _Count(value: occ.goingCount, label: 'Attending'),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: _Count(value: occ.maybeCount, label: 'Tentative'),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: _Count(value: occ.declinedCount, label: 'Declined'),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              AvatarStack(people: [for (final a in going) (name: a.displayName, photoUrl: null)], total: going.length, max: 5, size: 30),
              const Spacer(),
              if (total > 0)
                Text('${occ.status == EventStatus.completed ? 'Attended ${occ.attendedCount}' : 'Quorum $quorum%'} of $total', style: AppText.bodySm),
            ],
          ),
          if (occ.isUpcoming && user != null) ...[
            const SizedBox(height: 14),
            Text('Your RSVP', style: AppText.labelMd),
            const SizedBox(height: 6),
            SegmentedButton<Rsvp>(
              emptySelectionAllowed: true,
              segments: const [
                ButtonSegment(value: Rsvp.going, label: Text('Going'), icon: Icon(Icons.check)),
                ButtonSegment(value: Rsvp.maybe, label: Text('Maybe')),
                ButtonSegment(value: Rsvp.declined, label: Text("Can't")),
              ],
              selected: {if (mine != null) mine.rsvp},
              onSelectionChanged: (s) {
                if (s.isEmpty) return;
                runAction(context, () => ref.read(eventRepositoryProvider).setRsvp(occ: occ, uid: user.id, displayName: user.displayName, rsvp: s.first));
              },
            ),
          ],
        ],
      ),
    );
  }
}

class _Count extends StatelessWidget {
  const _Count({required this.value, required this.label});
  final int value;
  final String label;

  @override
  Widget build(BuildContext context) => InsetPanel(
    child: Column(
      children: [
        Text('$value', style: AppText.headlineLg.copyWith(fontFeatures: const [FontFeature.tabularFigures()])),
        Text(label, style: AppText.bodySm),
      ],
    ),
  );
}

class _Readiness extends ConsumerWidget {
  const _Readiness({required this.occ, required this.canManage});
  final Occurrence occ;
  final bool canManage;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final user = ref.watch(currentUserProvider).asData?.value;
    final tasks = ref.watch(occurrenceTasksProvider((groupId: occ.groupId, occurrenceId: occ.id)));
    final list = tasks.asData?.value ?? const <EventTask>[];
    final done = list.where((t) => t.completed).length;
    final pct = list.isEmpty ? 0 : (done / list.length * 100).round();
    return GCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('Event Readiness', style: AppText.headlineMd),
                    Text('Preparation checklist', style: AppText.bodySm),
                  ],
                ),
              ),
              StatusPill('$done / ${list.length} Done ($pct%)', tone: PillTone.confirmed),
            ],
          ),
          const SizedBox(height: 12),
          LabeledProgress(value: list.isEmpty ? 0 : done / list.length),
          const SizedBox(height: 8),
          if (tasks.isLoading && !tasks.hasValue) const LoadingView(padding: 12),
          if (list.isEmpty && tasks.hasValue)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 8),
              child: Text('No preparation tasks yet.', style: AppText.bodySm),
            ),
          for (final t in list)
            _TaskTile(
              task: t,
              canToggle: user != null && (canManage || t.assigneeId == user.id) && occ.status != EventStatus.cancelled,
              onToggle: (v) => runAction(context, () => ref.read(taskRepositoryProvider).setCompleted(t, completed: v, uid: user!.id, name: user.displayName)),
              onEdit: canManage ? () => showTaskEditor(context, occ: occ, task: t) : null,
            ),
          if (canManage && occ.status != EventStatus.cancelled) ...[
            const SizedBox(height: 8),
            SecondaryButton(
              label: 'Add Event Task',
              icon: Icons.add_circle_outline,
              dense: true,
              onPressed: () => showTaskEditor(context, occ: occ),
            ),
          ],
        ],
      ),
    );
  }
}

class _TaskTile extends StatelessWidget {
  const _TaskTile({required this.task, required this.canToggle, required this.onToggle, this.onEdit});
  final EventTask task;
  final bool canToggle;
  final ValueChanged<bool> onToggle;
  final VoidCallback? onEdit;

  @override
  Widget build(BuildContext context) {
    final overdue = task.isOverdue();
    final sub = [
      task.assigneeName ?? 'Unassigned',
      if (task.completed)
        'Done${task.completedByName != null ? ' by ${task.completedByName}' : ''}'
      else if (task.dueAt != null)
        '${overdue ? 'Overdue' : 'Due'} ${Fmt.relativeDay(task.dueAt!)} ${Fmt.time(task.dueAt!)}',
    ].join(' · ');
    return InkWell(
      onLongPress: onEdit,
      onTap: onEdit,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 2),
        child: Row(
          children: [
            Checkbox(value: task.completed, onChanged: canToggle ? (v) => onToggle(v ?? false) : null),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  AnimatedDefaultTextStyle(
                    duration: const Duration(milliseconds: 250),
                    style: AppText.bodyLg.copyWith(
                      decoration: task.completed ? TextDecoration.lineThrough : null,
                      color: task.completed ? AppColors.muted : AppColors.charcoal,
                    ),
                    child: Text(task.title),
                  ),
                  Text(sub, style: AppText.bodySm.copyWith(color: overdue ? AppColors.coral : null)),
                ],
              ),
            ),
            if (task.isCritical && !task.completed) const StatusPill('Critical', tone: PillTone.confirmed, uppercase: true),
          ],
        ),
      ),
    );
  }
}

class _History extends ConsumerWidget {
  const _History({required this.k});
  final ({String groupId, String occurrenceId}) k;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final logs = ref.watch(responsibilityHistoryProvider(k)).asData?.value ?? const [];
    if (logs.isEmpty) return const SizedBox.shrink();
    return GCard(
      child: Theme(
        data: Theme.of(context).copyWith(dividerColor: Colors.transparent),
        child: ExpansionTile(
          tilePadding: EdgeInsets.zero,
          childrenPadding: EdgeInsets.zero,
          title: Text('Responsibility history', style: AppText.headlineSm),
          subtitle: Text('${logs.length} entries', style: AppText.bodySm),
          children: [
            for (final l in logs)
              ListTile(
                dense: true,
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.history, size: 18),
                title: Text(l.message, style: AppText.bodyMd),
                subtitle: Text(l.createdAt == null ? '' : Fmt.dateTime(l.createdAt!), style: AppText.bodySm),
              ),
          ],
        ),
      ),
    );
  }
}
