import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../app/theme/app_colors.dart';
import '../../../app/theme/app_theme.dart';
import '../../../core/utils/validators.dart';
import '../../../core/widgets/buttons.dart';
import '../../../core/widgets/feedback.dart';
import '../../../core/widgets/gather_header.dart';
import '../data/group_repository.dart';
import '../domain/group_models.dart';

class GroupTypePicker extends StatelessWidget {
  const GroupTypePicker({super.key, required this.value, required this.onChanged});
  final GroupType value;
  final ValueChanged<GroupType> onChanged;

  @override
  Widget build(BuildContext context) {
    return Wrap(
      spacing: 8,
      runSpacing: 8,
      children: [
        for (final t in GroupType.values)
          ChoiceChip(
            avatar: Icon(t.icon, size: 18, color: t == value ? AppColors.white : AppColors.forest),
            label: Text(t.label, style: AppText.labelLg.copyWith(color: t == value ? AppColors.white : AppColors.charcoal)),
            selected: t == value,
            onSelected: (_) => onChanged(t),
          ),
      ],
    );
  }
}

class CreateGroupScreen extends ConsumerStatefulWidget {
  const CreateGroupScreen({super.key});

  @override
  ConsumerState<CreateGroupScreen> createState() => _CreateGroupScreenState();
}

class _CreateGroupScreenState extends ConsumerState<CreateGroupScreen> {
  final _form = GlobalKey<FormState>();
  final _name = TextEditingController();
  final _desc = TextEditingController();
  GroupType _type = GroupType.family;
  bool _saving = false;

  @override
  void dispose() {
    _name.dispose();
    _desc.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (!_form.currentState!.validate()) return;
    setState(() => _saving = true);
    final id = await runAction(
      context,
      () => ref.read(groupRepositoryProvider).createGroup(name: _name.text.trim(), type: _type, description: _desc.text.trim()),
      success: 'Group created.',
    );
    if (!mounted) return;
    setState(() => _saving = false);
    if (id != null) context.pushReplacement('/groups/$id?tab=members');
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: const DetailAppBar(title: 'New group'),
      body: Form(
        key: _form,
        child: ListView(
          padding: const EdgeInsets.all(AppSpacing.margin),
          children: [
            Text('What kind of group?', style: AppText.headlineSm),
            const SizedBox(height: 12),
            GroupTypePicker(value: _type, onChanged: (t) => setState(() => _type = t)),
            const SizedBox(height: 24),
            TextFormField(
              controller: _name,
              textCapitalization: TextCapitalization.words,
              validator: Validators.required('Group name', min: 2, max: 80),
              decoration: const InputDecoration(labelText: 'Group name', hintText: 'e.g. Sunday Choir'),
            ),
            const SizedBox(height: 14),
            TextFormField(
              controller: _desc,
              maxLines: 3,
              validator: Validators.optional(max: 500),
              decoration: const InputDecoration(labelText: 'Description (optional)'),
            ),
            const SizedBox(height: 24),
            Text('You will be the group owner. You can invite members and assign administrators next.', style: AppText.bodySm),
            const SizedBox(height: 16),
            PrimaryButton(label: 'Create group', loading: _saving, onPressed: _submit),
          ],
        ),
      ),
    );
  }
}
