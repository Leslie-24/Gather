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
import '../../../core/widgets/pickers.dart';
import '../../../core/widgets/states.dart';
import '../../../core/widgets/status_chip.dart';
import '../../authentication/data/auth_repository.dart';
import '../../groups/data/group_repository.dart';
import '../data/availability_repository.dart';
import '../domain/availability_models.dart';

class ProposalDetailScreen extends ConsumerStatefulWidget {
  const ProposalDetailScreen({super.key, required this.proposalId});
  final String proposalId;

  @override
  ConsumerState<ProposalDetailScreen> createState() => _ProposalDetailScreenState();
}

class _ProposalDetailScreenState extends ConsumerState<ProposalDetailScreen> {
  Map<int, SlotAnswer>? _draft;
  bool _saving = false;

  @override
  Widget build(BuildContext context) {
    final p = ref.watch(proposalProvider(widget.proposalId));
    final mine = ref.watch(myProposalAnswersProvider(widget.proposalId)).asData?.value ?? const {};
    final user = ref.watch(currentUserProvider).asData?.value;
    return Scaffold(
      appBar: DetailAppBar(
        title: 'Availability',
        actions: [
          IconButton(
            tooltip: 'Recompute',
            icon: const Icon(Icons.refresh),
            onPressed: () => runAction(context, () => ref.read(availabilityRepositoryProvider).refresh(widget.proposalId), success: 'Results refreshed.'),
          ),
        ],
      ),
      body: AsyncView(
        value: p,
        data: (p) {
          if (p == null) return const EmptyState(icon: Icons.event_busy, title: 'Not found', message: 'This availability poll was removed.');
          final me = ref.watch(myMembershipProvider(p.groupId));
          final canFinalize = p.isOpen && (p.createdBy == user?.id || (me?.role.isAdmin ?? false));
          _draft ??= {for (final e in mine.entries) int.parse(e.key): e.value};
          final r = p.results;
          return ListView(
            padding: const EdgeInsets.all(AppSpacing.margin),
            children: [
              Row(
                children: [
                  StatusPill(
                    p.isOpen ? 'Polling Active' : (p.status == 'finalized' ? 'Time Confirmed' : 'Closed'),
                    tone: p.isOpen ? PillTone.pending : PillTone.confirmed,
                  ),
                  const Spacer(),
                  Text(p.groupName, style: AppText.bodySm),
                ],
              ),
              const SizedBox(height: 8),
              Text(p.title, style: AppText.headlineLg),
              if (p.description.isNotEmpty) Text(p.description, style: AppText.bodyMd.copyWith(color: AppColors.onSurfaceVariant)),
              Text(
                '${Fmt.duration(Duration(minutes: p.durationMinutes))} · by ${p.createdByName}${p.deadline != null ? ' · respond by ${Fmt.dateTime(p.deadline!)}' : ''}',
                style: AppText.bodySm,
              ),
              if (p.finalStart != null) ...[
                const SizedBox(height: 12),
                GCard(
                  color: AppColors.lightGreen,
                  onTap: p.occurrenceId == null ? null : () => context.push('/occurrence/${p.occurrenceId}'),
                  child: Row(
                    children: [
                      const Icon(Icons.event_available, color: AppColors.forest),
                      const SizedBox(width: 12),
                      Expanded(child: Text('Final time: ${Fmt.dateTime(p.finalStart!)}', style: AppText.labelLg)),
                      const Icon(Icons.chevron_right),
                    ],
                  ),
                ),
              ],
              if (p.slots.isNotEmpty && p.isOpen) ...[
                const SectionHeader(title: 'Your availability', icon: Icons.how_to_vote_outlined),
                for (var i = 0; i < p.slots.length; i++)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: InsetPanel(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text('${Fmt.day(p.slots[i].start)} · ${Fmt.timeRange(p.slots[i].start, p.slots[i].end)}', style: AppText.labelLg),
                          const SizedBox(height: 6),
                          SegmentedButton<SlotAnswer>(
                            emptySelectionAllowed: true,
                            segments: const [
                              ButtonSegment(value: SlotAnswer.yes, label: Text('Yes')),
                              ButtonSegment(value: SlotAnswer.maybe, label: Text('Maybe')),
                              ButtonSegment(value: SlotAnswer.no, label: Text('No')),
                            ],
                            selected: {if (_draft![i] != null) _draft![i]!},
                            onSelectionChanged: (s) => setState(() => s.isEmpty ? _draft!.remove(i) : _draft![i] = s.first),
                          ),
                        ],
                      ),
                    ),
                  ),
                PrimaryButton(
                  label: mine.isEmpty ? 'Submit availability' : 'Update availability',
                  loading: _saving,
                  onPressed: user == null || _draft!.isEmpty
                      ? null
                      : () async {
                          setState(() => _saving = true);
                          await runAction(
                            context,
                            () => ref.read(availabilityRepositoryProvider).submitAnswers(p: p, uid: user.id, displayName: user.displayName, answers: _draft!),
                            success: 'Thanks! Results update automatically.',
                          );
                          if (mounted) setState(() => _saving = false);
                        },
                ),
              ],
              const SectionHeader(title: 'Group overlap', icon: Icons.grid_view_rounded),
              if (r == null)
                const LoadingView(padding: 16)
              else ...[
                Text('${r.responded} of ${r.totalMembers} members responded · existing commitments across all groups are included', style: AppText.bodySm),
                const SizedBox(height: 10),
                if (r.slots.isNotEmpty) _Heatmap(results: r, best: r.bestSlotIndex),
                if (r.slots.isNotEmpty) ...[
                  const SizedBox(height: 12),
                  for (final s in [...r.slots]..sort((a, b) => b.score.compareTo(a.score)))
                    _SlotRow(
                      slot: s,
                      total: r.totalMembers,
                      best: s.index == r.bestSlotIndex,
                      onFinalize: canFinalize ? () => _finalize(p, slotIndex: s.index) : null,
                    ),
                ],
                const SectionHeader(title: 'Best time suggestions', icon: Icons.auto_awesome_outlined),
                if (r.suggestions.isEmpty)
                  Text('No free windows found in the search range.', style: AppText.bodySm)
                else
                  for (final s in r.suggestions)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 8),
                      child: GCard(
                        padding: const EdgeInsets.all(12),
                        child: Row(
                          children: [
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text('${Fmt.day(s.start)} · ${Fmt.timeRange(s.start, s.end)}', style: AppText.labelLg),
                                  const SizedBox(height: 4),
                                  LabeledProgress(value: s.total == 0 ? 0 : s.available / s.total, height: 6),
                                  const SizedBox(height: 2),
                                  Text('${s.available} of ${s.total} members free', style: AppText.bodySm),
                                ],
                              ),
                            ),
                            if (canFinalize) ...[
                              const SizedBox(width: 8),
                              PillAction(
                                label: 'Choose',
                                onPressed: () => _finalize(p, start: s.start),
                              ),
                            ],
                          ],
                        ),
                      ),
                    ),
              ],
              if (canFinalize) ...[
                const SizedBox(height: 16),
                GhostButton(
                  label: 'Close poll without scheduling',
                  color: AppColors.coral,
                  onPressed: () => runAction(context, () => ref.read(availabilityRepositoryProvider).close(p.id), success: 'Poll closed.'),
                ),
              ],
            ],
          );
        },
      ),
    );
  }

  Future<void> _finalize(AvailabilityProposal p, {int? slotIndex, DateTime? start}) async {
    final members = ref.read(groupMembersProvider(p.groupId)).asData?.value ?? const [];
    final when = start ?? p.slots[slotIndex!].start;
    final ok = await confirmDialog(
      context,
      title: 'Confirm final time?',
      message: '${p.title}\n${Fmt.dateTime(when)}\n\nAn event will be created and members notified.',
      confirm: 'Confirm',
    );
    if (!ok || !mounted) return;
    final lead = await pickMember(context, members: members, title: 'Who will lead it? (optional)', allowNone: true);
    if (!mounted) return;
    final occId = await runAction(
      context,
      () => ref
          .read(availabilityRepositoryProvider)
          .finalize(p.id, slotIndex: slotIndex, start: slotIndex == null ? start : null, primaryId: (lead == null || lead.userId.isEmpty) ? null : lead.userId),
      success: 'Time confirmed and event created.',
    );
    if (occId != null && mounted) context.push('/occurrence/$occId');
  }
}

