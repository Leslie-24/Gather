import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/services/firebase_providers.dart';
import '../domain/reliability.dart';

class ReportsRepository {
  ReportsRepository(this._fn);
  final Callables _fn;

  Future<ReliabilityStats> reliability(String groupId, int days) async {
    final r = await _fn.call('getGroupReliability', {'groupId': groupId, 'days': days});
    return ReliabilityStats.fromMap(r);
  }
}

final reportsRepositoryProvider = Provider<ReportsRepository>((ref) => ReportsRepository(ref.watch(callablesProvider)));

final reliabilityProvider = FutureProvider.autoDispose.family<ReliabilityStats, ({String groupId, int days})>(
  (ref, k) => ref.watch(reportsRepositoryProvider).reliability(k.groupId, k.days),
);
