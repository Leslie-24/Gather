import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../../app/theme/app_colors.dart';
import '../../../../app/theme/app_theme.dart';
import '../../../../core/utils/formatters.dart';
import '../../../../core/widgets/buttons.dart';
import '../../../../core/widgets/cards.dart';
import '../../../../core/widgets/feedback.dart';
import '../../../../core/widgets/status_chip.dart';
import '../../../authentication/data/auth_repository.dart';
import '../../../responsibilities/data/responsibility_repository.dart';
import '../../domain/event_models.dart';

/// Event card used in calendar day lists and group pages (design: shared_calendar).
class OccurrenceCard extends ConsumerWidget {
  const OccurrenceCard({super.key, required this.occ, this.showDate = false});
  final Occurrence occ;
  final bool showDate;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final uid = ref.watch(currentUidProvider) ?? '';
    final isLead = occ.isResponsible(uid);
    final isBackup = occ.isBackup(uid);
    final cancelled = occ.status == EventStatus.cancelled;
    final when = showDate ? '${Fmt.relativeDay(occ.start)} · ${Fmt.time24(occ.start)}' : Fmt.timeRange(occ.start, occ.end);
    return GCard(
      rail: AppColors.railFor(occ.groupId),
      onTap: () => context.push('/occurrence/${occ.id}'),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(Icons.schedule, size: 16, color: AppColors.onSurfaceVariant),
              const SizedBox(width: 6),
              Text(when, style: AppText.monoTime),
              const Spacer(),
              Flexible(child: StatusPill(occ.groupName)),
            ],
          ),
          const SizedBox(height: 8),
          Text(
            occ.title,
            style: AppText.headlineMd.copyWith(decoration: cancelled ? TextDecoration.lineThrough : null, color: cancelled ? AppColors.muted : null),
          ),
          if (occ.location.isNotEmpty) ...[
            const SizedBox(height: 4),
            Row(
              children: [
                const Icon(Icons.place_outlined, size: 16, color: AppColors.onSurfaceVariant),
                const SizedBox(width: 4),
                Expanded(
                  child: Text(
                    occ.location,
                    style: AppText.bodyMd.copyWith(color: AppColors.onSurfaceVariant),
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ],
            ),
          ],
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              if (occ.status != EventStatus.upcoming) EventStatusPill(occ.status),
              if (isLead && occ.isUpcoming) const StatusPill('You are Responsible (Lead)', tone: PillTone.responsible, icon: Icons.verified_user_outlined),
              if (isBackup && occ.isUpcoming) const StatusPill('You are Backup', tone: PillTone.neutral, icon: Icons.shield_outlined),
              if (occ.isUpcoming && !isLead) ResponsibilityPill(occ.responsibilityStatus),
              if (occ.goingCount > 0) StatusPill('${occ.goingCount} attending', tone: PillTone.confirmed, icon: Icons.check),
            ],
          ),
          if (occ.isUpcoming && occ.responsibilityStatus.needsAttention && !isLead) ...[
            const SizedBox(height: 10),
            InsetPanel(
              color: AppColors.coralBg,
              child: Row(
                children: [
                  const Icon(Icons.notifications_active_outlined, size: 18, color: AppColors.coral),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      occ.responsibilityStatus == ResponsibilityStatus.atRisk ? 'Lead unconfirmed — Rescue Alert Active' : 'Lead Volunteer Needed',
                      style: AppText.labelMd.copyWith(color: AppColors.coral),
                    ),
                  ),
                  if (occ.responsibilityStatus == ResponsibilityStatus.replacementNeeded || isBackup)
                    PillAction(
                      label: 'Claim',
                      background: AppColors.peachDeep,
                      onPressed: () => runAction(context, () => ref.read(responsibilityRepositoryProvider).claim(occ.id), success: 'You are now responsible.'),
                    ),
                ],
              ),
            ),
          ] else if (occ.primaryName != null && !isLead) ...[
            const SizedBox(height: 10),
            InsetPanel(
              child: Row(
                children: [
                  const Icon(Icons.person_outline, size: 18, color: AppColors.onSurfaceVariant),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text.rich(
                      TextSpan(
                        text: 'Lead: ',
                        style: AppText.bodyMd,
                        children: [TextSpan(text: occ.primaryName, style: AppText.labelLg)],
                      ),
                    ),
                  ),
                  if (occ.backupName != null) Text('Backup: ${occ.backupName}', style: AppText.bodySm),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }
}