Color _cellColor(String state) => switch (state) {
  'yes' => AppColors.forest,
  'maybe' => AppColors.sage,
  'likely' => AppColors.lightGreen,
  'conflict' => AppColors.coral,
  'no' => const Color(0xFFE4D2C5),
  'unlikely' => const Color(0xFFF1E8E1),
  _ => AppColors.surfaceLow,
};

class _Heatmap extends StatelessWidget {
  const _Heatmap({required this.results, required this.best});
  final AvailabilityResults results;
  final int? best;

  @override
  Widget build(BuildContext context) {
    final names = results.memberNames.entries.toList()..sort((a, b) => a.value.compareTo(b.value));
    return GCard(
      padding: const EdgeInsets.all(12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    const SizedBox(width: 96),
                    for (final s in results.slots)
                      Container(
                        width: 56,
                        padding: const EdgeInsets.only(bottom: 6),
                        child: Column(
                          children: [
                            Text(Fmt.monthShort(s.start), style: AppText.labelSm),
                            Text('${s.start.toLocal().day}', style: AppText.labelLg.copyWith(color: s.index == best ? AppColors.forest : null)),
                            Text(Fmt.time24(s.start), style: AppText.labelSm),
                          ],
                        ),
                      ),
                  ],
                ),
                for (final n in names)
                  Row(
                    children: [
                      SizedBox(
                        width: 96,
                        child: Text(n.value, style: AppText.labelMd, overflow: TextOverflow.ellipsis),
                      ),
                      for (final s in results.slots)
                        Tooltip(
                          message: '${n.value}: ${s.members[n.key] ?? 'unknown'}',
                          child: Container(
                            width: 50,
                            height: 22,
                            margin: const EdgeInsets.all(3),
                            decoration: BoxDecoration(
                              color: _cellColor(s.members[n.key] ?? 'unknown'),
                              borderRadius: BorderRadius.circular(6),
                              border: s.index == best ? Border.all(color: AppColors.forestDeep, width: 1.5) : null,
                            ),
                          ),
                        ),
                    ],
                  ),
              ],
            ),
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 12,
            runSpacing: 6,
            children: [
              for (final l in const [
                ('yes', 'Yes'),
                ('maybe', 'Maybe'),
                ('likely', 'Usually free'),
                ('no', 'No'),
                ('conflict', 'Existing commitment'),
                ('unknown', 'No data'),
              ])
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Container(
                      width: 12,
                      height: 12,
                      decoration: BoxDecoration(color: _cellColor(l.$1), borderRadius: BorderRadius.circular(3)),
                    ),
                    const SizedBox(width: 4),
                    Text(l.$2, style: AppText.labelSm),
                  ],
                ),
            ],
          ),
        ],
      ),
    );
  }
}

