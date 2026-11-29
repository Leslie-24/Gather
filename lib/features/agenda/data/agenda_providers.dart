import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../events/data/event_repository.dart';
import '../../responsibilities/data/responsibility_repository.dart';
import '../../tasks/data/task_repository.dart';
import '../domain/agenda.dart';

/// The unified personal agenda: realtime merge of responsibilities, RSVPs,
/// assigned tasks and incoming handover requests across all groups.
final agendaProvider = Provider<AsyncValue<List<AgendaItem>>>((ref) {
  final resp = ref.watch(myResponsibilitiesProvider);
  final att = ref.watch(myAttendanceProvider);
  final tasks = ref.watch(myTasksProvider);
  final handovers = ref.watch(incomingHandoversProvider);
  final sources = [resp, att, tasks, handovers];
  for (final s in sources) {
    if (s.hasError) return AsyncValue.error(s.error!, s.stackTrace ?? StackTrace.current);
  }
  if (sources.any((s) => !s.hasValue)) return const AsyncValue.loading();
  return AsyncValue.data(
    buildAgenda(
      responsibilities: resp.requireValue,
      attendance: att.requireValue,
      tasks: tasks.requireValue,
      incomingHandovers: handovers.requireValue,
      now: DateTime.now(),
    ),
  );
});

class AgendaFilterNotifier extends Notifier<AgendaFilter> {
  @override
  AgendaFilter build() => const AgendaFilter();
  void set(AgendaFilter f) => state = f;
}

final agendaFilterProvider = NotifierProvider<AgendaFilterNotifier, AgendaFilter>(AgendaFilterNotifier.new);
