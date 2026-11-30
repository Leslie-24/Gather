import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:firebase_analytics/firebase_analytics.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/services/firebase_bootstrap.dart';
import '../core/services/background_worker.dart';
import '../core/services/notification_service.dart';
import 'router/app_router.dart';
import 'theme/app_theme.dart';

class GatherApp extends ConsumerStatefulWidget {
  const GatherApp({super.key});

  @override
  ConsumerState<GatherApp> createState() => _GatherAppState();
}

class _GatherAppState extends ConsumerState<GatherApp> {
  @override
  void initState() {
    super.initState();
    if (ref.read(firebaseBootstrapProvider).configured) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        ref.read(notificationServiceProvider).init(ref.read(routerProvider));
        if (!kIsWeb) registerBackgroundSync();
        FirebaseAnalytics.instance.logAppOpen();
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final router = ref.watch(routerProvider);
    return MaterialApp.router(title: 'Gather', debugShowCheckedModeBanner: false, theme: buildAppTheme(), themeMode: ThemeMode.light, routerConfig: router);
  }
}
