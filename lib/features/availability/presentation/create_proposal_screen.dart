import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../app/theme/app_colors.dart';
import '../../../app/theme/app_theme.dart';
import '../../../core/utils/formatters.dart';
import '../../../core/utils/validators.dart';
import '../../../core/widgets/buttons.dart';
import '../../../core/widgets/cards.dart';
import '../../../core/widgets/feedback.dart';
import '../../../core/widgets/gather_header.dart';
import '../../../core/widgets/pickers.dart';
import '../data/availability_repository.dart';

class CreateProposalScreen extends ConsumerStatefulWidget {
  const CreateProposalScreen({super.key, required this.groupId});
  final String groupId;

  @override
  ConsumerState<CreateProposalScreen> createState() => _CreateProposalScreenState();
}

class _CreateProposalScreenState extends ConsumerState<CreateProposalScreen> {
  final _form = GlobalKey<FormState>();
  final _title = TextEditingController();
  final _desc = TextEditingController();
  int _duration = 60;
  late DateTime _rangeStart = dateOnly(DateTime.now()).add(const Duration(days: 1));
  late DateTime _rangeEnd = _rangeStart.add(const Duration(days: 7));
  final List<DateTime> _slots = [];
  DateTime? _deadline;
  bool _saving = false;

  @override
  void dispose() {
    _title.dispose();
    _desc.dispose();
    super.dispose();
  }

  Future<void> _addSlot() async {
    final init = _slots.isEmpty ? DateTime(_rangeStart.year, _rangeStart.month, _rangeStart.day, 18) : _slots.last.add(const Duration(days: 1));
    final d = await pickDateTime(context, init);
    if (d == null) return;
    if (_slots.any((s) => s == d)) return;
    setState(
      () => _slots
        ..add(d)
        ..sort(),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: const DetailAppBar(title: 'Find a time'),
      body: Form(
        key: _form,
        child: ListView(
          padding: const EdgeInsets.all(AppSpacing.margin),
          children: [
            TextFormField(
              controller: _title,
              validator: Validators.required('Title', min: 2, max: 120),
              decoration: const InputDecoration(labelText: 'What are you planning?', hintText: 'e.g. Q4 budget review'),
            ),
            const SizedBox(height: 12),
            TextFormField(
              controller: _desc,
              maxLines: 2,
              validator: Validators.optional(max: 1000),
              decoration: const InputDecoration(labelText: 'Details (optional)'),
            ),
            const SizedBox(height: 18),
            Text('Duration', style: AppText.headlineSm),
            Wrap(
              spacing: 8,
              children: [
                for (final m in const [30, 60, 90, 120, 180])
                  ChoiceChip(
                    label: Text(
                      Fmt.duration(Duration(minutes: m)),
                      style: AppText.labelLg.copyWith(color: _duration == m ? AppColors.white : AppColors.charcoal),
                    ),
                    selected: _duration == m,
                    onSelected: (_) => setState(() => _duration = m),
                  ),
              ],
            ),
            const SizedBox(height: 18),
            Text('Search window for suggestions', style: AppText.headlineSm),
            const SizedBox(height: 4),
            Text('Gather scans this range for windows where most members are free (max 31 days).', style: AppText.bodySm),
            const SizedBox(height: 10),
            Row(
              children: [
                Expanded(
                  child: DateTimeField(
                    label: 'From',
                    value: _rangeStart,
                    dateOnly: true,
                    icon: Icons.date_range,
                    onChanged: (v) => setState(() => _rangeStart = dateOnly(v)),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: DateTimeField(
                    label: 'To',
                    value: _rangeEnd,
                    dateOnly: true,
                    icon: Icons.date_range,
                    onChanged: (v) => setState(() => _rangeEnd = dateOnly(v).add(const Duration(days: 1))),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 18),
            Row(
              children: [
                Expanded(child: Text('Proposed times (${_slots.length}/20)', style: AppText.headlineSm)),
                TextButton.icon(onPressed: _slots.length >= 20 ? null : _addSlot, icon: const Icon(Icons.add), label: const Text('Add')),
              ],
            ),
            if (_slots.isEmpty) Text('Optional — add a few concrete options for members to vote on.', style: AppText.bodySm),
            for (final s in _slots)
              Padding(
                padding: const EdgeInsets.only(bottom: 6),
                child: InsetPanel(
                  child: Row(
                    children: [
                      const Icon(Icons.schedule, size: 18),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text('${Fmt.day(s)} · ${Fmt.timeRange(s, s.add(Duration(minutes: _duration)))}', style: AppText.labelLg),
                      ),
                      IconButton(tooltip: 'Remove', onPressed: () => setState(() => _slots.remove(s)), icon: const Icon(Icons.close, size: 18)),
                    ],
                  ),
                ),
              ),
            const SizedBox(height: 12),
            DateTimeField(label: 'Respond by (optional)', value: _deadline, icon: Icons.timer_outlined, onChanged: (v) => setState(() => _deadline = v)),
            const SizedBox(height: 24),
            PrimaryButton(
              label: 'Send to group',
              icon: Icons.send_outlined,
              loading: _saving,
              onPressed: () async {
                if (!_form.currentState!.validate()) return;
                if (!_rangeEnd.isAfter(_rangeStart)) {
                  showSnack(context, 'The search window must end after it starts.', error: true);
                  return;
                }
                setState(() => _saving = true);
                final id = await runAction(
                  context,
                  () => ref
                      .read(availabilityRepositoryProvider)
                      .createProposal(
                        groupId: widget.groupId,
                        title: _title.text.trim(),
                        description: _desc.text.trim(),
                        durationMinutes: _duration,
                        rangeStart: _rangeStart,
                        rangeEnd: _rangeEnd,
                        slotStarts: _slots,
                        deadline: _deadline,
                      ),
                  success: 'Availability request sent.',
                );
                if (!context.mounted) return;
                setState(() => _saving = false);
                if (id != null) context.pushReplacement('/availability/$id');
              },
            ),
          ],
        ),
      ),
    );
  }
}
