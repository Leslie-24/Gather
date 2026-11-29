import 'dart:async';

/// Combine the latest values of several list streams into one flattened list.
/// Emits once every source has emitted at least once. Empty input emits [].
Stream<List<T>> combineLatestLists<T>(List<Stream<List<T>>> sources) {
  if (sources.isEmpty) return Stream.value(<T>[]);
  if (sources.length == 1) return sources.first;
  late StreamController<List<T>> controller;
  final latest = List<List<T>?>.filled(sources.length, null);
  final subs = <StreamSubscription<List<T>>>[];
  controller = StreamController<List<T>>(
    onListen: () {
      for (var i = 0; i < sources.length; i++) {
        subs.add(
          sources[i].listen((v) {
            latest[i] = v;
            if (latest.every((e) => e != null)) {
              controller.add([for (final l in latest) ...l!]);
            }
          }, onError: controller.addError),
        );
      }
    },
    onCancel: () async {
      for (final s in subs) {
        await s.cancel();
      }
    },
  );
  return controller.stream;
}
