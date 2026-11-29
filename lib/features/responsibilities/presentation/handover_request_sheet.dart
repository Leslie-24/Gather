import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../app/theme/app_colors.dart';
import '../../../app/theme/app_theme.dart';
import '../../../core/widgets/avatars.dart';
import '../../../core/widgets/buttons.dart';
import '../../../core/widgets/cards.dart';
import '../../../core/widgets/feedback.dart';
import '../../../core/widgets/pickers.dart';
import '../../events/domain/event_models.dart';
import '../../groups/data/group_repository.dart';
import '../../groups/domain/group_models.dart';
import '../data/responsibility_repository.dart';

Future<void> showHandoverRequest(BuildContext context, {required Occurrence occ, required String role}) {
  return showModalBottomSheet(
    context: context,
    isScrollControlled: true,
    builder: (_) => _HandoverRequest(occ: occ, role: role),
  );
}

class _HandoverRequest extends ConsumerStatefulWidget {
  const _HandoverRequest({required this.occ, required this.role});
  final Occurrence occ;
  final String role;

  @override
  ConsumerState<_HandoverRequest> createState() => _HandoverRequestState();
}

class _HandoverRequestState extends ConsumerState<_HandoverRequest> {
  Membership? _to;
  final _reason = TextEditingController();
  bool _sending = false;

  @override
  void dispose() {
    _reason.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final members = ref.watch(groupMembersProvider(widget.occ.groupId)).asData?.value ?? const <Membership>[];
    final holder = widget.role == 'primary' ? widget.occ.primaryId : widget.occ.backupId;
    return Padding(
      padding: EdgeInsets.fromLTRB(20, 0, 20, MediaQuery.viewInsetsOf(context).bottom + 20),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text('Transfer responsibility', style: AppText.headlineMd),
          const SizedBox(height: 4),
          Text(
            '${widget.role == 'primary' ? 'Lead' : 'Backup'} role for "${widget.occ.title}". You stay responsible until your replacement explicitly accepts.',
            style: AppText.bodySm,
          ),
          const SizedBox(height: 16),
          InsetPanel(
            onTap: () async {
              final m = await pickMember(context, members: members, title: 'Choose a replacement', exclude: {?holder});
              if (m != null) setState(() => _to = m);
            },
            child: Row(
              children: [
                if (_to == null)
                  const Icon(Icons.person_search_outlined, color: AppColors.forest)
                else
                  MemberAvatar(name: _to!.displayName, photoUrl: _to!.photoUrl, size: 32),
                const SizedBox(width: 12),
                Expanded(child: Text(_to?.displayName ?? 'Choose a replacement', style: AppText.labelLg)),
                const Icon(Icons.expand_more),
              ],
            ),
          ),
          if (_to != null && _to!.userId == (widget.role == 'primary' ? widget.occ.backupId : widget.occ.primaryId))
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Text('${_to!.displayName} currently holds the other role; accepting moves them into this one.', style: AppText.bodySm),
            ),
          const SizedBox(height: 12),
          TextField(
            controller: _reason,
            maxLines: 2,
            maxLength: 300,
            decoration: const InputDecoration(labelText: 'Reason (shared with them)'),
          ),
          const SizedBox(height: 8),
          PrimaryButton(
            label: 'Send handover request',
            icon: Icons.swap_horiz,
            loading: _sending,
            onPressed: _to == null
                ? null
                : () async {
                    setState(() => _sending = true);
                    final id = await runAction(
                      context,
                      () => ref
                          .read(responsibilityRepositoryProvider)
                          .requestHandover(occurrenceId: widget.occ.id, role: widget.role, toUserId: _to!.userId, reason: _reason.text.trim()),
                      success: 'Request sent to ${_to!.displayName}.',
                    );
                    if (!context.mounted) return;
                    setState(() => _sending = false);
                    if (id != null) Navigator.pop(context);
                  },
          ),
        ],
      ),
    );
  }
}
