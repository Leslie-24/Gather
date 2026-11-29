import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:cloud_functions/cloud_functions.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_storage/firebase_storage.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../errors/app_exception.dart';

/// Low-level Firebase singletons, overridable in tests.
final firebaseAuthProvider = Provider<FirebaseAuth>((ref) => FirebaseAuth.instance);
final firestoreProvider = Provider<FirebaseFirestore>((ref) => FirebaseFirestore.instance);
final storageProvider = Provider<FirebaseStorage>((ref) => FirebaseStorage.instance);
final functionsProvider = Provider<FirebaseFunctions>((ref) => FirebaseFunctions.instance);

final callablesProvider = Provider<Callables>((ref) => Callables(ref.watch(functionsProvider)));

/// Thin wrapper around HTTPS callables that maps every failure to [AppException].
class Callables {
  Callables(this._functions);
  final FirebaseFunctions _functions;

  Future<Map<String, dynamic>> call(String name, [Map<String, dynamic> data = const {}]) async {
    try {
      final res = await _functions.httpsCallable(name, options: HttpsCallableOptions(timeout: const Duration(seconds: 60))).call<dynamic>(data);
      final d = res.data;
      if (d is Map) return Map<String, dynamic>.from(d);
      return <String, dynamic>{};
    } catch (e) {
      throw AppException.from(e);
    }
  }
}
