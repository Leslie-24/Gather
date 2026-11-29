import 'package:flutter/material.dart';

import '../../app/theme/app_colors.dart';
import '../../app/theme/app_theme.dart';
import '../../features/groups/domain/group_models.dart';
import '../utils/formatters.dart';
import 'avatars.dart';

Future<DateTime?> pickDateTime(BuildContext context, DateTime initial, {DateTime? first}) async {
  final d = await showDatePicker(
    context: context,
    initialDate: initial,
    firstDate: first ?? DateTime.now().subtract(const Duration(days: 1)),
    lastDate: DateTime.now().add(const Duration(days: 730)),
  );
  if (d == null || !context.mounted) return null;
  final t = await showTimePicker(context: context, initialTime: TimeOfDay.fromDateTime(initial));
  if (t == null) return null;
  return DateTime(d.year, d.month, d.day, t.hour, t.minute);
}

/// A tappable field showing a date-time.
class DateTimeField extends StatelessWidget {
  const DateTimeField({
    super.key,
    required this.label,
    required this.value,
    required this.onChanged,
    this.first,
    this.icon = Icons.schedule,
    this.dateOnly = false,
  });
  final String label;
  final DateTime? value;
  final ValueChanged<DateTime> onChanged;
  final DateTime? first;
  final IconData icon;
  final bool dateOnly;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      borderRadius: BorderRadius.circular(AppRadius.md),
      onTap: () async {
        final init = value ?? DateTime.now().add(const Duration(hours: 1));
        if (dateOnly) {
          final d = await showDatePicker(
            context: context,
            initialDate: init,
            firstDate: first ?? DateTime.now().subtract(const Duration(days: 1)),
            lastDate: DateTime.now().add(const Duration(days: 730)),
          );
          if (d != null) onChanged(DateTime(d.year, d.month, d.day, 23, 59));
          return;
        }
        final r = await pickDateTime(context, init, first: first);
        if (r != null) onChanged(r);
      },
      child: InputDecorator(
        decoration: InputDecoration(labelText: label, prefixIcon: Icon(icon, size: 20)),
        child: Text(
          value == null ? 'Not set' : (dateOnly ? Fmt.day(value!) : Fmt.dateTime(value!)),
          style: AppText.bodyLg.copyWith(color: value == null ? AppColors.muted : AppColors.charcoal),
        ),
      ),
    );
  }
}

/// Bottom-sheet member picker. Returns the chosen membership, or null.
/// [allowNone] adds a "Nobody" option that returns a sentinel with empty userId.
Future<Membership?> pickMember(
  BuildContext context, {
  required List<Membership> members,
  String title = 'Choose a member',
  Set<String> exclude = const {},
  bool allowNone = false,
}) {
  return showModalBottomSheet<Membership>(
    context: context,
    isScrollControlled: true,
    builder: (ctx) => DraggableScrollableSheet(
      expand: false,
      initialChildSize: 0.6,
      maxChildSize: 0.9,
      builder: (ctx, scroll) => Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
            child: Align(
              alignment: Alignment.centerLeft,
              child: Text(title, style: AppText.headlineSm),
            ),
          ),
          Expanded(
            child: ListView(
              controller: scroll,
              children: [
                if (allowNone)
                  ListTile(
                    leading: const CircleAvatar(
                      backgroundColor: AppColors.surfaceLow,
                      child: Icon(Icons.person_off_outlined, color: AppColors.muted),
                    ),
                    title: const Text('Nobody'),
                    onTap: () => Navigator.pop(
                      ctx,
                      const Membership(groupId: '', userId: '', role: MemberRole.member, displayName: '', groupName: '', groupType: GroupType.other),
                    ),
                  ),
                for (final m in members.where((m) => !exclude.contains(m.userId)))
                  ListTile(
                    leading: MemberAvatar(name: m.displayName, photoUrl: m.photoUrl),
                    title: Text(m.displayName, style: AppText.labelLg),
                    subtitle: Text(m.role.label, style: AppText.bodySm),
                    onTap: () => Navigator.pop(ctx, m),
                  ),
              ],
            ),
          ),
        ],
      ),
    ),
  );
}
