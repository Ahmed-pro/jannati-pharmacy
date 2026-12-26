import 'dart:async';
import 'dart:io';

import 'package:cloud_firestore/cloud_firestore.dart';

import 'remote_store.dart';

/// تطبيق RemoteStore على Firestore باستخدام المعاملات (Transactions)،
/// والتي لا تنجح إلا بعد تأكيد الخادم (لا تعمل من الكاش المحلي).
///
/// كل بيانات الصيدلية تحت pharmacies/{pharmacyId}/records، والمعرّف هو UID
/// حساب الصيدلية: قواعد Firestore لا تسمح لحساب إلا ببياناته.
class FirestoreRemoteStore implements RemoteStore {
  FirestoreRemoteStore(
    this.firestore, {
    required this.pharmacyId,
    this.timeout = const Duration(seconds: 20),
  });

  final FirebaseFirestore firestore;

  /// حساب الصيدلية المسجّل على الجهاز، أو null إن انتهى الدخول.
  final String? Function() pharmacyId;
  final Duration timeout;

  Future<T> _guard<T>(Future<T> Function() op) async {
    try {
      return await op().timeout(timeout);
    } on TimeoutException {
      throw RemoteUnavailableException('انتهت مهلة الاتصال بالخادم');
    } on SocketException catch (e) {
      throw RemoteUnavailableException(e.message);
    } on FirebaseException catch (e) {
      if (remoteUnavailableCodes.contains(e.code)) {
        throw RemoteUnavailableException(e.message ?? e.code);
      }
      rethrow;
    }
  }

  CollectionReference<Map<String, dynamic>> get _records {
    final id = pharmacyId();
    if (id == null) {
      throw const SyncSignedOutException();
    }
    return firestore.collection('pharmacies').doc(id).collection('records');
  }

  DocumentReference<Map<String, dynamic>> _ref(String table, String id) =>
      _records.doc('$table:$id');

  static Map<String, Object?> _withMeta(
    String table,
    Map<String, Object?> data,
    String hash,
  ) => {
    ...data,
    '_table': table,
    '_hash': hash,
    '_serverAt': FieldValue.serverTimestamp(),
  };

  @override
  Future<bool> createImmutableBatch(List<RemoteWrite> writes) {
    final batch = firestore.batch();
    for (final w in writes) {
      batch.set(
        _ref(w.collection, w.id),
        _withMeta(w.collection, w.data, w.hash),
      );
    }
    return _guard(() async {
      try {
        await batch.commit();
        return true;
      } on FirebaseException catch (e) {
        // القواعد تمنع استبدال سجل موجود، فتُرفض الدفعة كلها.
        if (e.code == 'permission-denied') return false;
        rethrow;
      }
    });
  }

  @override
  Future<PushResult> createImmutable({
    required String collection,
    required String id,
    required Map<String, Object?> data,
    required String hash,
  }) {
    final ref = _ref(collection, id);
    return _guard(
      () => firestore.runTransaction((tx) async {
        final snap = await tx.get(ref);
        if (snap.exists) {
          final remote = snap.data()!;
          return remote['_hash'] == hash
              ? const PushResult(PushOutcome.alreadyPresent)
              : PushResult(PushOutcome.conflict, remoteData: remote);
        }
        tx.set(ref, _withMeta(collection, data, hash));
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
    final ref = _ref(collection, id);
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
        tx.set(ref, _withMeta(collection, data, hash));
        return const PushResult(PushOutcome.written);
      }),
    );
  }

  @override
  Future<List<RemoteDoc>> pullChanges({PullCursor? after, int limit = 200}) {
    return _guard(() async {
      Query<Map<String, dynamic>> q = _records
          .orderBy('_serverAt')
          .orderBy(FieldPath.documentId);
      if (after != null) {
        final at = Timestamp.fromMicrosecondsSinceEpoch(after.serverMicros);
        // معرّف فارغ = من أول ذلك الوقت (Firestore يرفض معرّفًا فارغًا).
        q = after.id.isEmpty ? q.startAt([at]) : q.startAfter([at, after.id]);
      }
      // من الخادم فقط (لا كاش)، حتى لا نعتبر بيانات قديمة جديدة.
      final snap = await q
          .limit(limit)
          .get(const GetOptions(source: Source.server));
      return [
        for (final d in snap.docs)
          if (d.data()['_serverAt'] is Timestamp)
            RemoteDoc(
              collection: d.data()['_table'] as String,
              id: d.id.substring(d.id.indexOf(':') + 1),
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
