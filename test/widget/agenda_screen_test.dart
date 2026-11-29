import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gather/app/theme/app_theme.dart';
import 'package:gather/features/agenda/data/agenda_providers.dart';
import 'package:gather/features/agenda/domain/agenda.dart';
import 'package:gather/features/agenda/presentation/agenda_screen.dart';
import 'package:gather/features/authentication/data/auth_repository.dart';
import 'package:gather/features/authentication/domain/app_user.dart';
import 'package:gather/features/groups/data/group_repository.dart';
import 'package:gather/features/groups/domain/group_models.dart';
import 'package:gather/features/notifications/data/notification_repository.dart';
import 'package:gather/features/responsibilities/data/responsibility_repository.dart';

void main() {
  final now = DateTime.now();
  final tomorrow = DateTime(now.year, now.month, now.day + 1, 10);
  final items = [
    AgendaItem(
      kind: AgendaKind.responsible,
      id: 'r1',
      occurrenceId: 'o1',
      groupId: 'g1',
      groupName: 'Sunday Choir',
      title: 'Choir Rehearsal',
      start: tomorrow,
      end: tomorrow.add(const Duration(hours: 2)),
      status: 'awaiting_confirmation',
    ),
    AgendaItem(
      kind: AgendaKind.attending,
      id: 'a1',
      occurrenceId: 'o2',
      groupId: 'g2',
      groupName: 'Family',
      title: 'Family Dinner',
      start: tomorrow.add(const Duration(hours: 1)),
      end: tomorrow.add(const Duration(hours: 3)),
      status: 'going',
    ),
  ];

  Widget app() => ProviderScope(
    overrides: [
      agendaProvider.overrideWithValue(AsyncData(items)),
      currentUserProvider.overrideWith((ref) => Stream.value(const AppUser(id: 'me', displayName: 'Elena Rostova', email: 'e@x.co'))),
      myMembershipsProvider.overrideWith(
        (ref) => Stream.value(const [
          Membership(groupId: 'g1', userId: 'me', role: MemberRole.owner, displayName: 'Elena', groupName: 'Sunday Choir', groupType: GroupType.choir),
          Membership(groupId: 'g2', userId: 'me', role: MemberRole.member, displayName: 'Elena', groupName: 'Family', groupType: GroupType.family),
        ]),
      ),
      outgoingHandoversProvider.overrideWith((ref) => Stream.value(const [])),
      unreadCountProvider.overrideWith((ref) => Stream.value(2)),
    ],
    child: MaterialApp(theme: buildAppTheme(), home: const AgendaScreen()),
  );

  testWidgets('shows the merged agenda with an overlap warning count', (t) async {
    t.view.physicalSize = const Size(1080, 6000);
    t.view.devicePixelRatio = 2.5;
    addTearDown(t.view.reset);
    await t.pumpWidget(app());
    await t.pumpAndSettle();
    expect(find.text("Elena's Master Agenda"), findsOneWidget);
    expect(find.text('Choir Rehearsal'), findsOneWidget);
    expect(find.text('Family Dinner'), findsOneWidget);
    expect(find.text('1 Conflict'), findsOneWidget); // responsible + attending overlap
    expect(find.text('SYNCED ACROSS 2 CIRCLES'), findsOneWidget);
    expect(find.text('Confirm'), findsOneWidget); // awaiting confirmation action
  });

  testWidgets('role filter narrows the list', (t) async {
    await t.pumpWidget(app());
    await t.pumpAndSettle();
    await t.tap(find.text('Attending'));
    await t.pumpAndSettle();
    expect(find.text('Family Dinner'), findsOneWidget);
    expect(find.text('Choir Rehearsal'), findsNothing);
  });
}
