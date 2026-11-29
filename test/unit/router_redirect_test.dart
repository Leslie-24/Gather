import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_auth_mocks/firebase_auth_mocks.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gather/app/router/app_router.dart';

void main() {
  Uri u(String p) => Uri.parse(p);

  test('unconfigured builds always show setup', () {
    expect(authRedirect(configured: false, auth: const AsyncData(null), uri: u('/home')), '/setup');
  });

  test('signed-out users are sent to login (protected routes)', () {
    expect(authRedirect(configured: true, auth: const AsyncData(null), uri: u('/groups')), '/login');
    expect(authRedirect(configured: true, auth: const AsyncData(null), uri: u('/register')), isNull);
  });

  test('unverified users must verify their email', () {
    final user = MockUser(uid: 'u1', email: 'a@b.co', isEmailVerified: false);
    expect(authRedirect(configured: true, auth: AsyncData<User?>(user), uri: u('/home')), '/verify-email');
  });

  test('verified users leave auth screens and deep links are rewritten', () {
    final user = MockUser(uid: 'u1', email: 'a@b.co', isEmailVerified: true);
    expect(authRedirect(configured: true, auth: AsyncData<User?>(user), uri: u('/login')), '/home');
    expect(authRedirect(configured: true, auth: AsyncData<User?>(user), uri: u('/occurrence/x')), isNull);
    expect(authRedirect(configured: true, auth: AsyncData<User?>(user), uri: u('/join?code=ABCD2345')), '/groups/join?code=ABCD2345');
  });

  test('loading auth shows splash', () {
    expect(authRedirect(configured: true, auth: const AsyncLoading<User?>(), uri: u('/home')), '/splash');
  });
}
