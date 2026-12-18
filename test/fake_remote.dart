import 'package:pharmaflow/sync/remote_store.dart';

/// خادم وهمي في الذاكرة يحاكي سلوك FirestoreRemoteStore بالضبط،
/// مع إمكانية محاكاة انقطاع الإنترنت.
class FakeRemoteStore implements RemoteStore {
  final docs = <String, Map<String, Object?>>{};
  bool online = true;
  int writes = 0;

  /// محاكاة: الخادم يحفظ ثم ينقطع الاتصال قبل وصول التأكيد للجهاز.
  bool dropAckAfterWrite = false;

  void _check() {
    if (!online) throw RemoteUnavailableException('لا يوجد اتصال');
  }

  void _write(String key, Map<String, Object?> data, String hash) {
    docs[key] = {...data, '_hash': hash};
    writes++;
    if (dropAckAfterWrite) {
      dropAckAfterWrite = false;
      throw RemoteUnavailableException('انقطع الاتصال قبل التأكيد');
    }
  }

  @override
  Future<PushResult> createImmutable({
    required String collection,
    required String id,
    required Map<String, Object?> data,
    required String hash,
  }) async {
    _check();
    final key = '$collection/$id';
    final existing = docs[key];
    if (existing != null) {
      return existing['_hash'] == hash
          ? const PushResult(PushOutcome.alreadyPresent)
          : PushResult(PushOutcome.conflict, remoteData: existing);
    }
    _write(key, data, hash);
    return const PushResult(PushOutcome.written);
  }

  @override
  Future<PushResult> pushMaster({
    required String collection,
    required String id,
    required Map<String, Object?> data,
    required String hash,
    required int baseRev,
  }) async {
    _check();
    final key = '$collection/$id';
    final existing = docs[key];
    if (existing != null && existing['_hash'] == hash) {
      return const PushResult(PushOutcome.alreadyPresent);
    }
    final remoteRev = (existing?['rev'] as int?) ?? 0;
    if (remoteRev != baseRev) {
      return PushResult(PushOutcome.conflict, remoteData: existing);
    }
    _write(key, data, hash);
    return const PushResult(PushOutcome.written);
  }
}
