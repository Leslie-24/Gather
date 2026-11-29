import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../app/theme/app_colors.dart';
import '../../../app/theme/app_theme.dart';
import '../../../core/utils/formatters.dart';
import '../../../core/utils/scheduling.dart';
import '../../../core/widgets/cards.dart';
import '../../../core/widgets/gather_header.dart';
import '../../../core/widgets/states.dart';
import '../../../core/widgets/status_chip.dart';
import '../../agenda/data/agenda_providers.dart';
import '../../agenda/domain/agenda.dart';
import '../../events/data/event_repository.dart';
import '../../events/domain/event_models.dart';
import '../../events/presentation/widgets/occurrence_card.dart';
import '../../groups/data/group_repository.dart';

enum CalendarView { month, week, day }

class CalendarScreen extends ConsumerStatefulWidget {
  const CalendarScreen({super.key});

  @override
  ConsumerState<CalendarScreen> createState() => _CalendarScreenState();
}

class _CalendarScreenState extends ConsumerState<CalendarScreen> {
  CalendarView _view = CalendarView.month;
  DateTime _selected = dateOnly(DateTime.now());
  String? _groupFilter;
  final Set<String> _dismissedWarnings = {};

  ({DateTime from, DateTime to}) get _range {
    switch (_view) {
      case CalendarView.month:
        final first = DateTime(_selected.year, _selected.month, 1);
        final gridStart = startOfWeek(first);
        return (from: gridStart, to: gridStart.add(const Duration(days: 42)));
      case CalendarView.week:
        final s = startOfWeek(_selected);
        return (from: s, to: s.add(const Duration(days: 7)));
      case CalendarView.day:
        // include the previous day so events crossing midnight show up
        return (from: _selected.subtract(const Duration(days: 1)), to: _selected.add(const Duration(days: 1)));
    }
  }

  void _shift(int dir) {
    setState(() {
      _selected = switch (_view) {
        CalendarView.month => DateTime(_selected.year, _selected.month + dir, 1),
        CalendarView.week => _selected.add(Duration(days: 7 * dir)),
        CalendarView.day => _selected.add(Duration(days: dir)),
      };
    });
  }

