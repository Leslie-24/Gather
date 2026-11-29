import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../app/theme/app_colors.dart';
import '../../../app/theme/app_theme.dart';
import '../../../core/errors/app_exception.dart';
import '../../../core/utils/firestore_x.dart';
import '../../../core/utils/formatters.dart';
import '../../../core/widgets/cards.dart';
import '../../../core/widgets/gather_header.dart';
import '../../../core/widgets/states.dart';
import '../../../core/widgets/status_chip.dart';
import '../data/event_repository.dart';
import '../domain/event_models.dart';

/// Past events (completed / cancelled / missed) with cursor pagination.
class EventHistoryScreen extends ConsumerStatefulWidget {
  const EventHistoryScreen({super.key, required this.groupId});
  final String groupId;

  @override
  ConsumerState<EventHistoryScreen> createState() => _EventHistoryScreenState();
}

class _EventHistoryScreenState extends ConsumerState<EventHistoryScreen> {
  final _items = <Occurrence>[];
  DocumentSnapshot<Json>? _cursor;
  bool _loading = false;
  bool _done = false;
  String? _error;
  final _scroll = ScrollController();

  @override
  void initState() {
    super.initState();
    _load();
    _scroll.addListener(() {
      if (_scroll.position.pixels > _scroll.position.maxScrollExtent - 300) _load();
    });
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    if (_loading || _done) return;
    setState(() => _loading = true);
    try {
      final page = await ref.read(eventRepositoryProvider).pastOccurrences(widget.groupId, after: _cursor);
      setState(() {
        _items.addAll(page.items);
        _cursor = page.cursor;
        _done = page.cursor == null;
        _error = null;
      });
    } catch (e) {
      setState(() => _error = AppException.from(e).message);
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: const DetailAppBar(title: 'Event history'),
      body: RefreshIndicator(
        onRefresh: () async {
          setState(() {
            _items.clear();
            _cursor = null;
            _done = false;
          });
          await _load();
        },
        child: ListView(
          controller: _scroll,
          padding: const EdgeInsets.all(AppSpacing.margin),
          children: [
            if (_items.isEmpty && !_loading && _error == null)
              const EmptyState(icon: Icons.history, title: 'No past events yet', message: 'Completed, cancelled and missed events are listed here.'),
            for (final o in _items)
              Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: GCard(
                  rail: AppColors.railFor(o.groupId),
                  onTap: () => context.push(o.status == EventStatus.completed ? '/occurrence/${o.id}/report' : '/occurrence/${o.id}'),
                  child: Row(
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(o.title, style: AppText.headlineSm),
                            Text('${Fmt.day(o.start)} · ${o.primaryName ?? 'No lead'} · ${o.completedTaskCount}/${o.taskCount} tasks', style: AppText.bodySm),
                          ],
                        ),
                      ),
                      EventStatusPill(o.status),
                    ],
                  ),
                ),
              ),
            if (_loading) const LoadingView(padding: 16),
            if (_error != null) Text(_error!, style: AppText.bodyMd.copyWith(color: AppColors.coral)),
            if (_done && _items.isNotEmpty) Center(child: Text('End of history', style: AppText.bodySm)),
          ],
        ),
      ),
    );
  }
}
