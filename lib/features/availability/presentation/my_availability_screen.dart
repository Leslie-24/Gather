import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../app/theme/app_colors.dart';
import '../../../app/theme/app_theme.dart';
import '../../../core/services/timezone_service.dart';
import '../../../core/widgets/buttons.dart';
import '../../../core/widgets/cards.dart';
import '../../../core/widgets/feedback.dart';
import '../../../core/widgets/gather_header.dart';
import '../../../core/widgets/states.dart';
import '../../authentication/data/auth_repository.dart';
import '../data/availability_repository.dart';
import '../domain/availability_models.dart';

const _days = ['Monday', 'Tuesday', 'Wednesday', 'Thursday', 'Friday', 'Saturday', 'Sunday'];

/// Recurring weekly availability used by the Availability Finder when a member
/// has not answered a specific poll.
class MyAvailabilityScreen extends ConsumerStatefulWidget {
  const MyAvailabilityScreen({super.key});

  @override
  ConsumerState<MyAvailabilityScreen> createState() => _MyAvailabilityScreenState();
}

class _MyAvailabilityScreenState extends ConsumerState<MyAvailabilityScreen> {
  Map<int, List<TimeWindow>>? _w;
  bool _saving = false;

  Future<void> _addWindow(int day) async {
    final s = await showTimePicker(context: context, initialTime: const TimeOfDay(hour: 9, minute: 0), helpText: 'Available from');
    if (s == null || !mounted) return;
    final e = await showTimePicker(
      context: context,
      initialTime: TimeOfDay(hour: (s.hour + 2).clamp(0, 23), minute: s.minute),
      helpText: 'Available until',
    );
    if (e == null) return;
    final sm = s.hour * 60 + s.minute, em = e.hour * 60 + e.minute;
    if (em <= sm) {
      if (mounted) showSnack(context, 'End time must be after start time.', error: true);
      return;
    }
    setState(() => _w![day] = [..._w![day]!, TimeWindow(TimeWindow.fmt(sm), TimeWindow.fmt(em))]..sort((a, b) => a.startMinutes.compareTo(b.startMinutes)));
  }

  @override
  Widget build(BuildContext context) {
    final current = ref.watch(myWeeklyAvailabilityProvider);
    return Scaffold(
      appBar: const DetailAppBar(title: 'Weekly availability'),
      body: AsyncView(
        value: current,
        data: (w) {
          _w ??= {
            for (var d = 1; d <= 7; d++) d: [...(w.windows[d] ?? const <TimeWindow>[])],
          };
          return ListView(
            padding: const EdgeInsets.all(AppSpacing.margin),
            children: [
              Text('When are you usually free?', style: AppText.headlineMd),
              const SizedBox(height: 4),
              Text(
                'Used to suggest meeting times when you have not answered a specific poll. Your existing Gather commitments are always taken into account. Timezone: ${TimezoneService.cachedOrUtc}',
                style: AppText.bodySm,
              ),
              const SizedBox(height: 16),
              for (var d = 1; d <= 7; d++)
                Padding(
                  padding: const EdgeInsets.only(bottom: 10),
                  child: GCard(
                    padding: const EdgeInsets.fromLTRB(14, 10, 6, 10),
                    child: Row(
                      children: [
                        SizedBox(width: 96, child: Text(_days[d - 1], style: AppText.labelLg)),
                        Expanded(
                          child: _w![d]!.isEmpty
                              ? Text('Unavailable', style: AppText.bodySm)
                              : Wrap(
                                  spacing: 6,
                                  runSpacing: 6,
                                  children: [
                                    for (final win in _w![d]!)
                                      InputChip(
                                        label: Text('${win.start}–${win.end}', style: AppText.labelMd),
                                        backgroundColor: AppColors.lightGreen,
                                        onDeleted: () => setState(() => _w![d]!.remove(win)),
                                      ),
                                  ],
                                ),
                        ),
                        IconButton(
                          tooltip: 'Add time window',
                          onPressed: () => _addWindow(d),
                          icon: const Icon(Icons.add_circle_outline, color: AppColors.forest),
                        ),
                      ],
                    ),
                  ),
                ),
              const SizedBox(height: 8),
              Row(
                children: [
                  Expanded(
                    child: SecondaryButton(
                      label: 'Weekdays 9–17',
                      dense: true,
                      onPressed: () => setState(() {
                        for (var d = 1; d <= 5; d++) {
                          _w![d] = [const TimeWindow('09:00', '17:00')];
                        }
                      }),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: SecondaryButton(label: 'Clear all', dense: true, onPressed: () => setState(() => _w!.updateAll((_, _) => []))),
                  ),
                ],
              ),
              const SizedBox(height: 20),
              PrimaryButton(
                label: 'Save availability',
                loading: _saving,
                onPressed: () async {
                  final uid = ref.read(currentUidProvider);
                  if (uid == null) return;
                  setState(() => _saving = true);
                  final tz = await TimezoneService.localTimezone();
                  if (!context.mounted) return;
                  await runAction(
                    context,
                    () => ref.read(availabilityRepositoryProvider).saveWeekly(uid, WeeklyAvailability(timezone: tz, windows: _w!)),
                    success: 'Availability saved. Open polls are recomputed.',
                  );
                  if (mounted) setState(() => _saving = false);
                },
              ),
            ],
          );
        },
      ),
    );
  }
}