class _SlotRow extends StatelessWidget {
  const _SlotRow({required this.slot, required this.total, required this.best, this.onFinalize});
  final SlotResult slot;
  final int total;
  final bool best;
  final VoidCallback? onFinalize;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: GCard(
        rail: best ? AppColors.forest : null,
        padding: const EdgeInsets.all(12),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Text('${Fmt.day(slot.start)} · ${Fmt.timeRange(slot.start, slot.end)}', style: AppText.labelLg),
                      if (best) ...[const SizedBox(width: 6), const StatusPill('Best match', tone: PillTone.responsible)],
                    ],
                  ),
                  const SizedBox(height: 4),
                  Text(
                    '${slot.available} yes · ${slot.maybe} maybe · ${slot.unavailable} no${slot.conflicts > 0 ? ' (${slot.conflicts} with conflicts)' : ''} · ${slot.noResponse} pending',
                    style: AppText.bodySm,
                  ),
                  const SizedBox(height: 4),
                  LabeledProgress(value: total == 0 ? 0 : (slot.available + slot.maybe * 0.5) / total, height: 6),
                ],
              ),
            ),
            if (onFinalize != null) ...[const SizedBox(width: 8), PillAction(label: 'Finalize', onPressed: onFinalize)],
          ],
        ),
      ),
    );
  }
}
