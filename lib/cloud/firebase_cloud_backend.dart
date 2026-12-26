import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';

import '../auth/auth_gateway.dart';
import '../sync/remote_store.dart';
import 'cloud_backend.dart';

/// لكل صيدلية حساب واحد في Firebase Auth، وبياناتها تحت pharmacies/{uid}.
class FirebaseCloudBackend implements CloudBackend {
  FirebaseCloudBackend(this.auth, this.firestore);

  final FirebaseAuth auth;
  final FirebaseFirestore firestore;

  @override
  String? get currentId => auth.currentUser?.uid;

  DocumentReference<Map<String, dynamic>> _doc(String id) =>
      firestore.collection('pharmacies').doc(id);

  @override
  Future<String> signIn(String email, String password) async {
    try {
      final cred = await auth
          .signInWithEmailAndPassword(email: email.trim(), password: password)
          .timeout(const Duration(seconds: 30));
      return cred.user!.uid;
    } on TimeoutException {
      throw const AuthFailure(
        'انتهت مهلة الاتصال. تأكد من الإنترنت وحاول مجددًا',
      );
    } on FirebaseAuthException catch (e) {
      throw AuthFailure(_message(e.code));
    }
  }

  @override
  Future<void> signOut() => auth.signOut();

  Future<T> _guard<T>(Future<T> Function() op) async {
    try {
      return await op().timeout(const Duration(seconds: 30));
    } on TimeoutException {
      throw RemoteUnavailableException('انتهت مهلة الاتصال بالخادم');
    } on FirebaseException catch (e) {
      if (remoteUnavailableCodes.contains(e.code)) {
        throw RemoteUnavailableException(e.message ?? e.code);
      }
      rethrow;
    }
  }

  @override
  Future<String?> fetchAccounts(String id) => _guard(() async {
    final snap = await _doc(id).get(const GetOptions(source: Source.server));
    return snap.data()?['accounts'] as String?;
  });

  @override
  Future<String> updateAccounts(
    String id,
    String Function(String? remote) merge,
  ) => _guard(
    () => firestore.runTransaction((tx) async {
      final ref = _doc(id);
      final remote = (await tx.get(ref)).data()?['accounts'] as String?;
      final next = merge(remote);
      if (next != remote) {
        tx.set(ref, {
          'accounts': next,
          'updated_at': FieldValue.serverTimestamp(),
        });
      }
      return next;
    }),
  );

  static String _message(String code) => switch (code) {
    'invalid-email' => 'صيغة البريد الإلكتروني غير صحيحة',
    'user-disabled' => 'حساب هذه الصيدلية موقوف',
    'user-not-found' ||
    'wrong-password' ||
    'invalid-credential' => 'البريد الإلكتروني أو كلمة المرور غير صحيحة',
    'too-many-requests' => 'محاولات كثيرة. انتظر قليلًا ثم حاول مجددًا',
    'network-request-failed' => 'لا يوجد اتصال بالإنترنت. الربط يحتاج إنترنت',
    _ => 'تعذر الاتصال بحساب الصيدلية ($code)',
  };
}
