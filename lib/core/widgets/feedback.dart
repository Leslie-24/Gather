import 'package:flutter/material.dart';

import '../../app/theme/app_colors.dart';
import '../../app/theme/app_theme.dart';
import '../errors/app_exception.dart';
import '../utils/formatters.dart';

void showSnack(BuildContext context, String message, {bool error = false}) {
  final m = ScaffoldMessenger.maybeOf(context);
  if (m == null) return;
  m.hideCurrentSnackBar();
  m.showSnackBar(SnackBar(content: Text(message), backgroundColor: error ? AppColors.coral : AppColors.charcoal));
}

/// Runs [action], shows success / error feedback, and surfaces scheduling
/// conflicts in a dedicated dialog naming the clashing event and group.
Future<T?> runAction<T>(BuildContext context, Future<T> Function() action, {String? success}) async {
  try {
    final r = await action();
    if (success != null && context.mounted) showSnack(context, success);
    return r;
  } catch (e) {
    final ex = AppException.from(e);
    if (!context.mounted) return null;
    if (ex.isConflict) {
      await showConflictDialog(context, ex);
    } else {
      showSnack(context, ex.message, error: true);
    }
    return null;
  }
}

Future<void> showConflictDialog(BuildContext context, AppException ex) {
  return showDialog<void>(
    context: context,
    builder: (ctx) => AlertDialog(
      icon: Container(
        width: 48,
        height: 48,
        decoration: const BoxDecoration(color: AppColors.peach, shape: BoxShape.circle),
        child: const Icon(Icons.warning_amber_rounded, color: AppColors.peachDeep),
      ),
      title: const Text('Scheduling conflict'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(ex.message, style: AppText.bodyMd),
          const SizedBox(height: 12),
          for (final c in ex.conflicts.take(3))
            Container(
              margin: const EdgeInsets.only(bottom: 8),
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(color: AppColors.amberBg, borderRadius: BorderRadius.circular(AppRadius.md)),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(c.title, style: AppText.labelLg),
                  Text('${c.groupName} · ${Fmt.day(c.start)} ${Fmt.timeRange(c.start, c.end)}', style: AppText.bodySm.copyWith(color: AppColors.amberText)),
                ],
              ),
            ),
          Text('A member cannot hold overlapping responsibilities across groups. Choose a different time or person.', style: AppText.bodySm),
        ],
      ),
      actions: [FilledButton(onPressed: () => Navigator.pop(ctx), child: const Text('Got it'))],
    ),
  );
}

Future<bool> confirmDialog(BuildContext context, {required String title, required String message, String confirm = 'Confirm', bool destructive = false}) async {
  final r = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text(title),
      content: Text(message),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
        FilledButton(
          style: destructive ? FilledButton.styleFrom(backgroundColor: AppColors.coral) : null,
          onPressed: () => Navigator.pop(ctx, true),
          child: Text(confirm),
        ),
      ],
    ),
  );
  return r ?? false;
}

Future<String?> promptText(
  BuildContext context, {
  required String title,
  String? hint,
  String confirm = 'Submit',
  String initial = '',
  bool required = false,
  int maxLines = 3,
  bool obscure = false,
}) {
  final ctrl = TextEditingController(text: initial);
  return showDialog<String>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setState) => AlertDialog(
        title: Text(title),
        content: TextField(
          controller: ctrl,
          autofocus: true,
          obscureText: obscure,
          maxLines: obscure ? 1 : maxLines,
          minLines: 1,
          decoration: InputDecoration(hintText: hint),
          onChanged: (_) => setState(() {}),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
          FilledButton(onPressed: required && ctrl.text.trim().isEmpty ? null : () => Navigator.pop(ctx, ctrl.text.trim()), child: Text(confirm)),
        ],
      ),
    ),
  );
}
