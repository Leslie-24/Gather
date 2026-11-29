import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../app/theme/app_colors.dart';
import '../../../app/theme/app_theme.dart';
import '../../../core/services/timezone_service.dart';
import '../../../core/utils/formatters.dart';
import '../../../core/utils/scheduling.dart';
import '../../../core/utils/validators.dart';
import '../../../core/widgets/avatars.dart';
import '../../../core/widgets/buttons.dart';
import '../../../core/widgets/cards.dart';
import '../../../core/widgets/feedback.dart';
import '../../../core/widgets/gather_header.dart';
import '../../../core/widgets/pickers.dart';
import '../../../core/widgets/states.dart';
import '../../authentication/data/auth_repository.dart';
import '../../groups/data/group_repository.dart';
import '../../groups/domain/group_models.dart';
import '../data/event_repository.dart';
import '../domain/event_models.dart';

class EventFormScreen extends ConsumerStatefulWidget {
  const EventFormScreen({super.key, this.groupId, this.initialDate, this.occurrenceId, this.seriesScope = false});

  final String? groupId;
  final DateTime? initialDate;

  /// When set, the form edits this occurrence (or its whole series when [seriesScope]).
  final String? occurrenceId;
  final bool seriesScope;

  bool get isEdit => occurrenceId != null;

  @override
  ConsumerState<EventFormScreen> createState() => _EventFormScreenState();
}

const _reminderOptions = [(15, '15 min'), (60, '1 hour'), (180, '3 hours'), (1440, '1 day'), (10080, '1 week')];

class _EventFormScreenState extends ConsumerState<EventFormScreen> {
  final _form = GlobalKey<FormState>();
  final _title = TextEditingController();
  final _desc = TextEditingController();
  final _location = TextEditingController();
  String? _groupId;
  late DateTime _start;
  late DateTime _end;
  RepeatFreq _freq = RepeatFreq.none;
  int _interval = 1;
  Set<int> _weekdays = {};
  String _endMode = 'never'; // never | until | count
  DateTime? _until;
  int _count = 10;
  String? _primaryId;
  String? _backupId;
  Set<int> _reminders = {60, 1440};
  bool _saving = false;
  bool _loaded = false;
  String? _eventId;

  @override
  void initState() {
    super.initState();
    _groupId = widget.groupId;
    final base = widget.initialDate ?? DateTime.now();
    final s = DateTime(base.year, base.month, base.day, DateTime.now().hour + 1);
    _start = s.isBefore(DateTime.now()) ? DateTime.now().add(const Duration(hours: 1)) : s;
    _start = DateTime(_start.year, _start.month, _start.day, _start.hour);
    _end = _start.add(const Duration(hours: 2));
    _primaryId = ref.read(currentUidProvider);
  }

  @override
  void dispose() {
    _title.dispose();
    _desc.dispose();
    _location.dispose();
    super.dispose();
  }

  void _loadFrom(Occurrence o, EventSeries? series) {
    if (_loaded) return;
    _loaded = true;
    _eventId = o.eventId;
    _groupId = o.groupId;
    _title.text = o.title;
    _desc.text = o.description;
    _location.text = o.location;
    _primaryId = o.primaryId;
    _backupId = o.backupId;
    _reminders = o.reminderMinutes.toSet();
    if (widget.seriesScope && series != null) {
      _start = series.start.toLocal();
      _end = series.end.toLocal();
      final r = series.recurrence;
      _freq = r.freq;
      _interval = r.interval;
      _weekdays = r.byWeekday.toSet();
      _endMode = r.count != null ? 'count' : (r.until != null ? 'until' : 'never');
      _until = r.until;
      _count = r.count ?? 10;
    } else {
      _start = o.start.toLocal();
      _end = o.end.toLocal();
    }
  }

  RepeatRule get _rule => RepeatRule(
    freq: _freq,
    interval: _interval,
    byWeekday: _freq == RepeatFreq.weekly ? (_weekdays.toList()..sort()) : const [],
    until: _endMode == 'until' ? _until : null,
    count: _endMode == 'count' ? _count : null,
  );

