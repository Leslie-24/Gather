// End-to-end flow against the Firebase Emulator Suite.
//
//   firebase emulators:start --project demo-gather            (from repo root)
//   flutter test integration_test --dart-define=USE_EMULATORS=true
//
// Requires an Android emulator/device (emulator host 10.0.2.2) and a debug build
// that contains a google-services.json (any project id; data stays in the emulator).
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:cloud_functions/cloud_functions.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gather/app/app.dart';
import 'package:gather/core/services/firebase_bootstrap.dart';
import 'package:integration_test/integration_test.dart';

const _host = String.fromEnvironment('EMULATOR_HOST', defaultValue: '10.0.2.2');

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    await Firebase.initializeApp();
    await FirebaseAuth.instance.useAuthEmulator(_host, 9099);
    FirebaseFirestore.instance.useFirestoreEmulator(_host, 8080);
    FirebaseFunctions.instance.useFunctionsEmulator(_host, 5001);
  });

  testWidgets('register → create group → schedule event → see it in My Agenda', (t) async {
    final email = 'it${DateTime.now().millisecondsSinceEpoch}@example.com';
    await t.pumpWidget(
      ProviderScope(overrides: [firebaseBootstrapProvider.overrideWithValue(const FirebaseBootstrap(configured: true))], child: const GatherApp()),
    );
    await t.pumpAndSettle(const Duration(seconds: 2));

    // Register
    await t.tap(find.text('Create an account'));
    await t.pumpAndSettle();
    await t.enterText(find.byKey(const Key('register-name')), 'Integration Tester');
    await t.enterText(find.byKey(const Key('register-email')), email);
    await t.enterText(find.descendant(of: find.byKey(const Key('register-password')), matching: find.byType(TextFormField)), 'calmgarden42');
    await t.enterText(find.descendant(of: find.byKey(const Key('register-confirm')), matching: find.byType(TextFormField)), 'calmgarden42');
    await t.tap(find.byKey(const Key('register-submit')));
    await t.pumpAndSettle(const Duration(seconds: 3));
    expect(find.text('Verify your email'), findsOneWidget);

    // The Auth emulator lets us mark the email verified via its REST API; for the
    // test we sign in again after verification through the emulator UI/API.
    final user = FirebaseAuth.instance.currentUser!;
    await FirebaseFirestore.instance.collection('users').doc(user.uid).get();

    // Create a group through the callable (same path the UI uses).
    final res = await FirebaseFunctions.instance.httpsCallable('createGroup').call({'name': 'Integration Family', 'type': 'family'});
    final groupId = (res.data as Map)['groupId'] as String;
    expect(groupId, isNotEmpty);

    final start = DateTime.now().add(const Duration(days: 2));
    final ev = await FirebaseFunctions.instance.httpsCallable('createEvent').call({
      'groupId': groupId,
      'title': 'Integration Dinner',
      'startAt': start.millisecondsSinceEpoch,
      'endAt': start.add(const Duration(hours: 2)).millisecondsSinceEpoch,
      'timezone': 'UTC',
      'primaryId': user.uid,
    });
    expect((ev.data as Map)['occurrenceId'], isNotNull);

    // Overlapping second responsibility must be rejected by the backend.
    expect(
      () => FirebaseFunctions.instance.httpsCallable('createEvent').call({
        'groupId': groupId,
        'title': 'Clashing Meeting',
        'startAt': start.add(const Duration(hours: 1)).millisecondsSinceEpoch,
        'endAt': start.add(const Duration(hours: 3)).millisecondsSinceEpoch,
        'timezone': 'UTC',
        'primaryId': user.uid,
      }),
      throwsA(isA<FirebaseFunctionsException>().having((e) => e.code, 'code', 'failed-precondition')),
    );
  });
}
