import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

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
import '../data/event_repository.dart';
import '../domain/event_models.dart';

class EventReportScreen extends ConsumerWidget {
  const EventReportScreen({super.key, required this.occurrenceId});
  final String occurrenceId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final report = ref.watch(reportProvider(occurrenceId));
    final occ = ref.watch(occurrenceProvider(occurrenceId)).asData?.value;
    return Scaffold(
      appBar: const DetailAppBar(title: 'Event report'),
      body: AsyncView(
        value: report,
        data: (r) {
          if (r == null) {
            return const EmptyState(
              icon: Icons.assignment_outlined,
              title: 'No report yet',
              message: 'The report appears here once the event is marked complete.',
            );
          }
          return ListView(
            padding: const EdgeInsets.fromLTRB(AppSpacing.margin, 16, AppSpacing.margin, 32),
            children: [
              Row(
                children: [
                  const StatusPill('Completed', tone: PillTone.confirmed, icon: Icons.task_alt),
                  if (r.late) ...[const SizedBox(width: 8), const StatusPill('Late report', tone: PillTone.pending)],
                ],
              ),
              const SizedBox(height: 8),
              Text(r.title, style: AppText.headlineLg),
              if (r.start != null) Text(Fmt.dayLong(r.start!), style: AppText.bodySm),
              const SizedBox(height: 16),
              GCard(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Eyebrow('Summary'),
                    const SizedBox(height: 4),
                    Text(r.summary, style: AppText.bodyLg),
                    if (r.problems.isNotEmpty) ...[
                      const SizedBox(height: 14),
                      const Eyebrow('Problems encountered', color: AppColors.amberText),
                      const SizedBox(height: 4),
                      Text(r.problems, style: AppText.bodyMd),
                    ],
                    const SizedBox(height: 14),
                    Row(
                      children: [
                        MemberAvatar(name: r.submittedByName, size: 28),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            'Submitted by ${r.submittedByName}${r.submittedAt != null ? ' · ${Fmt.dateTime(r.submittedAt!)}' : ''}',
                            style: AppText.bodySm,
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  Expanded(
                    child: StatTile(label: 'Attended', value: '${r.attendedCount}'),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: StatTile(label: 'Tasks done', value: '${r.completedTasks.length}'),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: StatTile(label: 'Unfinished', value: '${r.unfinishedTasks.length}'),
                  ),
                ],
              ),
              if (r.completedTasks.isNotEmpty || r.unfinishedTasks.isNotEmpty) ...[
                const SizedBox(height: 12),
                GCard(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      for (final t in r.completedTasks) _TaskLine(done: true, title: t.title, who: t.assignee),
                      for (final t in r.unfinishedTasks) _TaskLine(done: false, title: t.title, who: t.assignee),
                    ],
                  ),
                ),
              ],
              if (occ != null) ...[const SizedBox(height: 16), _Feedback(occ: occ)],
            ],
          );
        },
      ),
    );
  }
}

class _TaskLine extends StatelessWidget {
  const _TaskLine({required this.done, required this.title, this.who});
  final bool done;
  final String title;
  final String? who;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 4),
    child: Row(
      children: [
        Icon(done ? Icons.check_circle : Icons.radio_button_unchecked, size: 18, color: done ? AppColors.forest : AppColors.amber),
        const SizedBox(width: 8),
        Expanded(child: Text(title, style: AppText.bodyMd)),
        if (who != null) Text(who!, style: AppText.bodySm),
      ],
    ),
  );
}

class _Feedback extends ConsumerStatefulWidget {
  const _Feedback({required this.occ});
  final Occurrence occ;

  @override
  ConsumerState<_Feedback> createState() => _FeedbackState();
}

class _FeedbackState extends ConsumerState<_Feedback> {
  int _rating = 0;
  final _comment = TextEditingController();
  bool _sending = false;

  @override
  void dispose() {
    _comment.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final user = ref.watch(currentUserProvider).asData?.value;
    final list = ref.watch(feedbackProvider((groupId: widget.occ.groupId, occurrenceId: widget.occ.id))).asData?.value ?? const <EventFeedback>[];
    final mine = list.where((f) => f.userId == user?.id).firstOrNull;
    final avg = list.isEmpty ? null : list.map((f) => f.rating).reduce((a, b) => a + b) / list.length;
    return GCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(child: Text('Member feedback', style: AppText.headlineSm)),
              if (avg != null) StatusPill('${avg.toStringAsFixed(1)} ★ · ${list.length}', tone: PillTone.confirmed),
            ],
          ),
          const SizedBox(height: 8),
          if (mine == null && user != null) ...[
            Row(
              children: [
                for (var i = 1; i <= 5; i++)
                  IconButton(
                    tooltip: '$i star${i == 1 ? '' : 's'}',
                    onPressed: () => setState(() => _rating = i),
                    icon: Icon(i <= _rating ? Icons.star_rounded : Icons.star_outline_rounded, color: AppColors.amber),
                  ),
              ],
            ),
            TextField(
              controller: _comment,
              maxLines: 2,
              maxLength: 1000,
              decoration: const InputDecoration(hintText: 'What went well? What could improve?'),
            ),
            SecondaryButton(
              label: 'Share feedback',
              loading: _sending,
              onPressed: _rating == 0
                  ? null
                  : () async {
                      setState(() => _sending = true);
                      await runAction(
                        context,
                        () => ref
                            .read(eventRepositoryProvider)
                            .submitFeedback(occ: widget.occ, uid: user.id, displayName: user.displayName, rating: _rating, comment: _comment.text),
                        success: 'Thanks for your feedback.',
                      );
                      if (mounted) setState(() => _sending = false);
                    },
            ),
            const SizedBox(height: 8),
          ],
          for (final f in list)
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: MemberAvatar(name: f.displayName, size: 32),
              title: Text('${'★' * f.rating}${'☆' * (5 - f.rating)}', style: AppText.labelLg.copyWith(color: AppColors.amber)),
              subtitle: Text(f.comment.isEmpty ? f.displayName : '${f.comment}\n— ${f.displayName}', style: AppText.bodySm),
            ),
          if (list.isEmpty && mine == null && user == null) Text('No feedback yet.', style: AppText.bodySm),
        ],
      ),
    );
  }
}
