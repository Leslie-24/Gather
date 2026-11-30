import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:image_picker/image_picker.dart';

import '../../../app/theme/app_colors.dart';
import '../../../app/theme/app_theme.dart';
import '../../../core/utils/inline_image.dart';
import '../../../core/utils/validators.dart';
import '../../../core/widgets/buttons.dart';
import '../../../core/widgets/cards.dart';
import '../../../core/widgets/feedback.dart';
import '../../../core/widgets/gather_header.dart';
import '../../../core/widgets/states.dart';
import '../data/group_repository.dart';
import '../domain/group_models.dart';
import 'create_group_screen.dart';

class EditGroupScreen extends ConsumerStatefulWidget {
  const EditGroupScreen({super.key, required this.groupId});
  final String groupId;

  @override
  ConsumerState<EditGroupScreen> createState() => _EditGroupScreenState();
}

class _EditGroupScreenState extends ConsumerState<EditGroupScreen> {
  final _form = GlobalKey<FormState>();
  final _name = TextEditingController();
  final _desc = TextEditingController();
  GroupType _type = GroupType.other;
  int _lead = 24;
  bool _membersCreate = true;
  bool _loaded = false;
  bool _saving = false;

  @override
  void dispose() {
    _name.dispose();
    _desc.dispose();
    super.dispose();
  }

  void _load(Group g) {
    if (_loaded) return;
    _loaded = true;
    _name.text = g.name;
    _desc.text = g.description;
    _type = g.type;
    _lead = g.settings.confirmationLeadHours;
    _membersCreate = g.settings.membersCanCreateEvents;
  }

  Future<void> _save() async {
    if (!_form.currentState!.validate()) return;
    setState(() => _saving = true);
    final ok = await runAction(
      context,
      () => ref
          .read(groupRepositoryProvider)
          .updateGroup(
            widget.groupId,
            name: _name.text,
            type: _type,
            description: _desc.text,
            settings: GroupSettings(confirmationLeadHours: _lead, membersCanCreateEvents: _membersCreate),
          )
          .then((_) => true),
      success: 'Group updated.',
    );
    if (!mounted) return;
    setState(() => _saving = false);
    if (ok == true) context.pop();
  }

  Future<void> _pickCover() async {
    final x = await ImagePicker().pickImage(source: ImageSource.gallery, maxWidth: 720, maxHeight: 720, imageQuality: 60);
    if (x == null || !mounted) return;
    final bytes = await x.readAsBytes();
    if (!mounted) return;
    await runAction(context, () => ref.read(groupRepositoryProvider).uploadCover(widget.groupId, bytes), success: 'Cover updated.');
  }

  @override
  Widget build(BuildContext context) {
    final group = ref.watch(groupProvider(widget.groupId));
    final me = ref.watch(myMembershipProvider(widget.groupId));
    return Scaffold(
      appBar: const DetailAppBar(title: 'Edit group'),
      body: AsyncView(
        value: group,
        data: (g) {
          if (g == null) return const EmptyState(icon: Icons.group_off_outlined, title: 'Group not found', message: 'It may have been deleted.');
          _load(g);
          return Form(
            key: _form,
            child: ListView(
              padding: const EdgeInsets.all(AppSpacing.margin),
              children: [
                GCard(
                  onTap: _pickCover,
                  padding: EdgeInsets.zero,
                  child: SizedBox(
                    height: 140,
                    child: photoProvider(g.photoUrl) == null
                        ? Center(
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                const Icon(Icons.add_photo_alternate_outlined, color: AppColors.forest),
                                Text('Add cover image', style: AppText.labelMd),
                              ],
                            ),
                          )
                        : Image(image: photoProvider(g.photoUrl)!, fit: BoxFit.cover, width: double.infinity),
                  ),
                ),
                const SizedBox(height: 20),
                GroupTypePicker(value: _type, onChanged: (t) => setState(() => _type = t)),
                const SizedBox(height: 16),
                TextFormField(
                  controller: _name,
                  validator: Validators.required('Group name', min: 2, max: 80),
                  decoration: const InputDecoration(labelText: 'Group name'),
                ),
                const SizedBox(height: 14),
                TextFormField(
                  controller: _desc,
                  maxLines: 3,
                  validator: Validators.optional(max: 500),
                  decoration: const InputDecoration(labelText: 'Description'),
                ),
                const SizedBox(height: 24),
                Text('Responsibility rescue', style: AppText.headlineSm),
                const SizedBox(height: 4),
                Text(
                  'Leads must confirm this many hours before an event. Unconfirmed responsibilities become At Risk and are escalated automatically.',
                  style: AppText.bodySm,
                ),
                Slider(value: _lead.toDouble(), min: 2, max: 72, divisions: 35, label: '$_lead h', onChanged: (v) => setState(() => _lead = v.round())),
                Text('Confirmation deadline: $_lead hours before start', style: AppText.labelMd),
                const SizedBox(height: 12),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  value: _membersCreate,
                  onChanged: (v) => setState(() => _membersCreate = v),
                  title: const Text('Members can create events'),
                  subtitle: const Text('When off, only administrators can schedule events.'),
                ),
                const SizedBox(height: 20),
                PrimaryButton(label: 'Save changes', loading: _saving, onPressed: _save),
                if (me?.role == MemberRole.owner) ...[
                  const SizedBox(height: 32),
                  OutlinedButton.icon(
                    style: OutlinedButton.styleFrom(
                      foregroundColor: AppColors.coral,
                      side: const BorderSide(color: AppColors.coral),
                    ),
                    icon: const Icon(Icons.delete_outline),
                    label: const Text('Delete group'),
                    onPressed: () async {
                      final ok = await confirmDialog(
                        context,
                        title: 'Delete ${g.name}?',
                        message: 'All events, tasks, announcements and history for this group will be permanently deleted.',
                        confirm: 'Delete',
                        destructive: true,
                      );
                      if (!ok || !context.mounted) return;
                      final done = await runAction(
                        context,
                        () => ref.read(groupRepositoryProvider).deleteGroup(g.id).then((_) => true),
                        success: 'Group deleted.',
                      );
                      if (done == true && context.mounted) context.go('/groups');
                    },
                  ),
                ],
              ],
            ),
          );
        },
      ),
    );
  }
}