  @override
  Widget build(BuildContext context) {
    final memberships = ref.watch(myMembershipsProvider).asData?.value ?? const [];
    final occAsync = ref.watch(occurrencesInRangeProvider(_range));
    final all = occAsync.asData?.value ?? const <Occurrence>[];
    final occ = _groupFilter == null ? all : all.where((o) => o.groupId == _groupFilter).toList();
    final dayItems = occ.where((o) => o.span.touchesDay(_selected)).toList();

    final title = switch (_view) {
      CalendarView.month => Fmt.month(_selected),
      CalendarView.week => 'Week of ${Fmt.day(startOfWeek(_selected))}',
      CalendarView.day => Fmt.dayLong(_selected),
    };

    final overlaps = agendaOverlaps(ref.watch(agendaProvider).asData?.value ?? const [])
        .where((p) => !_dismissedWarnings.contains('${p.$1.occurrenceId}|${p.$2.occurrenceId}'))
        .toList();

    return Scaffold(
      appBar: const GatherHeader(section: 'Calendar'),
      floatingActionButton: FloatingActionButton.extended(
        heroTag: 'cal-fab',
        backgroundColor: AppColors.forestDeep,
        foregroundColor: AppColors.white,
        onPressed: () => context.push('/events/new?date=${_selected.toIso8601String()}${_groupFilter != null ? '&groupId=$_groupFilter' : ''}'),
        icon: const Icon(Icons.add),
        label: const Text('New Event'),
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(AppSpacing.margin, 16, AppSpacing.margin, 120),
        children: [
          Row(
            children: [
              Expanded(
                child: Text(title, style: AppText.headlineLg, overflow: TextOverflow.ellipsis),
              ),
              IconButton(tooltip: 'Previous', onPressed: () => _shift(-1), icon: const Icon(Icons.chevron_left)),
              IconButton(tooltip: 'Next', onPressed: () => _shift(1), icon: const Icon(Icons.chevron_right)),
            ],
          ),
          const SizedBox(height: 4),
          Row(
            children: [
              _ViewSwitch(view: _view, onChanged: (v) => setState(() => _view = v)),
              const Spacer(),
              TextButton(onPressed: () => setState(() => _selected = dateOnly(DateTime.now())), child: const Text('Today')),
            ],
          ),
          const SizedBox(height: 12),
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: [
                DotChip(
                  label: 'All Groups (${memberships.length})',
                  color: AppColors.forest,
                  leading: Icons.layers_outlined,
                  selected: _groupFilter == null,
                  onTap: () => setState(() => _groupFilter = null),
                ),
                for (final m in memberships) ...[
                  const SizedBox(width: 8),
                  DotChip(
                    label: m.groupName,
                    color: AppColors.railFor(m.groupId),
                    selected: _groupFilter == m.groupId,
                    onTap: () => setState(() => _groupFilter = m.groupId),
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(height: 16),
          if (occAsync.hasError) ErrorView(error: occAsync.error!, onRetry: () => ref.invalidate(occurrencesInRangeProvider(_range))),
          switch (_view) {
            CalendarView.month => _MonthGrid(month: _selected, selected: _selected, occurrences: occ, onSelect: (d) => setState(() => _selected = d)),
            CalendarView.week => _WeekStrip(selected: _selected, occurrences: occ, onSelect: (d) => setState(() => _selected = d)),
            CalendarView.day => _DayTimeline(day: _selected, occurrences: dayItems),
          },
          for (final p in overlaps.take(2)) ...[
            const SizedBox(height: 16),
            _WarningCard(a: p.$1, b: p.$2, onDismiss: () => setState(() => _dismissedWarnings.add('${p.$1.occurrenceId}|${p.$2.occurrenceId}'))),
          ],
          const SizedBox(height: 20),
          if (_view != CalendarView.day) ...[
            Row(
              children: [
                Expanded(child: Text(Fmt.dayLong(_selected), style: AppText.headlineMd)),
                if (isSameDay(_selected, DateTime.now())) const StatusPill('Today', tone: PillTone.confirmed),
                const SizedBox(width: 8),
                Text('${dayItems.length} Event${dayItems.length == 1 ? '' : 's'}', style: AppText.labelMd),
              ],
            ),
            const SizedBox(height: 12),
            if (occAsync.isLoading && !occAsync.hasValue)
              const LoadingView()
            else if (dayItems.isEmpty)
              GCard(
                child: EmptyState(
                  icon: Icons.event_available_outlined,
                  title: 'Nothing scheduled',
                  message: 'Tap "New Event" to plan something for ${Fmt.day(_selected)}.',
                  compact: true,
                ),
              )
            else
              for (final o in dayItems)
                Padding(
                  padding: const EdgeInsets.only(bottom: 12),
                  child: OccurrenceCard(occ: o),
                ),
          ],
        ],
      ),
    );
  }
}

class _ViewSwitch extends StatelessWidget {
  const _ViewSwitch({required this.view, required this.onChanged});
  final CalendarView view;
  final ValueChanged<CalendarView> onChanged;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(color: AppColors.lightGreen, borderRadius: BorderRadius.circular(999)),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (final v in CalendarView.values)
            GestureDetector(
              onTap: () => onChanged(v),
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 180),
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                decoration: BoxDecoration(
                  color: v == view ? AppColors.white : Colors.transparent,
                  borderRadius: BorderRadius.circular(999),
                  boxShadow: v == view ? AppShadows.card : null,
                ),
                child: Text(switch (v) {
                  CalendarView.month => 'Month',
                  CalendarView.week => 'Week',
                  CalendarView.day => 'Day',
                }, style: AppText.labelLg.copyWith(color: v == view ? AppColors.charcoal : AppColors.onSurfaceVariant)),
              ),
            ),
        ],
      ),
    );
  }
}

List<Color> _dotsFor(DateTime day, List<Occurrence> occ) {
  final colors = <Color>[];
  for (final o in occ) {
    if (o.status == EventStatus.cancelled || !o.span.touchesDay(day)) continue;
    final c = AppColors.railFor(o.groupId);
    if (!colors.contains(c)) colors.add(c);
    if (colors.length == 3) break;
  }
  return colors;
}

class _MonthGrid extends StatelessWidget {
  const _MonthGrid({required this.month, required this.selected, required this.occurrences, required this.onSelect});
  final DateTime month;
  final DateTime selected;
  final List<Occurrence> occurrences;
  final ValueChanged<DateTime> onSelect;

