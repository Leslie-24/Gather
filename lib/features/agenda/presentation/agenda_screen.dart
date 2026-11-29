import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../app/theme/app_colors.dart';
import '../../../app/theme/app_theme.dart';
import '../../../core/utils/formatters.dart';
import '../../../core/widgets/buttons.dart';
import '../../../core/widgets/cards.dart';
import '../../../core/widgets/feedback.dart';
import '../../../core/widgets/gather_header.dart';
import '../../../core/widgets/states.dart';
import '../../../core/widgets/status_chip.dart';
import '../../authentication/data/auth_repository.dart';
import '../../events/domain/event_models.dart';
import '../../groups/data/group_repository.dart';
import '../../responsibilities/data/responsibility_repository.dart';
import '../../tasks/data/task_repository.dart';
import '../data/agenda_providers.dart';
import '../domain/agenda.dart';

class AgendaScreen extends ConsumerWidget {
  const AgendaScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final user = ref.watch(currentUserProvider).asData?.value;
    final agenda = ref.watch(agendaProvider);
    final filter = ref.watch(agendaFilterProvider);
    final memberships = ref.watch(myMembershipsProvider).asData?.value ?? const [];
    final now = DateTime.now();
    final items = agenda.asData?.value ?? const <AgendaItem>[];
    final filtered = applyAgendaFilter(items, filter, now);
    final byDay = groupByDay(filtered);
    final overlaps = agendaOverlaps(items);

    final leadGroups = items.where((i) => i.kind == AgendaKind.responsible).map((i) => i.groupId).toSet().length;
    final actionItems = items.where((i) => i.kind == AgendaKind.task).length;
    final inHandover = items.where((i) => i.kind == AgendaKind.handover).length + (ref.watch(outgoingHandoversProvider).asData?.value.length ?? 0);
    final notifier = ref.read(agendaFilterProvider.notifier);

