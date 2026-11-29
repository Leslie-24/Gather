import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gather/app/theme/app_theme.dart';
import 'package:gather/core/errors/app_exception.dart';
import 'package:gather/features/authentication/data/auth_repository.dart';
import 'package:gather/features/authentication/presentation/login_screen.dart';
import 'package:gather/features/authentication/presentation/register_screen.dart';

class FakeAuthRepository implements AuthRepository {
  final calls = <String>[];
  bool fail = false;

  @override
  Future<void> signIn(String email, String password) async {
    calls.add('signIn:$email');
    if (fail) throw const AppException('Incorrect email or password.');
  }

  @override
  Future<void> register({required String name, required String email, required String password}) async {
    calls.add('register:$name:$email');
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

Future<FakeAuthRepository> pump(WidgetTester t, Widget screen) async {
  final fake = FakeAuthRepository();
  await t.pumpWidget(
    ProviderScope(
      overrides: [authRepositoryProvider.overrideWithValue(fake)],
      child: MaterialApp(theme: buildAppTheme(), home: screen),
    ),
  );
  return fake;
}

void main() {
  testWidgets('login validates input before calling the repository', (t) async {
    final fake = await pump(t, const LoginScreen());
    await t.tap(find.byKey(const Key('login-submit')));
    await t.pump();
    expect(find.text('Email is required'), findsOneWidget);
    expect(find.text('Password is required'), findsOneWidget);
    expect(fake.calls, isEmpty);

    await t.enterText(find.byKey(const Key('login-email')), 'not-an-email');
    await t.tap(find.byKey(const Key('login-submit')));
    await t.pump();
    expect(find.text('Enter a valid email address'), findsOneWidget);
  });

  testWidgets('login submits and shows backend errors', (t) async {
    final fake = await pump(t, const LoginScreen());
    fake.fail = true;
    await t.enterText(find.byKey(const Key('login-email')), 'elena@example.com');
    await t.enterText(find.descendant(of: find.byKey(const Key('login-password')), matching: find.byType(TextFormField)), 'secret123');
    await t.tap(find.byKey(const Key('login-submit')));
    await t.pumpAndSettle();
    expect(fake.calls, ['signIn:elena@example.com']);
    expect(find.text('Incorrect email or password.'), findsOneWidget);
  });

  testWidgets('register enforces password rules and confirmation', (t) async {
    final fake = await pump(t, const RegisterScreen());
    Finder pw(String key) => find.descendant(of: find.byKey(Key(key)), matching: find.byType(TextFormField));
    await t.enterText(find.byKey(const Key('register-name')), 'Elena Rostova');
    await t.enterText(find.byKey(const Key('register-email')), 'elena@example.com');
    await t.enterText(pw('register-password'), 'short');
    await t.enterText(pw('register-confirm'), 'different');
    await t.ensureVisible(find.byKey(const Key('register-submit')));
    await t.tap(find.byKey(const Key('register-submit')));
    await t.pump();
    expect(find.text('Use at least 8 characters'), findsOneWidget);
    expect(find.text('Passwords do not match'), findsOneWidget);
    expect(fake.calls, isEmpty);

    await t.enterText(pw('register-password'), 'calmgarden42');
    await t.enterText(pw('register-confirm'), 'calmgarden42');
    await t.tap(find.byKey(const Key('register-submit')));
    await t.pumpAndSettle();
    expect(fake.calls, ['register:Elena Rostova:elena@example.com']);
  });
}
