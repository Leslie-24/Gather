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
import '../data/responsibility_repository.dart';
import '../domain/handover.dart';

class HandoverScreen extends ConsumerStatefulWidget {
  const HandoverScreen({super.key, required this.handoverId});
  final String handoverId;

  @override
  ConsumerState<HandoverScreen> createState() => _HandoverScreenState();
}

class _HandoverScreenState extends ConsumerState<HandoverScreen> {
  bool _busy = false;

  Future<void> _respond(Handover h, bool accept) async {
    String note = '';
    if (!accept) {
      final r = await promptText(context, title: 'Decline handover', hint: 'Optional note for ${h.fromName}', confirm: 'Decline');
      if (r == null) return;
      note = r;
    }
    if (!mounted) return;
    setState(() => _busy = true);
    final ok = await runAction(
      context,
      () => ref.read(responsibilityRepositoryProvider).respondHandover(h.id, accept: accept, note: note),
      success: accept ? 'You are now responsible for ${h.eventTitle}.' : 'Handover declined.',
    );
    if (!mounted) return;
    setState(() => _busy = false);
    if (ok != null && accept) context.pushReplacement('/occurrence/${h.occurrenceId}');
  }

  @override
  Widget build(BuildContext context) {
    final uid = ref.watch(currentUidProvider);
    final h = ref.watch(handoverProvider(widget.handoverId));
    return Scaffold(
      appBar: const DetailAppBar(title: 'Responsibility handover'),
      body: AsyncView(
        value: h,
        data: (h) {
          if (h == null) return const EmptyState(icon: Icons.swap_horiz, title: 'Request not found', message: 'It may have been cancelled.');
          final isTarget = h.toUserId == uid;
          final isRequester = h.fromUserId == uid;
          return ListView(
            padding: const EdgeInsets.all(AppSpacing.margin),
            children: [
              GCard(
                rail: const Color(0xFFF2A65A),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        StatusPill(switch (h.status) {
                          HandoverStatus.pending => 'Awaiting acceptance',
                          HandoverStatus.accepted => 'Accepted',
                          HandoverStatus.rejected => 'Declined',
                          HandoverStatus.cancelled => 'Cancelled',
                          HandoverStatus.expired => 'Expired',
                        }, tone: h.isPending ? PillTone.pending : (h.status == HandoverStatus.accepted ? PillTone.confirmed : PillTone.muted)),
                        const Spacer(),
                        Text(h.groupName, style: AppText.bodySm),
                      ],
                    ),
                    const SizedBox(height: 10),
                    Text(h.eventTitle, style: AppText.headlineLg),
                    Text('${Fmt.dayLong(h.start)} · ${Fmt.timeRange(h.start, h.end)}', style: AppText.bodyMd.copyWith(color: AppColors.onSurfaceVariant)),
                    const SizedBox(height: 16),
                    Row(
                      children: [
                        Expanded(
                          child: _Party(name: h.fromName, photoUrl: h.fromPhotoUrl, label: 'Current ${h.roleLabel.toLowerCase()}'),
                        ),
                        const Icon(Icons.arrow_forward, color: AppColors.muted),
                        Expanded(
                          child: _Party(name: h.toName, label: 'Proposed replacement'),
                        ),
                      ],
                    ),
                    if (h.reason.isNotEmpty) ...[
                      const SizedBox(height: 14),
                      InsetPanel(
                        child: Text('“${h.reason}”', style: AppText.bodyMd.copyWith(fontStyle: FontStyle.italic)),
                      ),
                    ],
                    if (h.responseNote.isNotEmpty) ...[const SizedBox(height: 8), Text('Response: ${h.responseNote}', style: AppText.bodySm)],
                  ],
                ),
              ),
              const SizedBox(height: 16),
              if (h.isPending && isTarget) ...[
                InsetPanel(
                  color: AppColors.lightGreen,
                  child: Text(
                    'Accepting makes you the ${h.roleLabel.toLowerCase()} for this event. Gather re-checks your schedule across all groups before finalising.',
                    style: AppText.bodySm,
                  ),
                ),
                const SizedBox(height: 12),
                PrimaryButton(label: 'Accept responsibility', icon: Icons.verified_outlined, loading: _busy, onPressed: () => _respond(h, true)),
                const SizedBox(height: 8),
                SecondaryButton(label: 'Decline', onPressed: _busy ? null : () => _respond(h, false)),
              ],
              if (h.isPending && isRequester)
                SecondaryButton(
                  label: 'Cancel request',
                  onPressed: () => runAction(context, () => ref.read(responsibilityRepositoryProvider).cancelHandover(h.id), success: 'Request cancelled.'),
                ),
              const SizedBox(height: 8),
              GhostButton(label: 'Open event', icon: Icons.event, color: AppColors.forest, onPressed: () => context.push('/occurrence/${h.occurrenceId}')),
            ],
          );
        },
      ),
    );
  }
}

class _Party extends StatelessWidget {
  const _Party({required this.name, required this.label, this.photoUrl});
  final String name;
  final String label;
  final String? photoUrl;

  @override
  Widget build(BuildContext context) => Column(
    children: [
      MemberAvatar(name: name, photoUrl: photoUrl, size: 52),
      const SizedBox(height: 6),
      Text(name, style: AppText.labelLg, textAlign: TextAlign.center),
      Text(label, style: AppText.bodySm, textAlign: TextAlign.center),
    ],
  );
}
