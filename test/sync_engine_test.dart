import 'package:flutter_test/flutter_test.dart';
import 'package:pharmaflow/data/db/database.dart';
import 'package:pharmaflow/sync/remote_store.dart';
import 'package:pharmaflow/sync/sync_engine.dart';

import 'fake_remote.dart';
import 'helpers.dart';

void main() {
  late AppDatabase db;
  late FakeRemoteStore remote;
  late SyncEngine engine;

  setUp(() {
    db = memoryDb();
    remote = FakeRemoteStore();
    engine = SyncEngine(db, remote);
  });
  tearDown(() => db.close());

  Future<int> pendingCount() async =>
      (await outbox(db)).where((e) => e.status == 'pending').length;

  test(
    'دون إنترنت: العمليات محفوظة محليًا وتبقى في الطابور مع سجل الخطأ',
    () async {
      remote.online = false;
      final ctx = await localCtx(db);
      final med = await addMedicine(db, ctx);
      final b = await addBatch(db, ctx, med);
      await addMovement(db, ctx, med, b, 'purchase', 20);
      await addMovement(db, ctx, med, b, 'sale', -4);

      final r = await engine.pushPending();
      expect(r.status, SyncRunStatus.offline);
      expect(await db.batchQty(b), 16); // البيع يعمل دون إنترنت
      expect(await pendingCount(), 4);
      expect(remote.docs, isEmpty);
      final first = (await outbox(db)).first;
      expect(first.attempts, 1);
      expect(first.lastError, contains('غير متصل'));
      expect(await db.select(db.syncErrors).get(), hasLength(1));
    },
  );

  test('عند عودة الإنترنت: رفع كل شيء بالترتيب ثم تعليمه متزامنًا', () async {
    remote.online = false;
    final ctx = await localCtx(db);
    final med = await addMedicine(db, ctx);
    final b = await addBatch(db, ctx, med);
    await addMovement(db, ctx, med, b, 'purchase', 20);
    await engine.pushPending();

    remote.online = true;
    final r = await engine.pushPending();
    expect(r.status, SyncRunStatus.completed);
    expect(r.pushed, 3);
    expect(await pendingCount(), 0);
    expect(remote.docs.keys, containsAll(['medicines/$med', 'batches/$b']));
    // البيانات المحلية لا تُحذف بعد الرفع
    expect(await db.select(db.stockMovements).get(), hasLength(1));
    expect(await db.getSetting('last_sync_ok_at'), isNotNull);
  });

  test('إعادة المزامنة لا تكرر أي عملية', () async {
    final ctx = await localCtx(db);
    final med = await addMedicine(db, ctx);
    final b = await addBatch(db, ctx, med);
    await addMovement(db, ctx, med, b, 'purchase', 1);
    await engine.pushPending();
    final writes = remote.writes;
    await engine.pushPending();
    await engine.pushPending();
    expect(remote.writes, writes);
    expect(remote.docs, hasLength(3));
  });

  test('انقطاع بعد الحفظ وقبل التأكيد: لا تكرار عند الإعادة', () async {
    final ctx = await localCtx(db);
    final med = await addMedicine(db, ctx, name: 'دواء');
    remote.dropAckAfterWrite = true;
    final r1 = await engine.pushPending();
    expect(r1.status, SyncRunStatus.offline);
    expect(await pendingCount(), 1); // لم يُعلَّم متزامنًا دون تأكيد
    expect(remote.docs, hasLength(1)); // لكنه وصل فعليًا للخادم

    final r2 = await engine.pushPending();
    expect(r2.status, SyncRunStatus.completed);
    expect(remote.writes, 1); // لم يُكتب مرة ثانية
    expect(await pendingCount(), 0);
    expect(remote.docs['medicines/$med']!['trade_name'], 'دواء');
  });

  test('سجل ثابت موجود على الخادم بمحتوى مختلف ⇒ تعارض، بلا استبدال', () async {
    final ctx = await localCtx(db);
    final med = await addMedicine(db, ctx);
    final b = await addBatch(db, ctx, med);
    final mv = await addMovement(db, ctx, med, b, 'purchase', 5);
    remote.docs['stock_movements/$mv'] = {'qty_delta': 999, '_hash': 'x'};

    final r = await engine.pushPending();
    expect(r.conflicts, 1);
    expect(remote.docs['stock_movements/$mv']!['qty_delta'], 999);
    final conflicts = await db.select(db.syncConflicts).get();
    expect(conflicts.single.entityId, mv);
    expect(conflicts.single.localPayload, contains('"qty_delta":5'));
    final e = (await outbox(db)).firstWhere((e) => e.entityId == mv);
    expect(e.status, 'conflict');
  });

  test('تعديل صنف من جهازين ⇒ تعارض محفوظ، لا استبدال عشوائي', () async {
    final ctx = await localCtx(db);
    final med = await addMedicine(db, ctx, sale: 1500);
    await engine.pushPending();
    expect(remote.docs['medicines/$med']!['rev'], 1);

    // جهاز آخر عدّل السعر وأصبح rev=2 على الخادم
    remote.docs['medicines/$med'] = {
      ...remote.docs['medicines/$med']!,
      'sale_price': 1800,
      'rev': 2,
      '_hash': 'other-device-edit',
    };
    // وهذا الجهاز عدّل السعر أيضًا دون إنترنت
    await db.customStatement(
      'UPDATE medicines SET sale_price = 1700, rev = 2 WHERE id = ?',
      [med],
    );

    final r = await engine.pushPending();
    expect(r.conflicts, 1);
    expect(remote.docs['medicines/$med']!['sale_price'], 1800); // لم يُستبدل
    final c = await db.select(db.syncConflicts).getSingle();
    expect(c.localPayload, contains('1700'));
    expect(c.remotePayload, contains('1800'));
  });

  test('عدة تعديلات محلية لصنف واحد تُرفع كنسخة أخيرة واحدة', () async {
    final ctx = await localCtx(db);
    final med = await addMedicine(db, ctx);
    await engine.pushPending();
    for (var rev = 2; rev <= 4; rev++) {
      await db.customStatement(
        'UPDATE medicines SET sale_price = ?, rev = ? WHERE id = ?',
        [1000 + rev, rev, med],
      );
    }
    final w = remote.writes;
    final r = await engine.pushPending();
    expect(r.status, SyncRunStatus.completed);
    expect(remote.writes, w + 1);
    expect(remote.docs['medicines/$med']!['sale_price'], 1004);
    expect(await pendingCount(), 0);
    final st = await db.select(db.syncState).getSingle();
    expect(st.syncedRev, 4);
  });

  test('الترتيب محفوظ: الأصل يُرفع قبل الحركات المرتبطة به', () async {
    final ctx = await localCtx(db);
    final med = await addMedicine(db, ctx);
    final b = await addBatch(db, ctx, med);
    await addMovement(db, ctx, med, b, 'purchase', 1);
    final order = <String>[];
    final tracking = _OrderTracking(remote, order);
    await SyncEngine(db, tracking).pushPending();
    expect(order, ['medicines', 'batches', 'stock_movements']);
  });

  test('تشغيل متزامن للمزامنة مرتين لا يسبب رفعًا مزدوجًا', () async {
    final ctx = await localCtx(db);
    await addMedicine(db, ctx);
    final results = await Future.wait([
      engine.pushPending(),
      engine.pushPending(),
    ]);
    expect(
      results.map((r) => r.status),
      containsAll([SyncRunStatus.completed, SyncRunStatus.busy]),
    );
    expect(remote.writes, 1);
  });

  test('حالة الطابور قابلة للاستعلام للواجهة', () async {
    final ctx = await localCtx(db);
    await addMedicine(db, ctx);
    final pending = await (db.select(
      db.syncOutbox,
    )..where((t) => t.status.equals('pending'))).get();
    expect(pending, hasLength(1));
  });
}

class _OrderTracking extends FakeRemoteStore {
  _OrderTracking(this.inner, this.order);
  final FakeRemoteStore inner;
  final List<String> order;

  @override
  Future<bool> createImmutableBatch(List<RemoteWrite> writes) {
    order.addAll(writes.map((w) => w.collection));
    return inner.createImmutableBatch(writes);
  }

  @override
  Future<PushResult> createImmutable({
    required String collection,
    required String id,
    required Map<String, Object?> data,
    required String hash,
  }) {
    order.add(collection);
    return inner.createImmutable(
      collection: collection,
      id: id,
      data: data,
      hash: hash,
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
    order.add(collection);
    return inner.pushMaster(
      collection: collection,
      id: id,
      data: data,
      hash: hash,
      baseRev: baseRev,
    );
  }
}
