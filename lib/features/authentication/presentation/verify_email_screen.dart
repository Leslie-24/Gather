import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../app/theme/app_colors.dart';
import '../../../app/theme/app_theme.dart';
import '../../../core/widgets/buttons.dart';
import '../../../core/widgets/feedback.dart';
import '../data/auth_repository.dart';
import 'auth_widgets.dart';

class VerifyEmailScreen extends ConsumerStatefulWidget {
  const VerifyEmailScreen({super.key});

  @override
  ConsumerState<VerifyEmailScreen> createState() => _VerifyEmailScreenState();
}

class _VerifyEmailScreenState extends ConsumerState<VerifyEmailScreen> {
  Timer? _poll;
  bool _checking = false;
  DateTime? _lastSent;

  @override
  void initState() {
    super.initState();
    // Poll the auth server (not a backend simulation) so the screen advances
    // as soon as the link is clicked on any device.
    _poll = Timer.periodic(const Duration(seconds: 5), (_) => _check(silent: true));
  }

  @override
  void dispose() {
    _poll?.cancel();
    super.dispose();
  }

  Future<void> _check({bool silent = false}) async {
    if (_checking) return;
    setState(() => _checking = true);
    try {
      final ok = await ref.read(authRepositoryProvider).reloadVerified();
      if (!ok && !silent && mounted) showSnack(context, 'Not verified yet. Check your inbox and spam folder.');
    } catch (_) {
      // ignore transient errors while polling
    } finally {
      if (mounted) setState(() => _checking = false);
    }
  }

  Future<void> _resend() async {
    if (_lastSent != null && DateTime.now().difference(_lastSent!) < const Duration(seconds: 60)) {
      showSnack(context, 'Please wait a minute before requesting another email.');
      return;
    }
    await runAction(context, () => ref.read(authRepositoryProvider).sendVerification(), success: 'Verification email sent.');
    _lastSent = DateTime.now();
  }

  @override
  Widget build(BuildContext context) {
    final email = ref.watch(authStateProvider).asData?.value?.email ?? '';
    return AuthScaffold(
      title: 'Verify your email',
      subtitle: 'We sent a link to $email. Open it to activate your account — this screen updates automatically.',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Container(
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(color: AppColors.lightGreen, borderRadius: BorderRadius.circular(AppRadius.lg)),
            child: Row(
              children: [
                const Icon(Icons.mark_email_unread_outlined, color: AppColors.forest),
                const SizedBox(width: 12),
                Expanded(child: Text('Verification protects your groups and is required before accepting email invitations.', style: AppText.bodyMd)),
              ],
            ),
          ),
          const SizedBox(height: 20),
          PrimaryButton(label: "I've verified my email", loading: _checking, onPressed: _check),
          const SizedBox(height: 10),
          SecondaryButton(label: 'Resend email', onPressed: _resend),
          const SizedBox(height: 10),
          GhostButton(label: 'Use a different account', onPressed: () => ref.read(authRepositoryProvider).signOut()),
        ],
      ),
    );
  }
}
