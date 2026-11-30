import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:image_picker/image_picker.dart';

import '../../../app/theme/app_colors.dart';
import '../../../app/theme/app_theme.dart';
import '../../../core/widgets/avatars.dart';
import '../../../core/widgets/cards.dart';
import '../../../core/widgets/feedback.dart';
import '../../../core/widgets/gather_header.dart';
import '../../../core/widgets/states.dart';
import '../../../core/widgets/status_chip.dart';
import '../../agenda/data/agenda_providers.dart';
import '../../agenda/domain/agenda.dart';
import '../../authentication/data/auth_repository.dart';
import '../../groups/data/group_repository.dart';

class ProfileScreen extends ConsumerWidget {
  const ProfileScreen({super.key});

  Future<void> _changePhoto(BuildContext context, WidgetRef ref, String uid) async {
    final src = await showModalBottomSheet<ImageSource>(
      context: context,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: const Icon(Icons.photo_library_outlined),
              title: const Text('Choose from gallery'),
              onTap: () => Navigator.pop(ctx, ImageSource.gallery),
            ),
            ListTile(leading: const Icon(Icons.photo_camera_outlined), title: const Text('Take a photo'), onTap: () => Navigator.pop(ctx, ImageSource.camera)),
          ],
        ),
      ),
    );
    if (src == null) return;
    final x = await ImagePicker().pickImage(source: src, maxWidth: 256, maxHeight: 256, imageQuality: 70);
    if (x == null || !context.mounted) return;
    final bytes = await x.readAsBytes();
    if (!context.mounted) return;
    await runAction(context, () => ref.read(authRepositoryProvider).uploadAvatar(uid, bytes), success: 'Profile picture updated.');
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final user = ref.watch(currentUserProvider);
    final memberships = ref.watch(myMembershipsProvider).asData?.value ?? const [];
    final agenda = ref.watch(agendaProvider).asData?.value ?? const <AgendaItem>[];
    return Scaffold(
      appBar: const GatherHeader(section: 'Profile'),
      body: AsyncView(
        value: user,
        data: (u) {
          if (u == null) return const LoadingView();
          return ListView(
            padding: const EdgeInsets.fromLTRB(AppSpacing.margin, 20, AppSpacing.margin, AppSpacing.navClearance),
            children: [
              Center(
                child: Stack(
                  children: [
                    MemberAvatar(name: u.displayName, photoUrl: u.photoUrl, size: 96),
                    Positioned(
                      right: 0,
                      bottom: 0,
                      child: Material(
                        color: AppColors.forest,
                        shape: const CircleBorder(),
                        child: IconButton(
                          tooltip: 'Change photo',
                          icon: const Icon(Icons.photo_camera_outlined, color: AppColors.white, size: 18),
                          onPressed: () => _changePhoto(context, ref, u.id),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 12),
              Center(child: Text(u.displayName, style: AppText.headlineLg)),
              Center(
                child: Text(u.email, style: AppText.bodyMd.copyWith(color: AppColors.onSurfaceVariant)),
              ),
              if (u.bio != null)
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Text(u.bio!, style: AppText.bodyMd, textAlign: TextAlign.center),
                ),
              const SizedBox(height: 16),
              Row(
                children: [
                  Expanded(
                    child: StatTile(label: 'Groups', value: '${memberships.length}', onTap: () => context.go('/groups')),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: StatTile(
                      label: 'Leading',
                      value: '${agenda.where((i) => i.kind == AgendaKind.responsible).length}',
                      onTap: () => context.go('/agenda'),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: StatTile(label: 'Open tasks', value: '${agenda.where((i) => i.kind == AgendaKind.task).length}', onTap: () => context.go('/agenda')),
                  ),
                ],
              ),
              const SizedBox(height: 16),
              if (memberships.isNotEmpty)
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    for (final m in memberships)
                      GestureDetector(onTap: () => context.push('/groups/${m.groupId}'), child: StatusPill('${m.groupName} · ${m.role.label}')),
                  ],
                ),
              const SizedBox(height: 16),
              GCard(
                padding: const EdgeInsets.symmetric(vertical: 4),
                child: Column(
                  children: [
                    _Item(icon: Icons.person_outline, title: 'Edit profile', onTap: () => context.push('/profile/edit')),
                    _Item(icon: Icons.schedule, title: 'Weekly availability', onTap: () => context.push('/profile/availability')),
                    _Item(icon: Icons.notifications_none_rounded, title: 'Notification preferences', onTap: () => context.push('/notifications/settings')),
                    _Item(icon: Icons.manage_accounts_outlined, title: 'Account & security', onTap: () => context.push('/profile/account')),
                  ],
                ),
              ),
              const SizedBox(height: 12),
              GCard(
                padding: const EdgeInsets.symmetric(vertical: 4),
                child: _Item(
                  icon: Icons.logout,
                  title: 'Sign out',
                  color: AppColors.coral,
                  onTap: () async {
                    if (await confirmDialog(
                      context,
                      title: 'Sign out?',
                      message: 'You will stop receiving push notifications on this device.',
                      confirm: 'Sign out',
                    )) {
                      await ref.read(authRepositoryProvider).signOut();
                    }
                  },
                ),
              ),
              const SizedBox(height: 20),
              Center(child: Text('Gather · v1.0.0', style: AppText.bodySm)),
            ],
          );
        },
      ),
    );
  }
}

class _Item extends StatelessWidget {
  const _Item({required this.icon, required this.title, required this.onTap, this.color});
  final IconData icon;
  final String title;
  final VoidCallback onTap;
  final Color? color;

  @override
  Widget build(BuildContext context) => ListTile(
    leading: Icon(icon, color: color ?? AppColors.charcoal),
    title: Text(title, style: AppText.labelLg.copyWith(color: color)),
    trailing: color == null ? const Icon(Icons.chevron_right, color: AppColors.muted) : null,
    onTap: onTap,
  );
}
