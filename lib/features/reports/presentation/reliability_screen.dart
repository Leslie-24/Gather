import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../app/theme/app_colors.dart';
import '../../../app/theme/app_theme.dart';
import '../../../core/utils/formatters.dart';
import '../../../core/widgets/cards.dart';
import '../../../core/widgets/gather_header.dart';
import '../../../core/widgets/states.dart';
import '../../groups/data/group_repository.dart';
import '../data/reports_repository.dart';
import '../domain/reliability.dart';

class ReliabilityScreen extends ConsumerStatefulWidget {
  const ReliabilityScreen({super.key, required this.groupId});
  final String groupId;

  @override
  ConsumerState<ReliabilityScreen> createState() => _ReliabilityScreenState();
}

class _ReliabilityScreenState extends ConsumerState<ReliabilityScreen> {
  int _days = 30;

  @override
  Widget build(BuildContext context) {
    final group = ref.watch(groupProvider(widget.groupId)).asData?.value;
    final key = (groupId: widget.groupId, days: _days);
    final stats = ref.watch(reliabilityProvider(key));
    return Scaffold(
      appBar: DetailAppBar(title: group == null ? 'Reliability' : '${group.name} · Reliability'),
      body: RefreshIndicator(
        onRefresh: () => ref.refresh(reliabilityProvider(key).future),
        child: ListView(
          padding: const EdgeInsets.all(AppSpacing.margin),
          children: [
            SegmentedButton<int>(
              segments: const [
                ButtonSegment(value: 7, label: Text('7d')),
                ButtonSegment(value: 30, label: Text('30d')),
                ButtonSegment(value: 90, label: Text('90d')),
                ButtonSegment(value: 365, label: Text('1y')),
              ],
              selected: {_days},
              onSelectionChanged: (s) => setState(() => _days = s.first),
            ),
            const SizedBox(height: 16),
            AsyncView(
              value: stats,
              onRetry: () => ref.invalidate(reliabilityProvider(key)),
              data: (s) => s.isEmpty
                  ? const GCard(
                      child: EmptyState(
                        icon: Icons.insights_outlined,
                        title: 'Not enough history yet',
                        message: 'Once events take place and reports are filed, this dashboard shows how reliably your group shows up — calculated from real records.',
                      ),
                    )
                  : _Dashboard(s: s),
            ),
          ],
        ),
      ),
    );
  }
}

class _Dashboard extends StatelessWidget {
  const _Dashboard({required this.s});
  final ReliabilityStats s;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        GCard(
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Eyebrow('${s.windowDays}-day index'),
                    Text(Fmt.percent(s.reliabilityScore), style: AppText.headlineXl.copyWith(fontSize: 40)),
                    Text('Weighted from completion, on-time confirmation and attendance.', style: AppText.bodySm),
                  ],
                ),
              ),
              SizedBox(
                width: 84,
                height: 84,
                child: Stack(
                  alignment: Alignment.center,
                  children: [
                    SizedBox.expand(
                      child: CircularProgressIndicator(value: (s.reliabilityScore ?? 0) / 100, strokeWidth: 8, backgroundColor: AppColors.lightGreen),
                    ),
                    const Icon(Icons.shield_outlined, color: AppColors.forest),
                  ],
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        GridView.count(
          crossAxisCount: 2,
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          mainAxisSpacing: 10,
          crossAxisSpacing: 10,
          childAspectRatio: 1.7,
          children: [
            StatTile(label: 'Total events', value: '${s.totalEvents}', caption: s.awaitingReport > 0 ? '${s.awaitingReport} awaiting report' : null),
            StatTile(label: 'Completed', value: '${s.completed}', caption: Fmt.percent(s.completionRate)),
            StatTile(label: 'Cancelled / missed', value: '${s.cancelled} / ${s.missed}'),
            StatTile(label: 'Confirmation rate', value: Fmt.percent(s.confirmationRate)),
            StatTile(label: 'Attendance rate', value: Fmt.percent(s.attendanceRate)),
            StatTile(label: 'Outstanding tasks', value: '${s.outstandingTasks}', caption: s.overdueTasks > 0 ? '${s.overdueTasks} overdue' : 'none overdue'),
            StatTile(label: 'Last-minute swaps', value: '${s.lastMinuteReplacements}', caption: 'within 24h of start'),
          ],
        ),
        const SizedBox(height: 16),
        GCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('Event completion trend', style: AppText.headlineSm),
              Text('Last 8 weeks', style: AppText.bodySm),
              const SizedBox(height: 16),
              SizedBox(height: 180, child: _TrendChart(trend: s.trend)),
              const SizedBox(height: 8),
              Wrap(
                spacing: 14,
                children: const [
                  _Legend(color: AppColors.forest, label: 'Completed'),
                  _Legend(color: AppColors.coral, label: 'Missed'),
                  _Legend(color: AppColors.sage, label: 'Cancelled'),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        GCard(
          color: AppColors.lightGreen,
          child: Row(
            children: [
              const Icon(Icons.favorite_outline, color: AppColors.forest),
              const SizedBox(width: 12),
              Expanded(child: Text(_insight(s), style: AppText.bodyMd)),
            ],
          ),
        ),
      ],
    );
  }

  /// Constructive, group-focused takeaway (never singles out individuals).
  String _insight(ReliabilityStats s) {
    if ((s.confirmationRate ?? 100) < 70) {
      return 'Confirmations are often late. Consider a longer confirmation lead time in group settings so leads have more notice.';
    }
    if (s.overdueTasks > 0) {
      return '${s.overdueTasks} preparation task${s.overdueTasks == 1 ? ' is' : 's are'} overdue. A quick check-in could help the next event go smoothly.';
    }
    if (s.lastMinuteReplacements > 2) return 'Several last-minute replacements happened. Assigning a backup for each event keeps things calm.';
    if (s.missed > 0) return 'Some events were not reported. Filing a short completion report keeps everyone in the loop.';
    return 'Your group is showing up reliably. Keep it going!';
  }
}

