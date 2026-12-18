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

  /// ساعة الخادم (ميكروثانية) تزيد مع كل كتابة.
  int serverClock = 1000000;

  void _write(String key, Map<String, Object?> data, String hash) {
    serverClock += 1000;
    docs[key] = {...data, '_hash': hash, '_serverAt': serverClock};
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

  int pulls = 0;

  @override
  Future<List<RemoteDoc>> pullChanges({
    required String collection,
    PullCursor? after,
    int limit = 200,
  }) async {
    _check();
    pulls++;
    final list = <RemoteDoc>[];
    for (final e in docs.entries) {
      if (!e.key.startsWith('$collection/')) continue;
      final id = e.key.substring(collection.length + 1);
      final c = PullCursor(e.value['_serverAt']! as int, id);
      if (after != null && !c.isAfter(after)) continue;
      final data = Map<String, Object?>.from(e.value)..remove('_serverAt');
      list.add(RemoteDoc(id: id, data: data, cursor: c));
    }
    list.sort((a, b) => a.cursor.isAfter(b.cursor) ? 1 : -1);
    return list.take(limit).toList();
  }
}
