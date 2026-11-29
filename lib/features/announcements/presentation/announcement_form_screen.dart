import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../app/theme/app_colors.dart';
import '../../../app/theme/app_theme.dart';
import '../../../core/utils/validators.dart';
import '../../../core/widgets/avatars.dart';
import '../../../core/widgets/buttons.dart';
import '../../../core/widgets/feedback.dart';
import '../../../core/widgets/gather_header.dart';
import '../../../core/widgets/states.dart';
import '../../authentication/data/auth_repository.dart';
import '../../groups/data/group_repository.dart';
import '../../groups/domain/group_models.dart';
import '../data/announcement_repository.dart';
import '../domain/announcement.dart';

/// Create (with [groupId]) or edit (with [announcementId]) an announcement.
class AnnouncementFormScreen extends ConsumerStatefulWidget {
  const AnnouncementFormScreen({super.key, this.groupId, this.announcementId});
  final String? groupId;
  final String? announcementId;

  @override
  ConsumerState<AnnouncementFormScreen> createState() => _AnnouncementFormScreenState();
}

class _AnnouncementFormScreenState extends ConsumerState<AnnouncementFormScreen> {
  final _form = GlobalKey<FormState>();
  final _title = TextEditingController();
  final _body = TextEditingController();
  bool _requireAck = true;
  bool _pinned = false;
  bool _everyone = true;
  final Set<String> _targets = {};
  bool _saving = false;
  bool _loaded = false;

  @override
  void dispose() {
    _title.dispose();
    _body.dispose();
    super.dispose();
  }

  void _load(Announcement a) {
    if (_loaded) return;
    _loaded = true;
    _title.text = a.title;
    _body.text = a.body;
    _requireAck = a.requireAck;
    _pinned = a.pinned;
  }

  @override
  Widget build(BuildContext context) {
    final editing = widget.announcementId != null;
    Announcement? existing;
    if (editing) {
      final a = ref.watch(announcementProvider(widget.announcementId!));
      existing = a.asData?.value;
      if (existing == null) {
        return Scaffold(
          appBar: const DetailAppBar(title: 'Edit announcement'),
          body: a.hasError ? ErrorView(error: a.error!) : const LoadingView(),
        );
      }
      _load(existing);
    }
    final groupId = widget.groupId ?? existing!.groupId;
    final group = ref.watch(groupProvider(groupId)).asData?.value;
    final members = ref.watch(groupMembersProvider(groupId)).asData?.value ?? const <Membership>[];
    final user = ref.watch(currentUserProvider).asData?.value;

    return Scaffold(
      appBar: DetailAppBar(title: editing ? 'Edit announcement' : 'New announcement'),
      body: Form(
        key: _form,
        child: ListView(
          padding: const EdgeInsets.all(AppSpacing.margin),
          children: [
            if (group != null) Text('To ${group.name}', style: AppText.labelMd),
            const SizedBox(height: 12),
            TextFormField(
              controller: _title,
              validator: Validators.required('Title', min: 2, max: 120),
              decoration: const InputDecoration(labelText: 'Title'),
            ),
            const SizedBox(height: 12),
            TextFormField(
              controller: _body,
              minLines: 4,
              maxLines: 10,
              validator: Validators.required('Message', max: 4000),
              decoration: const InputDecoration(labelText: 'Message', alignLabelWithHint: true),
            ),
            const SizedBox(height: 12),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              value: _requireAck,
              onChanged: (v) => setState(() => _requireAck = v),
              title: const Text('Require acknowledgment'),
              subtitle: const Text('Track who has seen and acknowledged it. Reminders go out after 24h.'),
            ),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              value: _pinned,
              onChanged: (v) => setState(() => _pinned = v),
              title: const Text('Pin to the top'),
              subtitle: const Text('Shown on the group\'s event pages'),
            ),
            if (!editing) ...[
              const SizedBox(height: 8),
              Text('Audience', style: AppText.headlineSm),
              RadioGroup<bool>(
                groupValue: _everyone,
                onChanged: (v) => setState(() => _everyone = v ?? true),
                child: const Column(
                  children: [
                    RadioListTile(contentPadding: EdgeInsets.zero, value: true, title: Text('Everyone in the group')),
                    RadioListTile(contentPadding: EdgeInsets.zero, value: false, title: Text('Selected members')),
                  ],
                ),
              ),
              if (!_everyone)
                for (final m in members.where((m) => m.userId != user?.id))
                  CheckboxListTile(
                    value: _targets.contains(m.userId),
                    onChanged: (v) => setState(() => v == true ? _targets.add(m.userId) : _targets.remove(m.userId)),
                    secondary: MemberAvatar(name: m.displayName, photoUrl: m.photoUrl, size: 32),
                    title: Text(m.displayName),
                  ),
            ],
            const SizedBox(height: 20),
            PrimaryButton(
              label: editing ? 'Save' : 'Post announcement',
              icon: Icons.campaign_outlined,
              loading: _saving,
              onPressed: () async {
                if (!_form.currentState!.validate() || user == null || group == null) return;
                if (!editing && !_everyone && _targets.isEmpty) {
                  showSnack(context, 'Select at least one member.', error: true);
                  return;
                }
                setState(() => _saving = true);
                final repo = ref.read(announcementRepositoryProvider);
                final id = await runAction(context, () async {
                  if (editing) {
                    await repo.update(existing!.id, title: _title.text, body: _body.text, requireAck: _requireAck, pinned: _pinned);
                    return existing!.id;
                  }
                  return repo.create(
                    groupId: group.id,
                    groupName: group.name,
                    uid: user.id,
                    authorName: user.displayName,
                    title: _title.text,
                    body: _body.text,
                    requireAck: _requireAck,
                    pinned: _pinned,
                    targetUserIds: _everyone ? const [] : _targets.toList(),
                  );
                }, success: editing ? 'Announcement updated.' : 'Announcement posted. Members are being notified.');
                if (!context.mounted) return;
                setState(() => _saving = false);
                if (id != null) editing ? context.pop() : context.pushReplacement('/announcement/$id');
              },
            ),
            const SizedBox(height: 8),
            Text('Only administrators can post announcements.', style: AppText.bodySm.copyWith(color: AppColors.muted)),
          ],
        ),
      ),
    );
  }
}
