import 'dart:io';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_storage/firebase_storage.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/errors/app_exception.dart';
import '../../../core/services/firebase_providers.dart';
import '../../../core/services/timezone_service.dart';
import '../domain/app_user.dart';

class AuthRepository {
  AuthRepository(this._auth, this._db, this._storage, this._callables);

  final FirebaseAuth _auth;
  final FirebaseFirestore _db;
  final FirebaseStorage _storage;
  final Callables _callables;

  Stream<User?> authChanges() => _auth.userChanges();
  User? get currentUser => _auth.currentUser;

  Future<void> signIn(String email, String password) async {
    try {
      await _auth.signInWithEmailAndPassword(email: email.trim(), password: password);
      await ensureProfile();
    } catch (e) {
      throw AppException.from(e);
    }
  }

  Future<void> register({required String name, required String email, required String password}) async {
    try {
      final cred = await _auth.createUserWithEmailAndPassword(email: email.trim(), password: password);
      await cred.user!.updateDisplayName(name.trim());
      await _db.collection('users').doc(cred.user!.uid).set({
        'displayName': name.trim(),
        'email': cred.user!.email,
        'photoUrl': null,
        'timezone': await TimezoneService.localTimezone(),
        'notificationPrefs': const NotificationPrefs().toMap(),
        'createdAt': FieldValue.serverTimestamp(),
        'updatedAt': FieldValue.serverTimestamp(),
      });
      await cred.user!.sendEmailVerification();
    } catch (e) {
      throw AppException.from(e);
    }
  }

  /// Creates the profile document if it is missing (e.g. accounts created in the console).
  Future<void> ensureProfile() async {
    final u = _auth.currentUser;
    if (u == null) return;
    final ref = _db.collection('users').doc(u.uid);
    final snap = await ref.get();
    if (!snap.exists) {
      await ref.set({
        'displayName': (u.displayName?.isNotEmpty ?? false) ? u.displayName : (u.email ?? 'Member').split('@').first,
        'email': u.email,
        'photoUrl': u.photoURL,
        'timezone': await TimezoneService.localTimezone(),
        'notificationPrefs': const NotificationPrefs().toMap(),
        'createdAt': FieldValue.serverTimestamp(),
        'updatedAt': FieldValue.serverTimestamp(),
      });
    } else {
      final tz = await TimezoneService.localTimezone();
      if (snap.data()?['timezone'] != tz) await ref.update({'timezone': tz, 'updatedAt': FieldValue.serverTimestamp()});
    }
  }

  Future<void> sendVerification() async {
    try {
      await _auth.currentUser?.sendEmailVerification();
    } catch (e) {
      throw AppException.from(e);
    }
  }

  Future<bool> reloadVerified() async {
    await _auth.currentUser?.reload();
    final verified = _auth.currentUser?.emailVerified ?? false;
    if (verified) await _auth.currentUser?.getIdToken(true);
    return verified;
  }

  Future<void> sendPasswordReset(String email) async {
    try {
      await _auth.sendPasswordResetEmail(email: email.trim());
    } catch (e) {
      throw AppException.from(e);
    }
  }

  Future<void> changePassword(String current, String next) async {
    final u = _auth.currentUser;
    if (u == null || u.email == null) throw const AppException('Not signed in.');
    try {
      await u.reauthenticateWithCredential(EmailAuthProvider.credential(email: u.email!, password: current));
      await u.updatePassword(next);
    } catch (e) {
      throw AppException.from(e);
    }
  }

  Future<void> signOut() => _auth.signOut();

  Future<void> deleteAccount(String password) async {
    final u = _auth.currentUser;
    if (u == null || u.email == null) throw const AppException('Not signed in.');
    try {
      await u.reauthenticateWithCredential(EmailAuthProvider.credential(email: u.email!, password: password));
    } catch (e) {
      throw AppException.from(e);
    }
    await _callables.call('deleteAccount');
    await _auth.signOut();
  }

  /* ---------------- profile ---------------- */

  Stream<AppUser?> watchUser(String uid) => _db.collection('users').doc(uid).snapshots().map((d) => d.exists ? AppUser.fromDoc(d) : null);

  Future<void> updateProfile(String uid, {required String displayName, String? bio, String? phone}) async {
    try {
      await _db.collection('users').doc(uid).update({
        'displayName': displayName.trim(),
        'bio': (bio ?? '').trim().isEmpty ? null : bio!.trim(),
        'phone': (phone ?? '').trim().isEmpty ? null : phone!.trim(),
        'updatedAt': FieldValue.serverTimestamp(),
      });
      await _auth.currentUser?.updateDisplayName(displayName.trim());
    } catch (e) {
      throw AppException.from(e);
    }
  }

  Future<String> uploadAvatar(String uid, File file) async {
    try {
      final ref = _storage.ref('users/$uid/avatar.jpg');
      await ref.putFile(file, SettableMetadata(contentType: 'image/jpeg', cacheControl: 'public,max-age=3600'));
      final url = await ref.getDownloadURL();
      await _db.collection('users').doc(uid).update({'photoUrl': url, 'updatedAt': FieldValue.serverTimestamp()});
      await _auth.currentUser?.updatePhotoURL(url);
      return url;
    } catch (e) {
      throw AppException.from(e);
    }
  }

  Future<void> updatePrefs(String uid, NotificationPrefs prefs) async {
    try {
      await _db.collection('users').doc(uid).update({'notificationPrefs': prefs.toMap(), 'updatedAt': FieldValue.serverTimestamp()});
    } catch (e) {
      throw AppException.from(e);
    }
  }
}

final authRepositoryProvider = Provider<AuthRepository>(
  (ref) => AuthRepository(ref.watch(firebaseAuthProvider), ref.watch(firestoreProvider), ref.watch(storageProvider), ref.watch(callablesProvider)),
);

final authStateProvider = StreamProvider<User?>((ref) => ref.watch(authRepositoryProvider).authChanges());

/// The signed-in user's id, or null.
final currentUidProvider = Provider<String?>((ref) => ref.watch(authStateProvider).asData?.value?.uid);

final currentUserProvider = StreamProvider<AppUser?>((ref) {
  final uid = ref.watch(currentUidProvider);
  if (uid == null) return Stream.value(null);
  return ref.watch(authRepositoryProvider).watchUser(uid);
});