  @override
  Widget build(BuildContext context) {
    final first = DateTime(month.year, month.month, 1);
    final start = startOfWeek(first);
    final today = dateOnly(DateTime.now());
    final hasRisk = <DateTime>{
      for (final o in occurrences)
        if (o.isUpcoming && o.responsibilityStatus.needsAttention) dateOnly(o.start.toLocal()),
    };
    return GCard(
      padding: const EdgeInsets.fromLTRB(8, 14, 8, 8),
      child: Column(
        children: [
          Row(
            children: [
              for (final d in const ['S', 'M', 'T', 'W', 'T', 'F', 'S'])
                Expanded(
                  child: Center(
                    child: Text(d, style: AppText.labelMd.copyWith(color: AppColors.onSurfaceVariant)),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 8),
          for (var w = 0; w < 6; w++)
            Row(
              children: [
                for (var i = 0; i < 7; i++)
                  Expanded(
                    child: Builder(
                      builder: (_) {
                        final day = DateTime(start.year, start.month, start.day + w * 7 + i);
                        final inMonth = day.month == month.month;
                        final isSel = isSameDay(day, selected);
                        final isToday = day == today;
                        final dots = _dotsFor(day, occurrences);
                        final risk = hasRisk.contains(day);
                        return InkWell(
                          customBorder: const CircleBorder(),
                          onTap: () => onSelect(day),
                          child: SizedBox(
                            height: 52,
                            child: Column(
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                Container(
                                  width: 36,
                                  height: 36,
                                  alignment: Alignment.center,
                                  decoration: BoxDecoration(
                                    color: isSel ? AppColors.forest : (risk ? AppColors.coralBg : (isToday ? AppColors.lightGreen : null)),
                                    borderRadius: BorderRadius.circular(isSel ? 18 : 10),
                                  ),
                                  child: Text(
                                    '${day.day}',
                                    style: AppText.bodyLg.copyWith(
                                      color: isSel
                                          ? AppColors.white
                                          : (!inMonth ? AppColors.muted.withValues(alpha: 0.6) : (risk ? AppColors.coral : AppColors.charcoal)),
                                      fontWeight: isSel || isToday ? FontWeight.w700 : FontWeight.w400,
                                    ),
                                  ),
                                ),
                                const SizedBox(height: 3),
                                Row(
                                  mainAxisAlignment: MainAxisAlignment.center,
                                  children: [
                                    for (final c in dots)
                                      Container(
                                        width: 5,
                                        height: 5,
                                        margin: const EdgeInsets.symmetric(horizontal: 1),
                                        decoration: BoxDecoration(color: c, shape: BoxShape.circle),
                                      ),
                                  ],
                                ),
                              ],
                            ),
                          ),
                        );
                      },
                    ),
                  ),
              ],
            ),
        ],
      ),
    );
  }
}

class _WeekStrip extends StatelessWidget {
  const _WeekStrip({required this.selected, required this.occurrences, required this.onSelect});
  final DateTime selected;
  final List<Occurrence> occurrences;
  final ValueChanged<DateTime> onSelect;

  @override
  Widget build(BuildContext context) {
    final s = startOfWeek(selected);
    return GCard(
      padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 6),
      child: Row(
        children: [
          for (var i = 0; i < 7; i++)
            Expanded(
              child: Builder(
                builder: (_) {
                  final day = s.add(Duration(days: i));
                  final sel = isSameDay(day, selected);
                  final count = occurrences.where((o) => o.span.touchesDay(day) && o.status != EventStatus.cancelled).length;
                  return InkWell(
                    borderRadius: BorderRadius.circular(14),
                    onTap: () => onSelect(day),
                    child: AnimatedContainer(
                      duration: const Duration(milliseconds: 180),
                      padding: const EdgeInsets.symmetric(vertical: 10),
                      decoration: BoxDecoration(color: sel ? AppColors.forest : Colors.transparent, borderRadius: BorderRadius.circular(14)),
                      child: Column(
                        children: [
                          Text(Fmt.weekday(day).substring(0, 3), style: AppText.labelSm.copyWith(color: sel ? AppColors.lightGreen : AppColors.muted)),
                          const SizedBox(height: 4),
                          Text('${day.day}', style: AppText.headlineSm.copyWith(color: sel ? AppColors.white : AppColors.charcoal)),
                          const SizedBox(height: 4),
                          Text(count == 0 ? '·' : '$count', style: AppText.labelMd.copyWith(color: sel ? AppColors.white : AppColors.forest)),
                        ],
                      ),
                    ),
                  );
                },
              ),
            ),
        ],
      ),
    );
  }
}

class _DayTimeline extends StatelessWidget {
  const _DayTimeline({required this.day, required this.occurrences});
  final DateTime day;
  final List<Occurrence> occurrences;

  static const _hourH = 56.0;

