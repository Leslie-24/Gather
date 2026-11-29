import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:go_router/go_router.dart';

import '../../app/theme/app_colors.dart';
import '../../app/theme/app_theme.dart';
import '../../features/authentication/data/auth_repository.dart';
import '../../features/notifications/data/notification_repository.dart';
import 'avatars.dart';

class GatherEmblem extends StatelessWidget {
  const GatherEmblem({super.key, this.size = 32});
  final double size;

  @override
  Widget build(BuildContext context) {
    return SvgPicture.asset('assets/images/emblem.svg', width: size, height: size, semanticsLabel: 'Gather');
  }
}

/// Top app bar from the Stitch designs: emblem, "Gather / SECTION", bell with
/// unread dot (opens the notification center) and the profile avatar.
class GatherHeader extends ConsumerWidget implements PreferredSizeWidget {
  const GatherHeader({super.key, required this.section, this.showBack = false, this.actions = const []});

  final String section;
  final bool showBack;
  final List<Widget> actions;

  @override
  Size get preferredSize => const Size.fromHeight(64);

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final unread = ref.watch(unreadCountProvider).asData?.value ?? 0;
    final user = ref.watch(currentUserProvider).asData?.value;
    return AppBar(
      toolbarHeight: 64,
      automaticallyImplyLeading: false,
      backgroundColor: AppColors.ivory.withValues(alpha: 0.92),
      titleSpacing: showBack ? 0 : 20,
      leading: showBack ? IconButton(icon: const Icon(Icons.arrow_back), onPressed: () => context.canPop() ? context.pop() : context.go('/home')) : null,
      title: Row(
        children: [
          const GatherEmblem(),
          const SizedBox(width: 10),
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text('Gather', style: manrope(18, FontWeight.w700, letterSpacing: -0.02, color: AppColors.charcoal)),
              Text(section.toUpperCase(), style: AppText.labelSm.copyWith(color: AppColors.onSurfaceVariant, fontSize: 10)),
            ],
          ),
        ],
      ),
      actions: [
        ...actions,
        IconButton(
          tooltip: 'Notifications',
          onPressed: () => context.push('/notifications'),
          icon: Badge(isLabelVisible: unread > 0, backgroundColor: AppColors.coral, smallSize: 8, child: const Icon(Icons.notifications_none_rounded)),
        ),
        Padding(
          padding: const EdgeInsets.only(right: 16, left: 4),
          child: GestureDetector(
            onTap: () => context.go('/profile'),
            child: MemberAvatar(name: user?.displayName ?? '?', photoUrl: user?.photoUrl, size: 34),
          ),
        ),
      ],
      bottom: const PreferredSize(preferredSize: Size.fromHeight(1), child: Divider()),
    );
  }
}

/// Simple header for pushed detail screens.
class DetailAppBar extends StatelessWidget implements PreferredSizeWidget {
  const DetailAppBar({super.key, required this.title, this.actions = const []});
  final String title;
  final List<Widget> actions;

  @override
  Size get preferredSize => const Size.fromHeight(kToolbarHeight + 1);

  @override
  Widget build(BuildContext context) {
    return AppBar(
      title: Text(title, overflow: TextOverflow.ellipsis),
      actions: actions,
      bottom: const PreferredSize(preferredSize: Size.fromHeight(1), child: Divider()),
    );
  }
}
