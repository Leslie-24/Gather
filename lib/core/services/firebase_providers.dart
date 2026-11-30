import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../backend/core.dart';
import '../../backend/gather_backend.dart';
import '../errors/app_exception.dart';

/// Low-level Firebase singletons, overridable in tests.
final firebaseAuthProvider = Provider<FirebaseAuth>((ref) => FirebaseAuth.instance);
final firestoreProvider = Provider<FirebaseFirestore>((ref) => FirebaseFirestore.instance);

/// The on-device backend (replaces Cloud Functions so Gather runs on the free plan).
final gatherBackendProvider = Provider<GatherBackend>((ref) {
  final auth = ref.watch(firebaseAuthProvider);
  final db = ref.watch(firestoreProvider);
  return GatherBackend(db, () {
    final u = auth.currentUser;
    if (u == null) return null;
    return Ctx(db: db, uid: u.uid, email: u.email, emailVerified: u.emailVerified);
  });
});

final callablesProvider = Provider<Callables>((ref) => Callables(ref.watch(gatherBackendProvider)));

/// Runs a named backend action and maps every failure to [AppException].
class Callables {
  Callables(this.backend);
  final GatherBackend backend;

  Future<Map<String, dynamic>> call(String name, [Map<String, dynamic> data = const {}]) async {
    try {
      return await backend.call(name, data);
    } catch (e) {
      throw AppException.from(e);
    }
  }
}
