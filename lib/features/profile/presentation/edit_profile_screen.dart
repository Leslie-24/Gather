import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../app/theme/app_colors.dart';
import '../../../core/utils/validators.dart';
import '../../../core/widgets/buttons.dart';
import '../../../core/widgets/feedback.dart';
import '../../../core/widgets/gather_header.dart';
import '../../../core/widgets/states.dart';
import '../../authentication/data/auth_repository.dart';

class EditProfileScreen extends ConsumerStatefulWidget {
  const EditProfileScreen({super.key});

  @override
  ConsumerState<EditProfileScreen> createState() => _EditProfileScreenState();
}

class _EditProfileScreenState extends ConsumerState<EditProfileScreen> {
  final _form = GlobalKey<FormState>();
  final _name = TextEditingController();
  final _bio = TextEditingController();
  final _phone = TextEditingController();
  bool _loaded = false;
  bool _saving = false;

  @override
  void dispose() {
    _name.dispose();
    _bio.dispose();
    _phone.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final user = ref.watch(currentUserProvider);
    return Scaffold(
      appBar: const DetailAppBar(title: 'Edit profile'),
      body: AsyncView(
        value: user,
        data: (u) {
          if (u == null) return const LoadingView();
          if (!_loaded) {
            _loaded = true;
            _name.text = u.displayName;
            _bio.text = u.bio ?? '';
            _phone.text = u.phone ?? '';
          }
          return Form(
            key: _form,
            child: ListView(
              padding: const EdgeInsets.all(AppSpacing.margin),
              children: [
                TextFormField(
                  controller: _name,
                  textCapitalization: TextCapitalization.words,
                  validator: Validators.required('Name', min: 2, max: 80),
                  decoration: const InputDecoration(labelText: 'Display name'),
                ),
                const SizedBox(height: 12),
                TextFormField(
                  controller: _bio,
                  maxLines: 3,
                  validator: Validators.optional(max: 300),
                  decoration: const InputDecoration(labelText: 'About you (optional)'),
                ),
                const SizedBox(height: 12),
                TextFormField(
                  controller: _phone,
                  keyboardType: TextInputType.phone,
                  validator: (v) => (v ?? '').trim().isNotEmpty && !RegExp(r'^[+\d][\d\s-]{5,29}$').hasMatch(v!.trim()) ? 'Enter a valid phone number' : null,
                  decoration: const InputDecoration(labelText: 'Phone (optional, visible to group members)'),
                ),
                const SizedBox(height: 24),
                PrimaryButton(
                  label: 'Save',
                  loading: _saving,
                  onPressed: () async {
                    if (!_form.currentState!.validate()) return;
                    setState(() => _saving = true);
                    final ok = await runAction(
                      context,
                      () => ref.read(authRepositoryProvider).updateProfile(u.id, displayName: _name.text, bio: _bio.text, phone: _phone.text).then((_) => true),
                      success: 'Profile updated.',
                    );
                    if (!context.mounted) return;
                    setState(() => _saving = false);
                    if (ok == true) context.pop();
                  },
                ),
              ],
            ),
          );
        },
      ),
    );
  }
}
