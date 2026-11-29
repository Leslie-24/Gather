import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../app/theme/app_colors.dart';
import '../../../app/theme/app_theme.dart';
import '../../../core/utils/validators.dart';
import '../../../core/widgets/avatars.dart';
import '../../../core/widgets/buttons.dart';
import '../../../core/widgets/cards.dart';
import '../../../core/widgets/feedback.dart';
import '../../../core/widgets/gather_header.dart';
import '../../../core/widgets/states.dart';
import '../../groups/data/group_repository.dart';
import '../../groups/domain/group_models.dart';
import '../../tasks/data/task_repository.dart';
import '../../tasks/domain/event_task.dart';
import '../data/event_repository.dart';
import '../domain/event_models.dart';

class CompleteEventScreen extends ConsumerStatefulWidget {
  const CompleteEventScreen({super.key, required this.occurrenceId});
  final String occurrenceId;

  @override
  ConsumerState<CompleteEventScreen> createState() => _CompleteEventScreenState();
}

class _CompleteEventScreenState extends ConsumerState<CompleteEventScreen> {
  final _form = GlobalKey<FormState>();
  final _summary = TextEditingController();
  final _problems = TextEditingController();
  Set<String>? _attended;
  bool _saving = false;

  @override
  void dispose() {
    _summary.dispose();
    _problems.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final occAsync = ref.watch(occurrenceProvider(widget.occurrenceId));
    final occ = occAsync.asData?.value;
    if (occ == null) {
      return Scaffold(
        appBar: const DetailAppBar(title: 'File report'),
        body: occAsync.hasError ? ErrorView(error: occAsync.error!) : const LoadingView(),
      );
    }
    final key = (groupId: occ.groupId, occurrenceId: occ.id);
    final members = ref.watch(groupMembersProvider(occ.groupId)).asData?.value ?? const <Membership>[];
    final att = ref.watch(attendanceProvider(key)).asData?.value ?? const <Attendance>[];
    final tasks = ref.watch(occurrenceTasksProvider(key)).asData?.value ?? const <EventTask>[];
    _attended ??= {
      for (final a in att)
        if (a.rsvp == Rsvp.going) a.userId,
      if (occ.primaryId != null) occ.primaryId!,
    };
    final done = tasks.where((t) => t.completed).toList();
    final open = tasks.where((t) => !t.completed).toList();

    return Scaffold(
      appBar: const DetailAppBar(title: 'Completion report'),
      body: Form(
        key: _form,
        child: ListView(
          padding: const EdgeInsets.fromLTRB(AppSpacing.margin, 16, AppSpacing.margin, 32),
          children: [
            Text(occ.title, style: AppText.headlineLg),
            Text(occ.groupName, style: AppText.bodySm),
            const SizedBox(height: 16),
            GCard(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('Tasks', style: AppText.headlineSm),
                  const SizedBox(height: 8),
                  Text('${done.length} completed · ${open.length} unfinished', style: AppText.bodyMd),
                  for (final t in open)
                    Padding(
                      padding: const EdgeInsets.only(top: 4),
                      child: Text(
                        '• ${t.title}${t.assigneeName != null ? ' (${t.assigneeName})' : ''}',
                        style: AppText.bodySm.copyWith(color: AppColors.amberText),
                      ),
                    ),
                  if (open.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.only(top: 8),
                      child: Text('Unfinished tasks are recorded in the report.', style: AppText.bodySm),
                    ),
                ],
              ),
            ),
            const SizedBox(height: 16),
            TextFormField(
              controller: _summary,
              maxLines: 4,
              validator: Validators.required('Summary', min: 3, max: 3000),
              decoration: const InputDecoration(labelText: 'Event summary', hintText: 'What happened? Key outcomes and decisions.'),
            ),
            const SizedBox(height: 12),
            TextFormField(
              controller: _problems,
              maxLines: 3,
              validator: Validators.optional(max: 2000),
              decoration: const InputDecoration(labelText: 'Problems encountered (optional)'),
            ),
            const SizedBox(height: 20),
            Row(
              children: [
                Expanded(child: Text('Who attended?', style: AppText.headlineSm)),
                Text('${_attended!.length} selected', style: AppText.labelMd),
              ],
            ),
            const SizedBox(height: 8),
            GCard(
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: Column(
                children: [
                  for (final m in members)
                    CheckboxListTile(
                      value: _attended!.contains(m.userId),
                      onChanged: (v) => setState(() => v == true ? _attended!.add(m.userId) : _attended!.remove(m.userId)),
                      secondary: MemberAvatar(name: m.displayName, photoUrl: m.photoUrl, size: 32),
                      title: Text(m.displayName, style: AppText.labelLg),
                      subtitle: Text(att.where((a) => a.userId == m.userId).firstOrNull?.rsvp.name ?? 'no RSVP', style: AppText.bodySm),
                    ),
                ],
              ),
            ),
            const SizedBox(height: 24),
            PrimaryButton(
              label: 'Submit report & mark completed',
              icon: Icons.task_alt,
              loading: _saving,
              onPressed: () async {
                if (!_form.currentState!.validate()) return;
                setState(() => _saving = true);
                final ok = await runAction(
                  context,
                  () => ref
                      .read(eventRepositoryProvider)
                      .completeOccurrence(occ.id, summary: _summary.text.trim(), problems: _problems.text.trim(), attendedUserIds: _attended!.toList())
                      .then((_) => true),
                  success: 'Report filed. The group has been notified.',
                );
                if (!context.mounted) return;
                setState(() => _saving = false);
                if (ok == true) context.pushReplacement('/occurrence/${occ.id}/report');
              },
            ),
          ],
        ),
      ),
    );
  }
}
