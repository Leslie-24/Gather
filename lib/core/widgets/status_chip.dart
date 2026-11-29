import 'package:flutter/material.dart';

import '../../app/theme/app_colors.dart';
import '../../app/theme/app_theme.dart';
import '../../features/events/domain/event_models.dart';

enum PillTone { confirmed, responsible, pending, urgent, neutral, muted }

/// Circular status pill ("Confirmed", "Responsible", "Pending Handover", "Urgent").
class StatusPill extends StatelessWidget {
  const StatusPill(this.label, {super.key, this.tone = PillTone.neutral, this.icon, this.uppercase = false});

  final String label;
  final PillTone tone;
  final IconData? icon;
  final bool uppercase;

  @override
  Widget build(BuildContext context) {
    final (bg, fg, border) = switch (tone) {
      PillTone.confirmed => (AppColors.lightGreen, AppColors.forest, null),
      PillTone.responsible => (AppColors.forest, AppColors.white, null),
      PillTone.pending => (AppColors.amberBg, AppColors.amberText, const Color(0x33D97706)),
      PillTone.urgent => (AppColors.coralBg, AppColors.coral, const Color(0x33DC2626)),
      PillTone.neutral => (AppColors.surfaceLow, AppColors.onSurfaceVariant, null),
      PillTone.muted => (AppColors.white, AppColors.muted, AppColors.hairline),
    };
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(999),
        border: border == null ? null : Border.all(color: border),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (icon != null) ...[Icon(icon, size: 13, color: fg), const SizedBox(width: 4)],
          Flexible(
            child: Text(
              uppercase ? label.toUpperCase() : label,
              overflow: TextOverflow.ellipsis,
              style: (uppercase ? AppText.labelSm : AppText.labelMd).copyWith(color: fg),
            ),
          ),
        ],
      ),
    );
  }
}

class ResponsibilityPill extends StatelessWidget {
  const ResponsibilityPill(this.status, {super.key});
  final ResponsibilityStatus status;

  @override
  Widget build(BuildContext context) {
    return switch (status) {
      ResponsibilityStatus.confirmed => StatusPill(status.label, tone: PillTone.confirmed, icon: Icons.check_circle_outline),
      ResponsibilityStatus.reassigned => StatusPill(status.label, tone: PillTone.confirmed, icon: Icons.swap_horiz_rounded),
      ResponsibilityStatus.awaitingConfirmation => StatusPill(status.label, tone: PillTone.pending, icon: Icons.hourglass_top_rounded),
      ResponsibilityStatus.atRisk => StatusPill(status.label, tone: PillTone.urgent, icon: Icons.warning_amber_rounded),
      ResponsibilityStatus.replacementNeeded => StatusPill(status.label, tone: PillTone.urgent, icon: Icons.person_search_outlined),
    };
  }
}

class EventStatusPill extends StatelessWidget {
  const EventStatusPill(this.status, {super.key});
  final EventStatus status;

  @override
  Widget build(BuildContext context) => switch (status) {
    EventStatus.upcoming => StatusPill(status.label, tone: PillTone.neutral, icon: Icons.schedule),
    EventStatus.completed => StatusPill(status.label, tone: PillTone.confirmed, icon: Icons.task_alt),
    EventStatus.cancelled => StatusPill(status.label, tone: PillTone.muted, icon: Icons.block),
    EventStatus.missed => StatusPill(status.label, tone: PillTone.urgent, icon: Icons.report_gmailerrorred),
  };
}

/// Tag-like chip with a coloured dot (group filter).
class DotChip extends StatelessWidget {
  const DotChip({super.key, required this.label, required this.color, required this.selected, required this.onTap, this.leading});
  final String label;
  final Color color;
  final bool selected;
  final VoidCallback onTap;
  final IconData? leading;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: selected ? AppColors.forest : AppColors.surfaceLow,
      shape: const StadiumBorder(),
      child: InkWell(
        customBorder: const StadiumBorder(),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (leading != null)
                Icon(leading, size: 16, color: selected ? AppColors.white : AppColors.charcoal)
              else
                Container(
                  width: 8,
                  height: 8,
                  decoration: BoxDecoration(color: selected ? AppColors.white : color, shape: BoxShape.circle),
                ),
              const SizedBox(width: 8),
              Text(label, style: AppText.labelLg.copyWith(color: selected ? AppColors.white : AppColors.charcoal)),
            ],
          ),
        ),
      ),
    );
  }
}
