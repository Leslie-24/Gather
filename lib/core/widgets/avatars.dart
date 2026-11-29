import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';

import '../../app/theme/app_colors.dart';
import '../../app/theme/app_theme.dart';
import '../utils/formatters.dart';

class MemberAvatar extends StatelessWidget {
  const MemberAvatar({super.key, required this.name, this.photoUrl, this.size = 36, this.ring = false});

  final String name;
  final String? photoUrl;
  final double size;
  final bool ring;

  @override
  Widget build(BuildContext context) {
    final fallback = Container(
      alignment: Alignment.center,
      color: AppColors.sage,
      child: Text(initials(name), style: manrope(size * 0.36, FontWeight.w700, color: AppColors.forestDeep)),
    );
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        border: ring ? Border.all(color: AppColors.white, width: 2) : null,
      ),
      child: ClipOval(
        child: photoUrl == null || photoUrl!.isEmpty
            ? fallback
            : CachedNetworkImage(imageUrl: photoUrl!, fit: BoxFit.cover, placeholder: (_, _) => fallback, errorWidget: (_, _, _) => fallback),
      ),
    );
  }
}

/// Overlapping avatar cluster with "+N".
class AvatarStack extends StatelessWidget {
  const AvatarStack({super.key, required this.people, this.size = 26, this.max = 4, this.total});

  final List<({String name, String? photoUrl})> people;
  final double size;
  final int max;
  final int? total;

  @override
  Widget build(BuildContext context) {
    final shown = people.take(max).toList();
    final extra = (total ?? people.length) - shown.length;
    final count = shown.length + (extra > 0 ? 1 : 0);
    if (count == 0) return const SizedBox.shrink();
    return SizedBox(
      height: size,
      width: size + (count - 1) * size * 0.7,
      child: Stack(
        children: [
          for (var i = 0; i < shown.length; i++)
            Positioned(
              left: i * size * 0.7,
              child: MemberAvatar(name: shown[i].name, photoUrl: shown[i].photoUrl, size: size, ring: true),
            ),
          if (extra > 0)
            Positioned(
              left: shown.length * size * 0.7,
              child: Container(
                width: size,
                height: size,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: AppColors.lightGreen,
                  shape: BoxShape.circle,
                  border: Border.all(color: AppColors.white, width: 2),
                ),
                child: Text(
                  '+$extra',
                  style: AppText.labelSm.copyWith(color: AppColors.forest, fontSize: size * 0.36),
                ),
              ),
            ),
        ],
      ),
    );
  }
}