    return Scaffold(
      appBar: const GatherHeader(section: 'Agenda'),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(AppSpacing.margin, 16, AppSpacing.margin, AppSpacing.navClearance),
        children: [
          Row(
            children: [
              const Icon(Icons.circle, size: 8, color: AppColors.forest),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  'SYNCED ACROSS ${memberships.length} CIRCLE${memberships.length == 1 ? '' : 'S'}',
                  style: AppText.labelSm.copyWith(color: AppColors.onSurfaceVariant),
                ),
              ),
              StatusPill(
                '${overlaps.length} Conflict${overlaps.length == 1 ? '' : 's'}',
                tone: overlaps.isEmpty ? PillTone.confirmed : PillTone.pending,
                icon: overlaps.isEmpty ? Icons.check_circle_outline : Icons.warning_amber_rounded,
              ),
            ],
          ),
          const SizedBox(height: 8),
          Text("${user?.firstName ?? 'My'}'s Master Agenda", style: AppText.headlineXl),
          Text('${items.length} active commitments & duties scheduled', style: AppText.bodyMd.copyWith(color: AppColors.onSurfaceVariant)),
          const SizedBox(height: 14),
          Row(
            children: [
              Expanded(
                child: StatTile(
                  label: 'Holding lead',
                  value: '$leadGroups',
                  caption: 'circles',
                  onTap: () => notifier.set(filter.copyWith(role: AgendaRoleFilter.responsible)),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: StatTile(
                  label: 'Action items',
                  value: '$actionItems',
                  caption: 'tasks',
                  onTap: () => notifier.set(filter.copyWith(role: AgendaRoleFilter.tasks)),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: StatTile(
                  label: 'In handover',
                  value: '$inHandover',
                  caption: 'transfers',
                  onTap: () => notifier.set(filter.copyWith(role: AgendaRoleFilter.handovers)),
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: [
                for (final r in AgendaRoleFilter.values) ...[
                  DotChip(
                    label: r == AgendaRoleFilter.responsible
                        ? "${r.label} (${items.where((i) => i.kind == AgendaKind.responsible || i.kind == AgendaKind.backup).length})"
                        : r.label,
                    color: AppColors.forest,
                    leading: switch (r) {
                      AgendaRoleFilter.all => Icons.all_inclusive,
                      AgendaRoleFilter.responsible => Icons.verified_user_outlined,
                      AgendaRoleFilter.attending => Icons.event_available_outlined,
                      AgendaRoleFilter.tasks => Icons.check_box_outlined,
                      AgendaRoleFilter.handovers => Icons.swap_horiz,
                    },
                    selected: filter.role == r,
                    onTap: () => notifier.set(filter.copyWith(role: r)),
                  ),
                  const SizedBox(width: 8),
                ],
              ],
            ),
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(
                child: _FilterButton(
                  icon: Icons.groups_outlined,
                  label: filter.groupIds.isEmpty ? 'All groups' : '${filter.groupIds.length} group${filter.groupIds.length == 1 ? '' : 's'}',
                  onTap: () async {
                    final picked = await showModalBottomSheet<Set<String>>(
                      context: context,
                      builder: (ctx) => _GroupFilterSheet(groups: [for (final m in memberships) (id: m.groupId, name: m.groupName)], selected: filter.groupIds),
                    );
                    if (picked != null) notifier.set(filter.copyWith(groupIds: picked));
                  },
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: _FilterButton(
                  icon: Icons.date_range_outlined,
                  label: filter.from == null ? 'Any date' : '${Fmt.day(filter.from!)} – ${Fmt.day(filter.to!.subtract(const Duration(days: 1)))}',
                  onTap: () async {
                    final r = await showDateRangePicker(
                      context: context,
                      firstDate: DateTime.now().subtract(const Duration(days: 1)),
                      lastDate: DateTime.now().add(const Duration(days: 365)),
                    );
                    if (r != null) notifier.set(filter.copyWith(from: r.start, to: r.end.add(const Duration(days: 1))));
                  },
                  onClear: filter.from == null ? null : () => notifier.set(filter.copyWith(clearDates: true)),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: PopupMenuButton<AgendaStatusFilter>(
                  tooltip: 'Status',
                  initialValue: filter.status,
                  onSelected: (s) => notifier.set(filter.copyWith(status: s)),
                  itemBuilder: (_) => [for (final s in AgendaStatusFilter.values) PopupMenuItem(value: s, child: Text(s.label))],
                  child: _FilterButton(icon: Icons.tune, label: filter.status == AgendaStatusFilter.any ? 'Status' : filter.status.label),
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),
          if (agenda.isLoading)
            const LoadingView()
          else if (agenda.hasError)
            ErrorView(error: agenda.error!)
          else if (filtered.isEmpty)
            GCard(
              child: EmptyState(
                icon: Icons.self_improvement_outlined,
                title: items.isEmpty ? 'Your agenda is clear' : 'No matches',
                message: items.isEmpty ? 'Responsibilities, RSVPs and tasks from all your groups appear here automatically.' : 'Try a different filter.',
                actionLabel: items.isEmpty ? null : 'Clear filters',
                onAction: () => notifier.set(const AgendaFilter()),
              ),
            )
          else
            for (final day in byDay.keys) ...[_DayHeader(day: day), for (final i in byDay[day]!) _AgendaTile(item: i), const SizedBox(height: 8)],
          const SizedBox(height: 16),
          Center(
            child: Column(
              children: [
                const Icon(Icons.spa_outlined, color: AppColors.forest),
                const SizedBox(height: 4),
                Text('GATHER HARMONY ENGINE · ALL SYNCS CURRENT', style: AppText.labelSm),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _FilterButton extends StatelessWidget {
  const _FilterButton({required this.icon, required this.label, this.onTap, this.onClear});
  final IconData icon;
  final String label;
  final VoidCallback? onTap;
  final VoidCallback? onClear;

  @override
  Widget build(BuildContext context) {
    return InsetPanel(
      onTap: onTap,
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 16, color: AppColors.onSurfaceVariant),
          const SizedBox(width: 6),
          Flexible(
            child: Text(label, style: AppText.labelMd, overflow: TextOverflow.ellipsis),
          ),
          if (onClear != null)
            GestureDetector(
              onTap: onClear,
              child: const Icon(Icons.close, size: 16, color: AppColors.muted),
            ),
        ],
      ),
    );
  }
}

class _GroupFilterSheet extends StatefulWidget {
  const _GroupFilterSheet({required this.groups, required this.selected});
  final List<({String id, String name})> groups;
  final Set<String> selected;

  @override
  State<_GroupFilterSheet> createState() => _GroupFilterSheetState();
}

class _GroupFilterSheetState extends State<_GroupFilterSheet> {
  late final Set<String> _sel = {...widget.selected};

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 20),
            child: Row(
              children: [
                Expanded(child: Text('Filter by group', style: AppText.headlineSm)),
                TextButton(onPressed: () => setState(_sel.clear), child: const Text('All')),
              ],
            ),
          ),
          for (final g in widget.groups)
            CheckboxListTile(
              value: _sel.contains(g.id),
              title: Text(g.name),
              secondary: CircleAvatar(radius: 6, backgroundColor: AppColors.railFor(g.id)),
              onChanged: (v) => setState(() => v == true ? _sel.add(g.id) : _sel.remove(g.id)),
            ),
          Padding(
            padding: const EdgeInsets.all(16),
            child: PrimaryButton(label: 'Apply', onPressed: () => Navigator.pop(context, _sel)),
          ),
        ],
      ),
    );
  }
}

class _DayHeader extends StatelessWidget {
  const _DayHeader({required this.day});
  final DateTime day;

  @override
  Widget build(BuildContext context) {
    final today = isSameDay(day, DateTime.now());
    return Padding(
      padding: const EdgeInsets.only(top: 12, bottom: 10),
      child: Row(
        children: [
          Container(
            width: 32,
            height: 32,
            alignment: Alignment.center,
            decoration: BoxDecoration(color: today ? AppColors.forest : AppColors.lightGreen, shape: BoxShape.circle),
            child: Text('${day.day}', style: AppText.labelLg.copyWith(color: today ? AppColors.white : AppColors.forest)),
          ),
          const SizedBox(width: 10),
          Text(today ? 'TODAY · ${Fmt.weekday(day).toUpperCase()}' : Fmt.weekday(day).toUpperCase(), style: AppText.headlineSm),
          const SizedBox(width: 8),
          Text('${Fmt.monthShort(day)} ${day.day}', style: AppText.labelMd.copyWith(color: AppColors.muted)),
        ],
      ),
    );
  }
}

class _AgendaTile extends ConsumerWidget {
  const _AgendaTile({required this.item});
  final AgendaItem item;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final now = DateTime.now();
    final user = ref.watch(currentUserProvider).asData?.value;
    final (pill, tone, icon) = switch (item.kind) {
      AgendaKind.responsible => ('Lead Responsible', PillTone.responsible, Icons.verified_user_outlined),
      AgendaKind.backup => ('Safety Net · Backup', PillTone.neutral, Icons.shield_outlined),
      AgendaKind.attending => ('Attending Member', PillTone.confirmed, Icons.event_available_outlined),
      AgendaKind.task => (
        item.isOverdue(now) ? 'Overdue task' : 'Due ${Fmt.until(item.start, now: now)}',
        item.isOverdue(now) ? PillTone.urgent : PillTone.pending,
        Icons.check_box_outlined,
      ),
      AgendaKind.handover => ('Handover In Flight', PillTone.pending, Icons.swap_horiz),
    };
    final status = item.kind == AgendaKind.responsible ? ResponsibilityStatus.parse(item.status) : null;
    return IntrinsicHeight(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SizedBox(
            width: 32,
            child: Column(
              children: [
                const SizedBox(height: 20),
                Container(
                  width: 10,
                  height: 10,
                  decoration: BoxDecoration(
                    color: item.kind == AgendaKind.task && item.isOverdue(now) ? AppColors.coral : AppColors.railFor(item.groupId),
                    shape: BoxShape.circle,
                  ),
                ),
                Expanded(child: Container(width: 1.5, color: AppColors.hairline)),
              ],
            ),
          ),
          Expanded(
            child: Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: GCard(
                onTap: () => context.push(item.kind == AgendaKind.handover ? '/handover/${item.id}' : '/occurrence/${item.occurrenceId}'),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(
                          child: Wrap(
                            spacing: 6,
                            runSpacing: 6,
                            children: [
                              StatusPill(pill, tone: tone, icon: icon),
                              if (item.groupName.isNotEmpty) StatusPill(item.groupName),
                            ],
                          ),
                        ),
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                          decoration: BoxDecoration(color: AppColors.surfaceLow, borderRadius: BorderRadius.circular(10)),
                          child: Text(
                            item.end == null ? Fmt.time(item.start) : '${Fmt.time(item.start)}\n${Fmt.time(item.end!)}',
                            textAlign: TextAlign.right,
                            style: AppText.monoTime.copyWith(color: item.isOverdue(now) ? AppColors.coral : null),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    Text(item.title, style: AppText.headlineMd),
                    if (item.location.isNotEmpty)
                      Padding(
                        padding: const EdgeInsets.only(top: 4),
                        child: Row(
                          children: [
                            const Icon(Icons.place_outlined, size: 15, color: AppColors.onSurfaceVariant),
                            const SizedBox(width: 4),
                            Expanded(child: Text(item.location, style: AppText.bodySm)),
                          ],
                        ),
                      ),
                    if (status != null && status != ResponsibilityStatus.confirmed) ...[
                      const SizedBox(height: 10),
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        alignment: WrapAlignment.spaceBetween,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          ResponsibilityPill(status),
                          if (status == ResponsibilityStatus.awaitingConfirmation)
                            PillAction(
                              label: 'Confirm',
                              icon: Icons.check,
                              onPressed: () => runAction(
                                context,
                                () => ref.read(responsibilityRepositoryProvider).confirm(item.occurrenceId),
                                success: 'Confirmed — thank you!',
                              ),
                            ),
                        ],
                      ),
                    ],
                    if (item.kind == AgendaKind.task && user != null) ...[
                      const SizedBox(height: 10),
                      Align(
                        alignment: Alignment.centerRight,
                        child: PillAction(
                          label: 'Mark Submitted',
                          onPressed: () => runAction(
                            context,
                            () => ref.read(taskRepositoryProvider).setCompleted(item.task!, completed: true, uid: user.id, name: user.displayName),
                            success: 'Task completed.',
                          ),
                        ),
                      ),
                    ],
                    if (item.kind == AgendaKind.handover) ...[
                      const SizedBox(height: 10),
                      InsetPanel(
                        child: Row(
                          children: [
                            const Icon(Icons.sync, size: 16, color: AppColors.onSurfaceVariant),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                '${item.handover!.fromName} wants you to take the ${item.handover!.roleLabel.toLowerCase()} role',
                                style: AppText.labelMd,
                              ),
                            ),
                            GhostButton(label: 'Review', dense: true, color: AppColors.forest, onPressed: () => context.push('/handover/${item.id}')),
                          ],
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
