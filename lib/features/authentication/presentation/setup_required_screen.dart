import 'package:flutter/material.dart';

import '../../../app/theme/app_colors.dart';
import '../../../app/theme/app_theme.dart';
import '../../../core/widgets/gather_header.dart';

/// Shown only when the build has no Firebase configuration (google-services.json).
/// It tells the tester exactly what is missing instead of crashing.
class SetupRequiredScreen extends StatelessWidget {
  const SetupRequiredScreen({super.key, required this.error});
  final String error;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(24),
          children: [
            const Row(children: [GatherEmblem(size: 44)]),
            const SizedBox(height: 28),
            Text('Firebase setup required', style: AppText.headlineLg),
            const SizedBox(height: 8),
            Text(
              'This build of Gather was compiled without a Firebase project configuration, so it cannot sign you in or sync data yet.',
              style: AppText.bodyLg.copyWith(color: AppColors.onSurfaceVariant),
            ),
            const SizedBox(height: 20),
            Container(
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                color: AppColors.white,
                borderRadius: BorderRadius.circular(AppRadius.lg),
                border: Border.all(color: AppColors.hairline),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('To fix', style: AppText.labelLg),
                  const SizedBox(height: 8),
                  Text(
                    '1. Create a Firebase project and add an Android app with package "com.gatherapp.mobile".\n'
                    '2. Download google-services.json into android/app/.\n'
                    '3. Deploy rules, indexes and functions (see FIREBASE_SETUP.md).\n'
                    '4. Rebuild the APK.',
                    style: AppText.bodyMd,
                  ),
                ],
              ),
            ),
            const SizedBox(height: 16),
            Text('Technical detail: $error', style: AppText.bodySm),
          ],
        ),
      ),
    );
  }
}
