import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gather/app/theme/app_theme.dart';
import 'package:gather/core/widgets/buttons.dart';
import 'package:gather/core/widgets/cards.dart';
import 'package:gather/core/widgets/states.dart';
import 'package:gather/core/widgets/status_chip.dart';
import 'package:gather/features/events/domain/event_models.dart';

Widget wrap(Widget child) => MaterialApp(
  theme: buildAppTheme(),
  home: Scaffold(body: Center(child: child)),
);

void main() {
  testWidgets('ResponsibilityPill shows the label for every status', (t) async {
    for (final s in ResponsibilityStatus.values) {
      await t.pumpWidget(wrap(ResponsibilityPill(s)));
      expect(find.text(s.label), findsOneWidget);
    }
  });

  testWidgets('EventStatusPill covers all event statuses', (t) async {
    for (final s in EventStatus.values) {
      await t.pumpWidget(wrap(EventStatusPill(s)));
      expect(find.text(s.label), findsOneWidget);
    }
  });

  testWidgets('PrimaryButton shows a spinner and is disabled while loading', (t) async {
    var taps = 0;
    await t.pumpWidget(wrap(PrimaryButton(label: 'Save', loading: true, onPressed: () => taps++)));
    expect(find.byType(CircularProgressIndicator), findsOneWidget);
    await t.tap(find.byType(FilledButton));
    expect(taps, 0);
    await t.pumpWidget(wrap(PrimaryButton(label: 'Save', onPressed: () => taps++)));
    await t.tap(find.text('Save'));
    expect(taps, 1);
  });

  testWidgets('EmptyState renders its action', (t) async {
    var tapped = false;
    await t.pumpWidget(wrap(EmptyState(icon: Icons.event, title: 'Nothing here', message: 'Add something', actionLabel: 'Add', onAction: () => tapped = true)));
    expect(find.text('Nothing here'), findsOneWidget);
    await t.tap(find.text('Add'));
    expect(tapped, isTrue);
  });

  testWidgets('GCard draws a left coordination rail when given a colour', (t) async {
    await t.pumpWidget(
      wrap(
        const SizedBox(
          width: 300,
          child: GCard(rail: Colors.green, child: Text('card')),
        ),
      ),
    );
    expect(find.text('card'), findsOneWidget);
    final rail = t.widgetList<Container>(find.byType(Container)).where((c) => c.color == Colors.green);
    expect(rail, isNotEmpty);
  });

  testWidgets('LabeledProgress clamps values', (t) async {
    await t.pumpWidget(wrap(const SizedBox(width: 200, child: LabeledProgress(value: 1.7))));
    await t.pumpAndSettle();
    final bar = t.widget<LinearProgressIndicator>(find.byType(LinearProgressIndicator));
    expect(bar.value, 1.0);
  });
}
