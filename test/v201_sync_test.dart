import 'package:drift/drift.dart' show BooleanExpressionOperators, TableUpdate;
import 'package:flutter_test/flutter_test.dart';
import 'package:pharmaflow/core/clock.dart';
import 'package:pharmaflow/core/errors.dart';
import 'package:pharmaflow/core/ids.dart';
import 'package:pharmaflow/core/money.dart';
import 'package:pharmaflow/data/db/schema_sql.dart';
import 'package:pharmaflow/data/integrity.dart';
import 'package:pharmaflow/data/repo/health_service.dart';
import 'package:pharmaflow/data/repo/medicines_repo.dart';
import 'package:pharmaflow/sync/remote_store.dart';
import 'package:pharmaflow/sync/sync_engine.dart';
import 'package:pharmaflow/sync/sync_pull.dart';

import 'fake_remote.dart';
import 'phase2_helpers.dart';

class _Clock extends Clock {
  _Clock(this.remote);
  final FakeRemoteStore remote;
  int ms = DateTime.now().toUtc().millisecondsSinceEpoch;

  /// دقيقة على الجهاز وعلى الخادم.
  void minute() {
    ms += 60 * 1000;
    remote.serverClock += 60 * 1000 * 1000;
  }

  @override
  int nowMs() => ms;
}

class _Device {
  _Device(this.env, this.engine);
  final Env env;
  final SyncEngine engine;

  static Future<_Device> create(FakeRemoteStore remote, Clock clock) async {
    final env = await Env.create();
    return _Device(env, SyncEngine(env.db, remote, clock: clock));
  }

  Future<int> count(String from) async =>
      (await env.db.customSelect('SELECT COUNT(*) AS n FROM $from').getSingle())
          .read<int>('n');

  Future<int> get open => count('sync_conflicts WHERE resolved_at IS NULL');

  Future<void> sync() async =>
      expect((await engine.syncAll()).status, SyncRunStatus.completed);
}

