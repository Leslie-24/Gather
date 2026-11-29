import 'package:flutter/material.dart';

import '../../app/theme/app_colors.dart';
import '../../app/theme/app_theme.dart';

/// White surface card with hairline border, 20px radius and optional 3px left rail.
class GCard extends StatelessWidget {
  const GCard({super.key, required this.child, this.rail, this.onTap, this.padding = const EdgeInsets.all(16), this.color = AppColors.white, this.borderColor});

  final Widget child;
  final Color? rail;
  final VoidCallback? onTap;
  final EdgeInsetsGeometry padding;
  final Color color;
  final Color? borderColor;

  @override
  Widget build(BuildContext context) {
    final radius = BorderRadius.circular(AppRadius.xl);
    return Container(
      decoration: BoxDecoration(
        color: color,
        borderRadius: radius,
        border: Border.all(color: borderColor ?? AppColors.hairline),
        boxShadow: color == AppColors.white ? AppShadows.card : null,
      ),
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(
          borderRadius: radius,
          onTap: onTap,
          child: ClipRRect(
            borderRadius: radius,
            child: IntrinsicHeight(
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (rail != null) Container(width: 3, color: rail),
                  Expanded(
                    child: Padding(padding: padding, child: child),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Tinted inner panel ("Next movement", checklist backgrounds).
class InsetPanel extends StatelessWidget {
  const InsetPanel({super.key, required this.child, this.color = AppColors.surfaceLow, this.padding = const EdgeInsets.all(12), this.onTap});
  final Widget child;
  final Color color;
  final EdgeInsetsGeometry padding;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: color,
      borderRadius: BorderRadius.circular(AppRadius.md),
      child: InkWell(
        borderRadius: BorderRadius.circular(AppRadius.md),
        onTap: onTap,
        child: Padding(padding: padding, child: child),
      ),
    );
  }
}

class SectionHeader extends StatelessWidget {
  const SectionHeader({super.key, required this.title, this.icon, this.trailing, this.onTrailing});
  final String title;
  final IconData? icon;
  final String? trailing;
  final VoidCallback? onTrailing;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(top: 24, bottom: 12),
      child: Row(
        children: [
          if (icon != null) ...[Icon(icon, size: 20, color: AppColors.charcoal), const SizedBox(width: 8)],
          Expanded(child: Text(title, style: AppText.headlineMd)),
          if (trailing != null)
            GestureDetector(
              onTap: onTrailing,
              child: Text(trailing!, style: AppText.labelMd.copyWith(color: onTrailing != null ? AppColors.forest : AppColors.charcoal)),
            ),
        ],
      ),
    );
  }
}

/// Small uppercase label used above values ("DATE & SCHEDULE").
class Eyebrow extends StatelessWidget {
  const Eyebrow(this.text, {super.key, this.color});
  final String text;
  final Color? color;

  @override
  Widget build(BuildContext context) => Text(text.toUpperCase(), style: AppText.labelSm.copyWith(color: color ?? AppColors.muted));
}

class InfoRow extends StatelessWidget {
  const InfoRow({super.key, required this.icon, required this.label, required this.value, this.trailing});
  final IconData icon;
  final String label;
  final String value;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    return InsetPanel(
      child: Row(
        children: [
          Container(
            width: 36,
            height: 36,
            decoration: BoxDecoration(color: AppColors.white, borderRadius: BorderRadius.circular(10)),
            child: Icon(icon, size: 18, color: AppColors.onSurfaceVariant),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Eyebrow(label),
                const SizedBox(height: 2),
                Text(value, style: AppText.labelLg, maxLines: 2, overflow: TextOverflow.ellipsis),
              ],
            ),
          ),
          ?trailing,
        ],
      ),
    );
  }
}

class StatTile extends StatelessWidget {
  const StatTile({super.key, required this.label, required this.value, this.caption, this.onTap});
  final String label;
  final String value;
  final String? caption;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    return GCard(
      onTap: onTap,
      padding: const EdgeInsets.all(12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Eyebrow(label),
          const SizedBox(height: 4),
          Text(value, style: AppText.headlineLg.copyWith(fontFeatures: const [FontFeature.tabularFigures()])),
          if (caption != null) Text(caption!, style: AppText.bodySm),
        ],
      ),
    );
  }
}
