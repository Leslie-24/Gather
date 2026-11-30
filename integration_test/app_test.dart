// End-to-end flow against the Firebase Emulator Suite (no Cloud Functions —
// the Gather backend runs inside the app).
//
//   firebase emulators:start --only auth,firestore --project demo-gather   (repo root)
//   flutter test integration_test
//
// Requires an Android emulator/device (emulator host 10.0.2.2) and a build
// that contains a google-services.json (any project id; data stays in the emulator).
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gather/app/app.dart';
import 'package:gather/backend/core.dart';
import 'package:gather/backend/gather_backend.dart';
import 'package:gather/core/services/firebase_bootstrap.dart';
import 'package:integration_test/integration_test.dart';

const _host = String.fromEnvironment('EMULATOR_HOST', defaultValue: '10.0.2.2');

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    await Firebase.initializeApp();
    await FirebaseAuth.instance.useAuthEmulator(_host, 9099);
    FirebaseFirestore.instance.useFirestoreEmulator(_host, 8080);
  });

  testWidgets('register → create group → schedule event → overlapping assignment is rejected', (t) async {
    final email = 'it${DateTime.now().millisecondsSinceEpoch}@example.com';
    await t.pumpWidget(
      ProviderScope(overrides: [firebaseBootstrapProvider.overrideWithValue(const FirebaseBootstrap(configured: true))], child: const GatherApp()),
    );
    await t.pumpAndSettle(const Duration(seconds: 2));

    // Register through the UI.
    await t.tap(find.text('Create an account'));
    await t.pumpAndSettle();
    await t.enterText(find.byKey(const Key('register-name')), 'Integration Tester');
    await t.enterText(find.byKey(const Key('register-email')), email);
    await t.enterText(find.descendant(of: find.byKey(const Key('register-password')), matching: find.byType(TextFormField)), 'calmgarden42');
    await t.enterText(find.descendant(of: find.byKey(const Key('register-confirm')), matching: find.byType(TextFormField)), 'calmgarden42');
    await t.tap(find.byKey(const Key('register-submit')));
    await t.pumpAndSettle(const Duration(seconds: 3));
    expect(find.text('Verify your email'), findsOneWidget);

    final user = FirebaseAuth.instance.currentUser!;
    final db = FirebaseFirestore.instance;
    final backend = GatherBackend(db, () => Ctx(db: db, uid: user.uid, email: user.email));

    final g = await backend.call('createGroup', {'name': 'Integration Family', 'type': 'family'});
    final groupId = g['groupId'] as String;
    expect(groupId, isNotEmpty);

    final start = DateTime.now().add(const Duration(days: 2));
    final ev = await backend.call('createEvent', {
      'groupId': groupId,
      'title': 'Integration Dinner',
      'startAt': start.millisecondsSinceEpoch,
      'endAt': start.add(const Duration(hours: 2)).millisecondsSinceEpoch,
      'timezone': 'UTC',
      'primaryId': user.uid,
    });
    expect(ev['occurrenceId'], isNotNull);

    // An overlapping responsibility for the same person is refused.
    await expectLater(
      backend.call('createEvent', {
        'groupId': groupId,
        'title': 'Clashing Meeting',
        'startAt': start.add(const Duration(hours: 1)).millisecondsSinceEpoch,
        'endAt': start.add(const Duration(hours: 3)).millisecondsSinceEpoch,
        'timezone': 'UTC',
        'primaryId': user.uid,
      }),
      throwsA(isA<BackendError>().having((e) => e.code, 'code', 'schedule-conflict')),
    );
  });
}
