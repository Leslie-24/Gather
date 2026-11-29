import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../app/theme/app_colors.dart';
import '../../../app/theme/app_theme.dart';
import '../../../core/errors/app_exception.dart';
import '../../../core/utils/validators.dart';
import '../../../core/widgets/buttons.dart';
import '../../../core/widgets/gather_header.dart';
import '../data/group_repository.dart';

class JoinGroupScreen extends ConsumerStatefulWidget {
  const JoinGroupScreen({super.key, this.initialCode});
  final String? initialCode;

  @override
  ConsumerState<JoinGroupScreen> createState() => _JoinGroupScreenState();
}

class _JoinGroupScreenState extends ConsumerState<JoinGroupScreen> {
  final _form = GlobalKey<FormState>();
  late final _code = TextEditingController(text: widget.initialCode ?? '');
  bool _loading = false;
  String? _error;

  @override
  void dispose() {
    _code.dispose();
    super.dispose();
  }

  Future<void> _join() async {
    if (!_form.currentState!.validate()) return;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final r = await ref.read(groupRepositoryProvider).joinWithCode(_code.text.trim().toUpperCase());
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(r.alreadyMember ? 'You are already a member.' : 'You joined the group!')));
      context.pushReplacement('/groups/${r.groupId}');
    } catch (e) {
      setState(() => _error = AppException.from(e).message);
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: const DetailAppBar(title: 'Join a group'),
      body: Form(
        key: _form,
        child: ListView(
          padding: const EdgeInsets.all(AppSpacing.margin),
          children: [
            Container(
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(color: AppColors.lightGreen, borderRadius: BorderRadius.circular(AppRadius.lg)),
              child: Row(
                children: [
                  const Icon(Icons.vpn_key_outlined, color: AppColors.forest),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Text('Enter the 8-character code a group administrator shared with you, or open their invitation link.', style: AppText.bodyMd),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 20),
            TextFormField(
              controller: _code,
              textCapitalization: TextCapitalization.characters,
              inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[A-Za-z0-9]')), LengthLimitingTextInputFormatter(12)],
              validator: Validators.inviteCode,
              style: AppText.headlineMd.copyWith(letterSpacing: 4),
              textAlign: TextAlign.center,
              decoration: const InputDecoration(labelText: 'Invitation code', hintText: 'ABCD2345'),
              onFieldSubmitted: (_) => _join(),
            ),
            if (_error != null)
              Padding(
                padding: const EdgeInsets.only(top: 12),
                child: Text(_error!, style: AppText.bodyMd.copyWith(color: AppColors.coral)),
              ),
            const SizedBox(height: 20),
            PrimaryButton(label: 'Join group', loading: _loading, onPressed: _join),
          ],
        ),
      ),
    );
  }
}