class _TrendChart extends StatelessWidget {
  const _TrendChart({required this.trend});
  final List<WeeklyTrend> trend;

  @override
  Widget build(BuildContext context) {
    final maxY = trend.fold<int>(0, (m, t) => [m, t.completed + t.missed + t.cancelled].reduce((a, b) => a > b ? a : b));
    return BarChart(
      BarChartData(
        maxY: (maxY == 0 ? 1 : maxY).toDouble() + 1,
        gridData: FlGridData(
          show: true,
          drawVerticalLine: false,
          horizontalInterval: 1,
          getDrawingHorizontalLine: (_) => const FlLine(color: AppColors.hairline, strokeWidth: 1),
        ),
        borderData: FlBorderData(show: false),
        titlesData: FlTitlesData(
          topTitles: const AxisTitles(),
          rightTitles: const AxisTitles(),
          leftTitles: AxisTitles(
            sideTitles: SideTitles(
              showTitles: true,
              reservedSize: 24,
              interval: 1,
              getTitlesWidget: (v, _) => Text(v.toInt().toString(), style: AppText.labelSm),
            ),
          ),
          bottomTitles: AxisTitles(
            sideTitles: SideTitles(
              showTitles: true,
              getTitlesWidget: (v, _) {
                final i = v.toInt();
                if (i < 0 || i >= trend.length) return const SizedBox.shrink();
                final d = trend[i].weekStart;
                return Padding(
                  padding: const EdgeInsets.only(top: 4),
                  child: Text('${d.month}/${d.day}', style: AppText.labelSm),
                );
              },
            ),
          ),
        ),
        barGroups: [
          for (var i = 0; i < trend.length; i++)
            BarChartGroupData(
              x: i,
              barRods: [
                BarChartRodData(
                  toY: (trend[i].completed + trend[i].missed + trend[i].cancelled).toDouble(),
                  width: 14,
                  borderRadius: BorderRadius.circular(4),
                  rodStackItems: [
                    BarChartRodStackItem(0, trend[i].completed.toDouble(), AppColors.forest),
                    BarChartRodStackItem(trend[i].completed.toDouble(), (trend[i].completed + trend[i].missed).toDouble(), AppColors.coral),
                    BarChartRodStackItem(
                      (trend[i].completed + trend[i].missed).toDouble(),
                      (trend[i].completed + trend[i].missed + trend[i].cancelled).toDouble(),
                      AppColors.sage,
                    ),
                  ],
                ),
              ],
            ),
        ],
      ),
    );
  }
}

class _Legend extends StatelessWidget {
  const _Legend({required this.color, required this.label});
  final Color color;
  final String label;

  @override
  Widget build(BuildContext context) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      Container(
        width: 10,
        height: 10,
        decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(3)),
      ),
      const SizedBox(width: 4),
      Text(label, style: AppText.labelSm),
    ],
  );
}
