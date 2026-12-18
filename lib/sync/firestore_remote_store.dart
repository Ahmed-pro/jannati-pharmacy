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

  @override
  Future<List<RemoteDoc>> pullChanges({
    required String collection,
    PullCursor? after,
    int limit = 200,
  }) {
    return _guard(() async {
      Query<Map<String, dynamic>> q = firestore
          .collection(collection)
          .orderBy('_serverAt')
          .orderBy(FieldPath.documentId);
      if (after != null) {
        q = q.startAfter([
          Timestamp.fromMicrosecondsSinceEpoch(after.serverMicros),
          after.id,
        ]);
      }
      // من الخادم فقط (لا كاش)، حتى لا نعتبر بيانات قديمة جديدة.
      final snap = await q
          .limit(limit)
          .get(const GetOptions(source: Source.server));
      return [
        for (final d in snap.docs)
          if (d.data()['_serverAt'] is Timestamp)
            RemoteDoc(
              id: d.id,
              data: _plain(d.data()),
              cursor: PullCursor(
                (d.data()['_serverAt'] as Timestamp).microsecondsSinceEpoch,
                d.id,
              ),
            ),
      ];
    });
  }

  /// تحويل قيم Firestore لقيم SQLite (الأرقام كما هي، Timestamp يُحذف).
  static Map<String, Object?> _plain(Map<String, dynamic> m) => {
    for (final e in m.entries)
      if (e.value is! Timestamp && e.value is! FieldValue)
        e.key:
            e.value is double &&
                (e.value as double) == (e.value as double).truncate()
            ? (e.value as double).toInt()
            : e.value,
  };
}