  Future<void> _save() async {
    if (!_form.currentState!.validate()) return;
    if (_groupId == null) {
      showSnack(context, 'Choose a group for this event.', error: true);
      return;
    }
    if (!_end.isAfter(_start)) {
      showSnack(context, 'The event must end after it starts.', error: true);
      return;
    }
    if (_primaryId != null && _primaryId == _backupId) {
      showSnack(context, 'Backup must be a different member.', error: true);
      return;
    }
    setState(() => _saving = true);
    final repo = ref.read(eventRepositoryProvider);
    final tz = await TimezoneService.localTimezone();
    final changes = <String, dynamic>{
      'title': _title.text.trim(),
      'description': _desc.text.trim(),
      'location': _location.text.trim(),
      'startAt': _start.millisecondsSinceEpoch,
      'endAt': _end.millisecondsSinceEpoch,
      'primaryId': _primaryId,
      'backupId': _backupId,
      'reminderMinutes': _reminders.toList()..sort(),
    };
    if (!mounted) return;
    final String? target = await runAction(context, () async {
      if (!widget.isEdit) {
        final r = await repo.createEvent(
          EventDraft(
            groupId: _groupId!,
            title: _title.text,
            description: _desc.text,
            location: _location.text,
            start: _start,
            end: _end,
            timezone: tz,
            recurrence: _rule,
            primaryId: _primaryId,
            backupId: _backupId,
            reminderMinutes: _reminders.toList()..sort(),
          ),
        );
        return r.occurrenceId;
      }
      if (widget.seriesScope) {
        await repo.updateSeries(_eventId!, {...changes, 'timezone': tz, 'recurrence': _rule.toJson()});
      } else {
        await repo.updateOccurrence(widget.occurrenceId!, changes);
      }
      return widget.occurrenceId!;
    }, success: widget.isEdit ? 'Event updated.' : 'Event scheduled.');
    if (!mounted) return;
    setState(() => _saving = false);
    if (target != null) {
      if (widget.isEdit) {
        context.pop();
      } else {
        context.pushReplacement('/occurrence/$target');
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    if (widget.isEdit) {
      final occ = ref.watch(occurrenceProvider(widget.occurrenceId!));
      final o = occ.asData?.value;
      final series = o == null ? null : ref.watch(seriesProvider(o.eventId));
      if (o == null || (widget.seriesScope && series?.asData?.value == null)) {
        return Scaffold(
          appBar: const DetailAppBar(title: 'Edit event'),
          body: occ.hasError ? ErrorView(error: occ.error!) : const LoadingView(),
        );
      }
      _loadFrom(o, series?.asData?.value);
    }
    final memberships = ref.watch(myMembershipsProvider).asData?.value ?? const <Membership>[];
    final members = _groupId == null ? const <Membership>[] : (ref.watch(groupMembersProvider(_groupId!)).asData?.value ?? const <Membership>[]);
    Membership? find(String? id) => id == null ? null : members.where((m) => m.userId == id).firstOrNull;
    final preview = previewOccurrences(_start, _end, _rule, limit: 6);
    final title = !widget.isEdit ? 'New event' : (widget.seriesScope ? 'Edit all future events' : 'Edit this event');

    return Scaffold(
      appBar: DetailAppBar(title: title),
      body: Form(
        key: _form,
        child: ListView(
          padding: const EdgeInsets.fromLTRB(AppSpacing.margin, 16, AppSpacing.margin, 40),
          children: [
            if (!widget.isEdit) ...[
              DropdownButtonFormField<String>(
                initialValue: memberships.any((m) => m.groupId == _groupId) ? _groupId : null,
                decoration: const InputDecoration(labelText: 'Group', prefixIcon: Icon(Icons.groups_outlined, size: 20)),
                items: [for (final m in memberships) DropdownMenuItem(value: m.groupId, child: Text(m.groupName))],
                validator: (v) => v == null ? 'Choose a group' : null,
                onChanged: (v) => setState(() {
                  _groupId = v;
                  if (_backupId != null) _backupId = null;
                }),
              ),
              const SizedBox(height: 14),
            ] else if (widget.seriesScope)
              Padding(
                padding: const EdgeInsets.only(bottom: 14),
                child: InsetPanel(
                  color: AppColors.amberBg,
                  child: Text(
                    'Changes apply to all future occurrences of this series. Occurrences you edited individually keep their changes.',
                    style: AppText.bodySm.copyWith(color: AppColors.amberText),
                  ),
                ),
              ),
            TextFormField(
              controller: _title,
              validator: Validators.required('Title', min: 2, max: 120),
              textCapitalization: TextCapitalization.sentences,
              decoration: const InputDecoration(labelText: 'Title'),
            ),
            const SizedBox(height: 14),
            TextFormField(
              controller: _desc,
              maxLines: 3,
              validator: Validators.optional(max: 2000),
              decoration: const InputDecoration(labelText: 'Description'),
            ),
            const SizedBox(height: 14),
            TextFormField(
              controller: _location,
              validator: Validators.optional(max: 200),
              decoration: const InputDecoration(labelText: 'Location', prefixIcon: Icon(Icons.place_outlined, size: 20)),
            ),
            const SizedBox(height: 20),
            Text('Date & time', style: AppText.headlineSm),
            const SizedBox(height: 10),
            DateTimeField(
              label: 'Starts',
              value: _start,
              onChanged: (v) => setState(() {
                final dur = _end.difference(_start);
                _start = v;
                _end = v.add(dur);
              }),
            ),
            const SizedBox(height: 10),
            DateTimeField(label: 'Ends', value: _end, icon: Icons.schedule_outlined, onChanged: (v) => setState(() => _end = v)),
            if (!_end.isAfter(_start))
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Text('End must be after start', style: AppText.bodySm.copyWith(color: AppColors.coral)),
              ),
            if (_end.day != _start.day && _end.isAfter(_start))
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Text('Crosses midnight · ${Fmt.duration(_end.difference(_start))}', style: AppText.bodySm),
              ),
            const SizedBox(height: 10),
            Text('Times are in your timezone (${TimezoneService.cachedOrUtc}).', style: AppText.bodySm),
            if (!widget.isEdit || widget.seriesScope) ...[
              const SizedBox(height: 20),
              Text('Repeat', style: AppText.headlineSm),
              const SizedBox(height: 10),
              Wrap(
                spacing: 8,
                children: [
                  for (final f in RepeatFreq.values)
                    ChoiceChip(
                      label: Text(switch (f) {
                        RepeatFreq.none => 'Never',
                        RepeatFreq.daily => 'Daily',
                        RepeatFreq.weekly => 'Weekly',
                        RepeatFreq.monthly => 'Monthly',
                      }, style: AppText.labelLg.copyWith(color: _freq == f ? AppColors.white : AppColors.charcoal)),
                      selected: _freq == f,
                      onSelected: (_) => setState(() => _freq = f),
                    ),
                ],
              ),
              if (_freq != RepeatFreq.none) ...[
                const SizedBox(height: 12),
                Row(
                  children: [
                    Text('Every', style: AppText.bodyLg),
                    const SizedBox(width: 12),
                    IconButton.outlined(onPressed: _interval > 1 ? () => setState(() => _interval--) : null, icon: const Icon(Icons.remove, size: 18)),
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 12),
                      child: Text('$_interval', style: AppText.headlineSm),
                    ),
                    IconButton.outlined(onPressed: _interval < 12 ? () => setState(() => _interval++) : null, icon: const Icon(Icons.add, size: 18)),
                    const SizedBox(width: 12),
                    Text(switch (_freq) {
                      RepeatFreq.daily => 'day(s)',
                      RepeatFreq.weekly => 'week(s)',
                      _ => 'month(s)',
                    }, style: AppText.bodyLg),
                  ],
                ),
                if (_freq == RepeatFreq.weekly) ...[
                  const SizedBox(height: 10),
                  Wrap(
                    spacing: 6,
                    children: [
                      for (var d = 1; d <= 7; d++)
                        FilterChip(
                          label: Text(
                            const ['M', 'T', 'W', 'T', 'F', 'S', 'S'][d - 1],
                            style: AppText.labelLg.copyWith(color: _weekdays.contains(d) ? AppColors.white : AppColors.charcoal),
                          ),
                          selected: _weekdays.contains(d),
                          onSelected: (v) => setState(() => v ? _weekdays.add(d) : _weekdays.remove(d)),
                        ),
                    ],
                  ),
                  if (_weekdays.isEmpty) Text('Repeats on ${Fmt.weekday(_start)}s', style: AppText.bodySm),
                ],
                const SizedBox(height: 12),
                SegmentedButton<String>(
                  segments: const [
                    ButtonSegment(value: 'never', label: Text('No end')),
                    ButtonSegment(value: 'until', label: Text('Until')),
                    ButtonSegment(value: 'count', label: Text('Times')),
                  ],
                  selected: {_endMode},
                  onSelectionChanged: (s) => setState(() {
                    _endMode = s.first;
                    _until ??= _start.add(const Duration(days: 60));
                  }),
                ),
                const SizedBox(height: 10),
                if (_endMode == 'until')
                  DateTimeField(
                    label: 'Repeat until',
                    value: _until,
                    dateOnly: true,
                    icon: Icons.event_busy_outlined,
                    onChanged: (v) => setState(() => _until = v),
                  ),
                if (_endMode == 'count')
                  Row(
                    children: [
                      Expanded(
                        child: Slider(
                          value: _count.toDouble(),
                          min: 2,
                          max: 52,
                          divisions: 50,
                          label: '$_count',
                          onChanged: (v) => setState(() => _count = v.round()),
                        ),
                      ),
                      Text('$_count times', style: AppText.labelLg),
                    ],
                  ),
                const SizedBox(height: 10),
                InsetPanel(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(_rule.describe(), style: AppText.labelLg),
                      const SizedBox(height: 6),
                      for (final p in preview) Text('• ${Fmt.day(p.start)} · ${Fmt.timeRange(p.start, p.end)}', style: AppText.bodySm),
                      if (preview.length >= 6) Text('…', style: AppText.bodySm),
                    ],
                  ),
                ),
              ],
            ],
            const SizedBox(height: 20),
            Text('Accountability', style: AppText.headlineSm),
            const SizedBox(height: 4),
            Text('Gather checks every group so nobody is assigned overlapping responsibilities.', style: AppText.bodySm),
            const SizedBox(height: 10),
            _PersonField(
              label: 'Primary responsible',
              member: find(_primaryId),
              enabled: _groupId != null,
              onTap: () async {
                final m = await pickMember(context, members: members, title: 'Primary responsible', exclude: {?_backupId}, allowNone: true);
                if (m != null) setState(() => _primaryId = m.userId.isEmpty ? null : m.userId);
              },
            ),
            const SizedBox(height: 10),
            _PersonField(
              label: 'Backup (optional)',
              member: find(_backupId),
              enabled: _groupId != null,
              onTap: () async {
                final m = await pickMember(context, members: members, title: 'Backup member', exclude: {?_primaryId}, allowNone: true);
                if (m != null) setState(() => _backupId = m.userId.isEmpty ? null : m.userId);
              },
            ),
            const SizedBox(height: 20),
            Text('Reminders', style: AppText.headlineSm),
            const SizedBox(height: 10),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final r in _reminderOptions)
                  FilterChip(
                    label: Text('${r.$2} before', style: AppText.labelMd.copyWith(color: _reminders.contains(r.$1) ? AppColors.white : AppColors.charcoal)),
                    selected: _reminders.contains(r.$1),
                    onSelected: (v) => setState(() {
                      if (v && _reminders.length >= 4) return;
                      v ? _reminders.add(r.$1) : _reminders.remove(r.$1);
                    }),
                  ),
              ],
            ),
            const SizedBox(height: 28),
            PrimaryButton(label: widget.isEdit ? 'Save changes' : 'Schedule event', loading: _saving, onPressed: _save),
          ],
        ),
      ),
    );
  }
}

class _PersonField extends StatelessWidget {
  const _PersonField({required this.label, required this.member, required this.onTap, required this.enabled});
  final String label;
  final Membership? member;
  final VoidCallback onTap;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      borderRadius: BorderRadius.circular(AppRadius.md),
      onTap: enabled ? onTap : null,
      child: InputDecorator(
        decoration: InputDecoration(labelText: label, enabled: enabled, suffixIcon: const Icon(Icons.expand_more)),
        child: member == null
            ? Text(enabled ? 'Nobody assigned' : 'Choose a group first', style: AppText.bodyLg.copyWith(color: AppColors.muted))
            : Row(
                children: [
                  MemberAvatar(name: member!.displayName, photoUrl: member!.photoUrl, size: 24),
                  const SizedBox(width: 8),
                  Text(member!.displayName, style: AppText.bodyLg),
                ],
              ),
      ),
    );
  }
}