void main() {
  late FakeRemoteStore remote;
  late _Clock clock;
  late _Device a;
  late _Device b;

  setUp(() async {
    remote = FakeRemoteStore();
    clock = _Clock(remote);
    a = await _Device.create(remote, clock);
    b = await _Device.create(remote, clock);
  });
  tearDown(() async {
    await a.env.db.close();
    await b.env.db.close();
  });

  Future<int> readsOf(_Device d) async {
    clock.minute();
    final before = remote.reads;
    await d.sync();
    return remote.reads - before;
  }

  group('استهلاك القراءات', () {
    test('بعد أول رفع: إعادة قراءة واحدة، ثم قراءة واحدة كل دقيقة', () async {
      for (var i = 0; i < 100; i++) {
        final m = await a.env.medicine('دواء $i');
        await a.env.opening(m, 5);
      }
      await a.sync();
      await b.sync();
      expect(remote.docs.length, 300);
      for (final d in [a, b]) {
        expect(await readsOf(d), greaterThan(200)); // إعادة القراءة للأمان
        for (var i = 0; i < 5; i++) {
          expect(await readsOf(d), 1);
        }
      }

      // بيعة جديدة تصل، وتُعاد قراءتها مرة واحدة، ثم ترجع قراءة واحدة.
      final m = (await a.env.meds.searchStock('دواء 7')).first.medicine.id;
      await a.env.sales.post(a.env.ctx, a.env.sale(newId(), [(m, 1, '10')]));
      await a.sync();
      expect(await readsOf(b), lessThan(10));
      expect(await b.count('sales_invoices'), 1);
      expect(await readsOf(b), lessThan(10));
      expect(await readsOf(b), 1);
    });

    test('سجل تأخر ظهوره على الخادم بوقت أقدم من الموضع لا يضيع', () async {
      final m = await a.env.medicine('Panadol');
      await a.env.opening(m, 5);
      await a.sync();
      // حركة المخزون محفوظة على الخادم لكنها لم تظهر بعد.
      final key = remote.docs.keys.firstWhere(
        (k) => k.startsWith('stock_movements/'),
      );
      final late = remote.docs.remove(key)!;
      remote.serverClock += 1000;
      remote.docs.values.last['_serverAt'] = remote.serverClock;
      await b.sync();
      expect((await b.env.meds.stockOf(m)).totalQty, 0);
      remote.docs[key] = late;
      clock.minute();
      await b.sync();
      expect((await b.env.meds.stockOf(m)).totalQty, 5);
      expect(await readsOf(b), 1);
    });

    test('سحبتان متقاربتان لا تعتبران الموضع مؤكدًا قبل مرور الوقت', () async {
      await a.env.medicine('Panadol');
      await a.sync();
      await b.sync();
      await b.sync(); // بعد لحظات
      expect(await b.env.db.getSetting(SyncPuller.settledKey), isNull);
      clock.minute();
      await b.sync();
      expect(
        await b.env.db.getSetting(SyncPuller.settledKey),
        await b.env.db.getSetting(SyncPuller.cursorKey),
      );
    });

    test(
      'جهاز محدّث من نسخة قديمة: موضعه بلا وقت، فيُعاد مرة ثم يهدأ',
      () async {
        await a.env.medicine('Panadol');
        await a.sync();
        await b.sync();
        await b.env.db.customStatement(
          "DELETE FROM app_settings WHERE key IN "
          "('${SyncPuller.movedKey}', '${SyncPuller.settledKey}')",
        );
        await b.sync();
        clock.minute();
        await b.sync();
        expect(await readsOf(b), 1);
      },
    );

    test('سجل ينتظر أصله لا يكرر سطرًا كل دقيقة', () async {
      final m = await a.env.medicine('Panadol');
      await a.env.opening(m, 5);
      await a.sync();
      final key = remote.docs.keys.firstWhere((k) => k.startsWith('batches/'));
      final batch = remote.docs.remove(key)!;
      await b.sync();
      final rows = await b.count('sync_conflicts');
      for (var i = 0; i < 4; i++) {
        clock.minute();
        await b.sync();
      }
      expect(await b.count('sync_conflicts'), rows);
      expect(await b.open, 1);
      remote.docs[key] = {...batch, '_serverAt': remote.serverClock += 1000};
      await b.sync();
      expect(await b.open, 0);
      expect((await b.env.meds.stockOf(m)).totalQty, 5);
    });
  });

  group('نفس الباركود على جهازين', () {
    /// كل جهاز سجّل الدواء لحاله، بكمية وبيعة، قبل المزامنة.
    Future<(String, String)> twice() async {
      final ids = <String>[];
      for (final (d, qty) in [(a, 10), (b, 7)]) {
        final m = await d.env.medicine('Panadol ${ids.length}', barcode: '111');
        await d.env.opening(m, qty);
        await d.env.sales.post(d.env.ctx, d.env.sale(newId(), [(m, 2, '10')]));
        ids.add(m);
      }
      return (ids[0], ids[1]);
    }

    Future<void> expectAll(String ma, String mb) async {
      for (final d in [a, b]) {
        expect(await d.open, 0);
        expect(await d.count('medicines'), 2);
        expect(await d.count('sales_invoice_lines'), 2);
        expect((await d.env.meds.stockOf(ma)).totalQty, 8);
        expect((await d.env.meds.stockOf(mb)).totalQty, 5);
        expect(await d.env.cashBalance(), Money.parse('40'));
        expect((await checkIntegrity(d.env.db)).ok, isTrue);
      }
    }

    test('يصل الاثنان للجهازين بالكمية والمبيعات بلا تعارض', () async {
      final (ma, mb) = await twice();
      await a.sync();
      await b.sync();
      await a.sync();
      await expectAll(ma, mb);
      for (final d in [a, b]) {
        // المسح يعرض الاثنين، وفحص المخزون يذكرهما.
        expect(await d.env.meds.findByBarcode('111'), hasLength(2));
        final h = await HealthService(d.env.db).check();
        expect(h.sameBarcode.map((m) => m.id).toSet(), {ma, mb});
        expect(h.ok, isFalse);
      }
    });

    test('تعديل السعر مسموح، وتصحيح الباركود يصل للجهاز الثاني', () async {
      final (ma, mb) = await twice();
      await a.sync();
      await b.sync();
      await a.sync();
      Future<void> save(_Device d, String id, String code, int price) async {
        final m = await d.env.meds.get(id);
        await d.env.meds.update(
          d.env.ctx,
          id,
          m.rev,
          MedicineInput(
            tradeName: m.tradeName,
            barcode: code,
            purchasePrice: Money(m.purchasePrice),
            salePrice: Money(price),
          ),
        );
      }

      await save(a, ma, '111', 1100);
      await save(a, mb, '222', 1000);
      // باركود دواء آخر على نفس الجهاز ما زال ممنوعًا.
      await expectLater(
        save(a, mb, '111', 1000),
        throwsA(isA<BusinessException>()),
      );
      await expectLater(
        a.env.medicine('ثالث', barcode: '111'),
        throwsA(isA<BusinessException>()),
      );
      await a.sync();
      await b.sync();
      expect((await b.env.meds.get(ma)).salePrice, 1100);
      expect((await b.env.meds.findByBarcode('111')).single.id, ma);
      expect((await b.env.meds.findByBarcode('222')).single.id, mb);
      expect((await HealthService(b.env.db).check()).sameBarcode, isEmpty);
    });

    test('أرشفة واحد منهما تنهي التكرار، وإرجاعه ممنوع', () async {
      final (ma, mb) = await twice();
      await a.sync();
      await b.sync();
      await a.sync();
      var m = await a.env.meds.get(mb);
      await a.env.meds.setArchived(a.env.ctx, mb, m.rev, true);
      expect((await a.env.meds.findByBarcode('111')).single.id, ma);
      m = await a.env.meds.get(mb);
      await expectLater(
        a.env.meds.setArchived(a.env.ctx, mb, m.rev, false),
        throwsA(isA<BusinessException>()),
      );
    });

    test('جهاز علق على نسخة قديمة يكمل وحده بعد التحديث', () async {
      // قبل 2.0.1: فهرس فريد يرفض الدواء الوارد.
      for (final d in [a, b]) {
        await d.env.db.customStatement('DROP INDEX ix_medicines_barcode');
        await d.env.db.customStatement(
          'CREATE UNIQUE INDEX ux_medicines_barcode ON medicines(barcode) '
          'WHERE barcode IS NOT NULL AND archived = 0',
        );
      }
      final (ma, mb) = await twice();
      await a.sync();
      await b.sync();
      await a.sync();
      expect(await a.open, greaterThan(0));
      expect(await b.open, greaterThan(0));
      expect(await a.count('medicines'), 1);

      // التحديث: ما يُنفَّذ عند فتح القاعدة.
      for (final d in [a, b]) {
        for (final stmt in barcodeStatements) {
          await d.env.db.customStatement(stmt);
        }
        d.env.db.notifyUpdates({const TableUpdate('medicines')});
        clock.minute();
        await d.sync();
      }
      await expectAll(ma, mb);
    });

    test('زر إعادة المحاولة لسجل مرفوض', () async {
      final m = await a.env.medicine('Panadol', barcode: '111');
      await a.env.opening(m, 5);
      await a.sync();
      await b.env.db.customStatement(
        "CREATE TRIGGER refuse BEFORE INSERT ON medicines "
        "BEGIN SELECT RAISE(ABORT, 'NEW_RULE'); END",
      );
      await b.sync();
      final c =
          await (b.env.db.select(b.env.db.syncConflicts)..where(
                (t) =>
                    t.resolvedAt.isNull() & t.entityTable.equals('medicines'),
              ))
              .getSingle();
      expect(c.localPayload, startsWith(rejectedMarker));
      final p = b.engine.puller;
      await expectLater(
        p.retryRejected(b.env.ctx, c.id),
        throwsA(isA<BusinessException>()),
      );
      expect(await b.open, greaterThan(0));
      await b.env.db.customStatement('DROP TRIGGER refuse');
      await p.retryRejected(b.env.ctx, c.id);
      expect(await b.open, 0);
      expect((await b.env.meds.stockOf(m)).totalQty, 5);
    });
  });

  test('مواضع السحب تُمحى مع باقي مواضع المزامنة', () {
    for (final k in [
      SyncPuller.cursorKey,
      SyncPuller.movedKey,
      SyncPuller.settledKey,
    ]) {
      expect(k, startsWith('pull_cursor:'));
    }
    expect(PullCursor.decode('12|a')!.encode(), '12|a');
  });
}
