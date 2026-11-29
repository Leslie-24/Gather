import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/theme/app_colors.dart';
import '../../app/theme/app_theme.dart';

final connectivityProvider = StreamProvider<bool>((ref) async* {
  final c = Connectivity();
  bool online(List<ConnectivityResult> r) => r.any((x) => x != ConnectivityResult.none);
  yield online(await c.checkConnectivity());
  yield* c.onConnectivityChanged.map(online);
});

/// Shown when the device is offline; Firestore keeps working from its cache
/// and syncs queued writes when the connection returns.
class OfflineBanner extends ConsumerWidget {
  const OfflineBanner({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final online = ref.watch(connectivityProvider).asData?.value ?? true;
    return AnimatedSize(
      duration: const Duration(milliseconds: 250),
      child: online
          ? const SizedBox(width: double.infinity)
          : Container(
              width: double.infinity,
              color: AppColors.charcoal,
              padding: EdgeInsets.only(top: MediaQuery.paddingOf(context).top + 6, bottom: 6, left: 16, right: 16),
              child: Row(
                children: [
                  const Icon(Icons.cloud_off_rounded, color: AppColors.white, size: 16),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text('Offline — showing saved data. Changes sync when you reconnect.', style: AppText.labelMd.copyWith(color: AppColors.white)),
                  ),
                ],
              ),
            ),
    );
  }
}
