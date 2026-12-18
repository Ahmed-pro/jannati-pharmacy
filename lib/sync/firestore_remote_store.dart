import 'dart:async';
import 'dart:io';

import 'package:cloud_firestore/cloud_firestore.dart';

import 'remote_store.dart';

/// تطبيق RemoteStore على Firestore باستخدام المعاملات (Transactions)،
/// والتي لا تنجح إلا بعد تأكيد الخادم (لا تعمل من الكاش المحلي).
class FirestoreRemoteStore implements RemoteStore {
  FirestoreRemoteStore(
    this.firestore, {
    required this.uploaderUid,
    this.timeout = const Duration(seconds: 20),
  });

  final FirebaseFirestore firestore;

  /// المستخدم المسجّل حاليًا (يُختم على كل رفع كـ _uploaded_by).
  final String? Function() uploaderUid;
  final Duration timeout;

  static const _unavailableCodes = {
    'unavailable',
    'deadline-exceeded',
    'network-request-failed',
  };

  Future<T> _guard<T>(Future<T> Function() op) async {
    try {
      return await op().timeout(timeout);
    } on TimeoutException {
      throw RemoteUnavailableException('انتهت مهلة الاتصال بالخادم');
    } on SocketException catch (e) {
      throw RemoteUnavailableException(e.message);
    } on FirebaseException catch (e) {
      if (_unavailableCodes.contains(e.code)) {
        throw RemoteUnavailableException(e.message ?? e.code);
      }
      rethrow;
    }
  }

  Map<String, Object?> _withMeta(Map<String, Object?> data, String hash) {
    final uid = uploaderUid();
    if (uid == null) {
      throw StateError('لا يوجد مستخدم مسجّل لرفع البيانات');
    }
    return {
      ...data,
      '_hash': hash,
      '_uploaded_by': uid,
      '_serverAt': FieldValue.serverTimestamp(),
    };
  }

  @override
  Future<PushResult> createImmutable({
    required String collection,
    required String id,
    required Map<String, Object?> data,
    required String hash,
  }) {
    final ref = firestore.collection(collection).doc(id);
    return _guard(
      () => firestore.runTransaction((tx) async {
        final snap = await tx.get(ref);
        if (snap.exists) {
          final remote = snap.data()!;
          return remote['_hash'] == hash
              ? const PushResult(PushOutcome.alreadyPresent)
              : PushResult(PushOutcome.conflict, remoteData: remote);
        }
        tx.set(ref, _withMeta(data, hash));
        return const PushResult(PushOutcome.written);
      }),
    );
  }

  @override
  Future<PushResult> pushMaster({
    required String collection,
    required String id,
    required Map<String, Object?> data,
    required String hash,
    required int baseRev,
  }) {
    final ref = firestore.collection(collection).doc(id);
    return _guard(
      () => firestore.runTransaction((tx) async {
        final snap = await tx.get(ref);
        final remote = snap.data();
        final remoteRev = (remote?['rev'] as num?)?.toInt() ?? 0;
        if (remote != null && remote['_hash'] == hash) {
          return const PushResult(PushOutcome.alreadyPresent);
        }
        if (remoteRev != baseRev) {
          return PushResult(PushOutcome.conflict, remoteData: remote);
        }
        tx.set(ref, _withMeta(data, hash));
        return const PushResult(PushOutcome.written);
      }),
    );
  }
}