  @override
  Widget build(BuildContext context) {
    final dayStart = DateTime(day.year, day.month, day.day);
    final dayEnd = dayStart.add(const Duration(days: 1));
    // Simple lane assignment for overlapping blocks.
    final sorted = [...occurrences]..sort((a, b) => a.start.compareTo(b.start));
    final lanes = <List<Occurrence>>[];
    final laneOf = <String, int>{};
    for (final o in sorted) {
      var placed = false;
      for (var i = 0; i < lanes.length; i++) {
        if (!lanes[i].last.span.overlaps(o.span)) {
          lanes[i].add(o);
          laneOf[o.id] = i;
          placed = true;
          break;
        }
      }
      if (!placed) {
        lanes.add([o]);
        laneOf[o.id] = lanes.length - 1;
      }
    }
    final laneCount = lanes.isEmpty ? 1 : lanes.length;
    return GCard(
      padding: const EdgeInsets.fromLTRB(8, 8, 8, 8),
      child: SizedBox(
        height: _hourH * 24,
        child: LayoutBuilder(
          builder: (context, c) {
            final gridLeft = 48.0;
            final width = c.maxWidth - gridLeft;
            return Stack(
              children: [
                for (var h = 0; h < 24; h++)
                  Positioned(
                    top: h * _hourH,
                    left: 0,
                    right: 0,
                    child: Row(
                      children: [
                        SizedBox(
                          width: gridLeft,
                          child: Text('${h.toString().padLeft(2, '0')}:00', style: AppText.labelSm),
                        ),
                        const Expanded(child: Divider()),
                      ],
                    ),
                  ),
                if (isSameDay(day, DateTime.now()))
                  Positioned(
                    top: (DateTime.now().difference(dayStart).inMinutes / 60) * _hourH,
                    left: gridLeft,
                    right: 0,
                    child: Container(height: 2, color: AppColors.coral),
                  ),
                for (final o in sorted)
                  Builder(
                    builder: (_) {
                      final s = o.start.isBefore(dayStart) ? dayStart : o.start.toLocal();
                      final e = o.end.isAfter(dayEnd) ? dayEnd : o.end.toLocal();
                      final top = s.difference(dayStart).inMinutes / 60 * _hourH;
                      final h = (e.difference(s).inMinutes / 60 * _hourH).clamp(28.0, _hourH * 24);
                      final lane = laneOf[o.id]!;
                      final w = width / laneCount;
                      return Positioned(
                        top: top,
                        left: gridLeft + lane * w + 2,
                        width: w - 4,
                        height: h,
                        child: Material(
                          color: AppColors.railFor(o.groupId).withValues(alpha: 0.16),
                          borderRadius: BorderRadius.circular(10),
                          child: InkWell(
                            borderRadius: BorderRadius.circular(10),
                            onTap: () => context.push('/occurrence/${o.id}'),
                            child: Container(
                              decoration: BoxDecoration(
                                border: Border(left: BorderSide(color: AppColors.railFor(o.groupId), width: 3)),
                              ),
                              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(o.title, style: AppText.labelLg, maxLines: 1, overflow: TextOverflow.ellipsis),
                                  if (h > 40)
                                    Text(
                                      '${Fmt.timeRange(o.start, o.end)} · ${o.groupName}',
                                      style: AppText.labelSm,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                ],
                              ),
                            ),
                          ),
                        ),
                      );
                    },
                  ),
                if (occurrences.isEmpty)
                  Positioned.fill(
                    left: gridLeft,
                    child: Center(
                      child: Text('No events on this day', style: AppText.bodyMd.copyWith(color: AppColors.muted)),
                    ),
                  ),
              ],
            );
          },
        ),
      ),
    );
  }
}

class _WarningCard extends StatelessWidget {
  const _WarningCard({required this.a, required this.b, required this.onDismiss});
  final AgendaItem a;
  final AgendaItem b;
  final VoidCallback onDismiss;

  @override
  Widget build(BuildContext context) {
    final span = TimeSpan(a.start, a.end ?? a.start);
    return GCard(
      color: const Color(0xFFFBF1E6),
      borderColor: const Color(0x33D97706),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 40,
            height: 40,
            decoration: const BoxDecoration(color: Color(0xFFFFB77D), shape: BoxShape.circle),
            child: const Icon(Icons.warning_amber_rounded, color: AppColors.peachDeep),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text('Scheduling Warning', style: AppText.headlineSm.copyWith(color: AppColors.peachDeep)),
                    ),
                    Text(Fmt.day(span.start), style: AppText.labelMd),
                  ],
                ),
                const SizedBox(height: 4),
                Text.rich(
                  TextSpan(
                    style: AppText.bodyMd.copyWith(color: AppColors.peachDeep),
                    children: [
                      const TextSpan(text: 'You are committed to '),
                      TextSpan(
                        text: '${a.title} (${a.groupName}, ${Fmt.time(a.start)})',
                        style: AppText.labelLg.copyWith(color: AppColors.peachDeep),
                      ),
                      const TextSpan(text: ' and '),
                      TextSpan(
                        text: '${b.title} (${b.groupName}, ${Fmt.time(b.start)})',
                        style: AppText.labelLg.copyWith(color: AppColors.peachDeep),
                      ),
                      const TextSpan(text: ' at overlapping times.'),
                    ],
                  ),
                ),
                const SizedBox(height: 10),
                Row(
                  children: [
                    FilledButton(
                      style: FilledButton.styleFrom(backgroundColor: AppColors.peachDeep, minimumSize: const Size(40, 36)),
                      onPressed: () => context.push('/occurrence/${b.kind == AgendaKind.attending ? b.occurrenceId : a.occurrenceId}'),
                      child: const Text('Resolve Conflict'),
                    ),
                    TextButton(onPressed: onDismiss, child: const Text('Dismiss')),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
