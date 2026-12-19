import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';

import '../sync/remote_store.dart';
import 'auth_gateway.dart';

class FirebaseAuthGateway implements AuthGateway {
  FirebaseAuthGateway(this.auth, this.firestore);

  final FirebaseAuth auth;
  final FirebaseFirestore firestore;

  @override
  String? get currentUid => auth.currentUser?.uid;

  @override
  Future<String> signIn(String email, String password) async {
    try {
      final cred = await auth
          .signInWithEmailAndPassword(email: email, password: password)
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
  Future<MemberProfile?> fetchMember(String uid) async {
    try {
      final snap = await firestore
          .collection('members')
          .doc(uid)
          .get(const GetOptions(source: Source.server))
          .timeout(const Duration(seconds: 20));
      final d = snap.data();
      if (d == null) return null;
      return MemberProfile(
        uid: uid,
        email: (d['email'] as String?) ?? auth.currentUser?.email ?? '',
        displayName: (d['display_name'] as String?) ?? '',
        role: (d['role'] as String?) ?? 'cashier',
        active: d['active'] == true,
        permissions: d['permissions'] is List
            ? (d['permissions'] as List).join(',')
            : null,
      );
    } on TimeoutException {
      throw RemoteUnavailableException('انتهت المهلة');
    } on FirebaseException catch (e) {
      if (e.code == 'unavailable' || e.code == 'deadline-exceeded') {
        throw RemoteUnavailableException(e.message ?? e.code);
      }
      if (e.code == 'permission-denied') return null;
      rethrow;
    }
  }

  @override
  Future<void> signOut() => auth.signOut();

  static String _message(String code) => switch (code) {
    'invalid-email' => 'صيغة البريد الإلكتروني غير صحيحة',
    'user-disabled' => 'هذا الحساب موقوف',
    'user-not-found' ||
    'wrong-password' ||
    'invalid-credential' => 'البريد الإلكتروني أو كلمة المرور غير صحيحة',
    'too-many-requests' => 'محاولات كثيرة. انتظر قليلًا ثم حاول مجددًا',
    'network-request-failed' =>
      'لا يوجد اتصال بالإنترنت. أول تسجيل دخول يحتاج إنترنت',
    _ => 'تعذر تسجيل الدخول ($code)',
  };
}
