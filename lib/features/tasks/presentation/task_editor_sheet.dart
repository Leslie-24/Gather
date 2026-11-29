import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../app/theme/app_colors.dart';
import '../../../app/theme/app_theme.dart';
import '../../../core/utils/validators.dart';
import '../../../core/widgets/avatars.dart';
import '../../../core/widgets/buttons.dart';
import '../../../core/widgets/feedback.dart';
import '../../../core/widgets/pickers.dart';
import '../../authentication/data/auth_repository.dart';
import '../../events/domain/event_models.dart';
import '../../groups/data/group_repository.dart';
import '../../groups/domain/group_models.dart';
import '../data/task_repository.dart';
import '../domain/event_task.dart';

Future<void> showTaskEditor(BuildContext context, {required Occurrence occ, EventTask? task}) {
  return showModalBottomSheet(
    context: context,
    isScrollControlled: true,
    builder: (_) => _TaskEditor(occ: occ, task: task),
  );
}

class _TaskEditor extends ConsumerStatefulWidget {
  const _TaskEditor({required this.occ, this.task});
  final Occurrence occ;
  final EventTask? task;

  @override
  ConsumerState<_TaskEditor> createState() => _TaskEditorState();
}

class _TaskEditorState extends ConsumerState<_TaskEditor> {
  final _form = GlobalKey<FormState>();
  late final _title = TextEditingController(text: widget.task?.title ?? '');
  late final _notes = TextEditingController(text: widget.task?.notes ?? '');
  late String? _assigneeId = widget.task?.assigneeId;
  late String? _assigneeName = widget.task?.assigneeName;
  late DateTime? _due = widget.task?.dueAt;
  late bool _critical = widget.task?.isCritical ?? false;
  bool _saving = false;

  @override
  void dispose() {
    _title.dispose();
    _notes.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (!_form.currentState!.validate()) return;
    final uid = ref.read(currentUidProvider);
    if (uid == null) return;
    setState(() => _saving = true);
    final repo = ref.read(taskRepositoryProvider);
    final ok = await runAction(context, () async {
      if (widget.task == null) {
        await repo.create(
          occ: widget.occ,
          uid: uid,
          title: _title.text,
          notes: _notes.text,
          assigneeId: _assigneeId,
          assigneeName: _assigneeName,
          dueAt: _due,
          priority: _critical ? 'critical' : 'normal',
        );
      } else {
        await repo.update(
          widget.task!,
          uid: uid,
          title: _title.text,
          notes: _notes.text,
          assigneeId: _assigneeId,
          assigneeName: _assigneeName,
          dueAt: _due,
          priority: _critical ? 'critical' : 'normal',
        );
      }
      return true;
    });
    if (!mounted) return;
    setState(() => _saving = false);
    if (ok == true) Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    final members = ref.watch(groupMembersProvider(widget.occ.groupId)).asData?.value ?? const <Membership>[];
    return Padding(
      padding: EdgeInsets.fromLTRB(20, 0, 20, MediaQuery.viewInsetsOf(context).bottom + 20),
      child: Form(
        key: _form,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(widget.task == null ? 'Add event task' : 'Edit task', style: AppText.headlineMd),
            const SizedBox(height: 14),
            TextFormField(
              controller: _title,
              autofocus: widget.task == null,
              validator: Validators.required('Task', max: 200),
              decoration: const InputDecoration(labelText: 'Task'),
            ),
            const SizedBox(height: 10),
            TextFormField(
              controller: _notes,
              maxLines: 2,
              validator: Validators.optional(max: 1000),
              decoration: const InputDecoration(labelText: 'Notes (optional)'),
            ),
            const SizedBox(height: 10),
            InkWell(
              borderRadius: BorderRadius.circular(AppRadius.md),
              onTap: () async {
                final m = await pickMember(context, members: members, title: 'Assign to', allowNone: true);
                if (m != null) {
                  setState(() {
                    _assigneeId = m.userId.isEmpty ? null : m.userId;
                    _assigneeName = m.userId.isEmpty ? null : m.displayName;
                  });
                }
              },
              child: InputDecorator(
                decoration: const InputDecoration(labelText: 'Assignee', suffixIcon: Icon(Icons.expand_more)),
                child: _assigneeName == null
                    ? Text('Unassigned', style: AppText.bodyLg.copyWith(color: AppColors.muted))
                    : Row(
                        children: [
                          MemberAvatar(name: _assigneeName!, size: 24),
                          const SizedBox(width: 8),
                          Text(_assigneeName!, style: AppText.bodyLg),
                        ],
                      ),
              ),
            ),
            const SizedBox(height: 10),
            Row(
              children: [
                Expanded(
                  child: DateTimeField(label: 'Deadline', value: _due, icon: Icons.timer_outlined, onChanged: (v) => setState(() => _due = v)),
                ),
                if (_due != null) IconButton(tooltip: 'Clear deadline', onPressed: () => setState(() => _due = null), icon: const Icon(Icons.close)),
              ],
            ),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              value: _critical,
              onChanged: (v) => setState(() => _critical = v),
              title: const Text('Critical'),
              subtitle: const Text('Highlighted on the readiness checklist'),
            ),
            const SizedBox(height: 8),
            PrimaryButton(label: widget.task == null ? 'Add task' : 'Save task', loading: _saving, onPressed: _save),
            if (widget.task != null) ...[
              const SizedBox(height: 8),
              GhostButton(
                label: 'Delete task',
                icon: Icons.delete_outline,
                color: AppColors.coral,
                onPressed: () async {
                  if (!await confirmDialog(context, title: 'Delete task?', message: widget.task!.title, confirm: 'Delete', destructive: true)) return;
                  if (!context.mounted) return;
                  final done = await runAction(context, () => ref.read(taskRepositoryProvider).delete(widget.task!.id).then((_) => true));
                  if (done == true && context.mounted) Navigator.pop(context);
                },
              ),
            ],
          ],
        ),
      ),
    );
  }
}
