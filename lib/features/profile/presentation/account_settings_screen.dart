import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../app/theme/app_colors.dart';
import '../../../app/theme/app_theme.dart';
import '../../../core/utils/validators.dart';
import '../../../core/widgets/buttons.dart';
import '../../../core/widgets/cards.dart';
import '../../../core/widgets/feedback.dart';
import '../../../core/widgets/gather_header.dart';
import '../../authentication/data/auth_repository.dart';
import '../../authentication/presentation/auth_widgets.dart';

class AccountSettingsScreen extends ConsumerStatefulWidget {
  const AccountSettingsScreen({super.key});

  @override
  ConsumerState<AccountSettingsScreen> createState() => _AccountSettingsScreenState();
}

class _AccountSettingsScreenState extends ConsumerState<AccountSettingsScreen> {
  final _form = GlobalKey<FormState>();
  final _current = TextEditingController();
  final _next = TextEditingController();
  bool _saving = false;

  @override
  void dispose() {
    _current.dispose();
    _next.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final email = ref.watch(authStateProvider).asData?.value?.email ?? '';
    return Scaffold(
      appBar: const DetailAppBar(title: 'Account & security'),
      body: ListView(
        padding: const EdgeInsets.all(AppSpacing.margin),
        children: [
          GCard(
            child: Row(
              children: [
                const Icon(Icons.mail_outline),
                const SizedBox(width: 12),
                Expanded(child: Text(email, style: AppText.labelLg)),
                const Icon(Icons.verified, color: AppColors.forest, size: 18),
              ],
            ),
          ),
          const SizedBox(height: 20),
          Text('Change password', style: AppText.headlineSm),
          const SizedBox(height: 10),
          Form(
            key: _form,
            child: Column(
              children: [
                PasswordField(controller: _current, label: 'Current password', validator: Validators.loginPassword),
                const SizedBox(height: 10),
                PasswordField(controller: _next, label: 'New password', validator: Validators.password),
                const SizedBox(height: 14),
                PrimaryButton(
                  label: 'Update password',
                  loading: _saving,
                  onPressed: () async {
                    if (!_form.currentState!.validate()) return;
                    setState(() => _saving = true);
                    final ok = await runAction(
                      context,
                      () => ref.read(authRepositoryProvider).changePassword(_current.text, _next.text).then((_) => true),
                      success: 'Password updated.',
                    );
                    if (!mounted) return;
                    setState(() => _saving = false);
                    if (ok == true) {
                      _current.clear();
                      _next.clear();
                    }
                  },
                ),
              ],
            ),
          ),
          const SizedBox(height: 32),
          Text('Danger zone', style: AppText.headlineSm.copyWith(color: AppColors.coral)),
          const SizedBox(height: 6),
          Text(
            'Deleting your account removes you from every group and releases your upcoming responsibilities. Groups you own must be transferred first.',
            style: AppText.bodySm,
          ),
          const SizedBox(height: 10),
          OutlinedButton.icon(
            style: OutlinedButton.styleFrom(
              foregroundColor: AppColors.coral,
              side: const BorderSide(color: AppColors.coral),
            ),
            icon: const Icon(Icons.delete_forever_outlined),
            label: const Text('Delete account'),
            onPressed: () async {
              final pw = await promptText(
                context,
                title: 'Delete your account?',
                hint: 'Enter your password to confirm',
                confirm: 'Delete',
                required: true,
                obscure: true,
              );
              if (pw == null || !context.mounted) return;
              await runAction(context, () => ref.read(authRepositoryProvider).deleteAccount(pw), success: 'Your account was deleted.');
            },
          ),
          const SizedBox(height: 24),
          GhostButton(label: 'Sign out', icon: Icons.logout, onPressed: () => ref.read(authRepositoryProvider).signOut()),
        ],
      ),
    );
  }
}
