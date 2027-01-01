import 'package:flutter_test/flutter_test.dart';
import 'package:pharmaflow/core/ids.dart';
import 'package:pharmaflow/core/money.dart';
import 'package:pharmaflow/core/units.dart';
import 'package:pharmaflow/data/integrity.dart';
import 'package:pharmaflow/data/repo/medicines_repo.dart';
import 'package:pharmaflow/data/repo/purchases_service.dart';
import 'package:pharmaflow/data/repo/sales_service.dart';
import 'package:pharmaflow/data/repo/suppliers_repo.dart';
import 'package:pharmaflow/sync/remote_store.dart';
import 'package:pharmaflow/sync/conflict_diff.dart';
import 'package:pharmaflow/sync/sync_engine.dart';
import 'package:pharmaflow/sync/sync_pull.dart';

import 'fake_remote.dart';
import 'phase2_helpers.dart';

/// جهازان (قاعدتان محليتان منفصلتان) يتشاركان نفس الخادم.
class Device {
  Device._(this.env, this.engine);
  static Future<Device> create(FakeRemoteStore remote) async {
    final env = await Env.create();
    return Device._(env, SyncEngine(env.db, remote));
  }

  final Env env;
  final SyncEngine engine;

  Future<SyncRunResult> sync() => engine.syncAll();

  Future<int> count(String table) async =>
      (await env.db
              .customSelect('SELECT COUNT(*) AS n FROM $table')
              .getSingle())
          .read<int>('n');

  Future<int> stock(String med) async => (await env.meds.stockOf(med)).totalQty;
}

void main() {
  late FakeRemoteStore remote;
  late Device a;
  late Device b;

  setUp(() async {
    remote = FakeRemoteStore();
    a = await Device.create(remote);
    b = await Device.create(remote);
  });
  tearDown(() async {
    await a.env.db.close();
    await b.env.db.close();
  });

  /// الجهاز A: مورد + صنف + شراء 10 حبات، ثم مزامنة.
  Future<String> seed() async {
    final e = a.env;
    final s = await e.suppliers.create(
      e.ctx,
      const SupplierInput(name: 'مورد'),
    );
    final med = await e.meds.create(
      e.ctx,
      MedicineInput(
        tradeName: 'Panadol',
        purchasePrice: Money.parse('5'),
        salePrice: Money.parse('10'),
        supplierId: s,
      ),
    );
    await e.purchases.post(
      e.ctx,
      PurchaseDraft(
        supplierId: s,
        invoiceDate: '2026-12-01',
        lines: [
          PurchaseLineInput(
            medicineId: med,
            batchNo: 'L1',
            expiryInput: '12/2099',
            qty: 10,
            unitCost: Money.parse('5'),
          ),
        ],
      ),
    );
    expect((await a.sync()).status, SyncRunStatus.completed);
    return med;
  }

  test('تعديل فاتورة شراء على جهاز يصل للثاني بنفس الكميات والديون', () async {
    final med = await seed();
    await b.sync();
    // بيع على B وصل إلى A قبل التعديل، وبيع آخر بعده دون إنترنت.
    await b.env.sales.post(b.env.ctx, b.env.sale(newId(), [(med, 2, '10')]));
    await b.sync();
    await a.sync();
    await b.env.sales.post(b.env.ctx, b.env.sale(newId(), [(med, 1, '10')]));
    final p = a.env.purchases;
    final old = (await p.watchAll().first).single.invoice;
    final line = (await p.editLines(old.id)).single;
    expect(line.used, 2);
    await p.edit(
      a.env.ctx,
      old.id,
      PurchaseDraft(
        supplierId: old.supplierId,
        invoiceDate: old.invoiceDate,
        lines: [
          PurchaseLineInput(
            medicineId: med,
            batchNo: 'L1',
            expiryInput: '12/2099',
            qty: 12,
            unitCost: Money.parse('5'),
            batchId: line.batch.batchId,
          ),
        ],
      ),
    );
    await a.sync();
    await b.sync();
    await a.sync();
    for (final d in [a, b]) {
      expect(await d.stock(med), 9);
      expect(await d.env.suppliers.balance(old.supplierId), Money.parse('60'));
      expect(await d.env.purchases.watchAll().first, hasLength(1));
      expect(await d.count('sync_conflicts WHERE resolved_at IS NULL'), 0);
      expect(await d.env.db.integrityProblems(), isEmpty);
    }
  });

  test(
    'تعديل فاتورة بيع على جهاز يصل للثاني، وتعديلها من الجهازين معًا',
    () async {
      final med = await seed();
      await b.sync();
      final id = newId();
      await a.env.sales.post(a.env.ctx, a.env.sale(id, [(med, 4, '10')]));
      await a.sync();
      await b.sync();

      Future<SaleResult> edit(dynamic d, String from, int qty) async {
        final c = await (d.env.sales as SalesService).editCart(from);
        c.setQty(c.lines.single.key, qty);
        final l = c.lines.single;
        return (d.env.sales as SalesService).edit(
          d.env.ctx,
          from,
          SaleRequest(
            id: c.id,
            lines: [
              SaleLineRequest(
                medicineId: med,
                qty: qty,
                unitPrice: l.unitPrice,
                saleUnit: l.unit,
                factor: l.factor,
                priceKey: l.priceKey,
              ),
            ],
            method: 'cash',
          ),
        );
      }

      // B يعدّل فاتورة سجّلها A.
      final r = await edit(b, id, 1);
      await b.sync();
      await a.sync();
      for (final d in [a, b]) {
        expect(await d.stock(med), 9);
        expect(await d.env.cashBalance(), Money.parse('10'));
        final (f, t) = dayRangeMs(DateTime.now());
        final list = await d.env.sales.watchBetween(f, t).first;
        expect(list.single.invoice.id, r.invoiceId);
        expect(await d.count('sync_conflicts WHERE resolved_at IS NULL'), 0);
        expect(await d.env.db.integrityProblems(), isEmpty);
      }

      // الجهازان عدّلا نفس الفاتورة قبل المزامنة: رقمان مختلفان، ولا يتوقف
      // أي جهاز عن المزامنة.
      final ra = await edit(a, r.invoiceId, 2);
      final rb = await edit(b, r.invoiceId, 3);
      expect(ra.invoiceNo, isNot(rb.invoiceNo));
      await a.sync();
      await b.sync();
      await a.sync();
      for (final d in [a, b]) {
        expect(await d.count('sales_invoices'), 4);
        expect(await d.count("sync_outbox WHERE status = 'pending'"), 0);
      }
      expect(await a.stock(med), await b.stock(med));
    },
  );

  test(
    'بيع على جهازين دون إنترنت: كل العمليات تصل للجهازين بلا تكرار',
    () async {
      final med = await seed();
      await b.sync();
      expect(await b.stock(med), 10);
      // ما وصل من A لا يُعاد رفعه من B.
      expect(await b.count("sync_outbox WHERE status = 'pending'"), 0);

      remote.online = false;
      await a.env.sales.post(a.env.ctx, a.env.sale(newId(), [(med, 4, '10')]));
      await b.env.sales.post(
        b.env.ctx,
        b.env.sale(
          newId(),
          [(med, 3, '10')],
          method: 'palpay',
          confirmed: true,
        ),
      );
      expect((await a.sync()).status, SyncRunStatus.offline);
      remote.online = true;

      await a.sync();
      final rb = await b.sync();
      expect(rb.pulled, greaterThan(0));
      await a.sync();

      for (final d in [a, b]) {
        expect(await d.stock(med), 3);
        expect(await d.count('sales_invoices'), 2);
        expect(await d.count('stock_movements'), 3);
        expect(await d.env.cashBalance(), Money.parse('40'));
        expect(await d.env.electronicBalance(), Money.parse('30'));
        expect(await d.env.db.integrityProblems(), isEmpty);
      }
      // أرقام الفواتير مختلفة (بادئة كل جهاز).
      final nos = (await a.env.db.select(a.env.db.salesInvoices).get())
          .map((i) => i.invoiceNo)
          .toSet();
      expect(nos, hasLength(2));

      // مزامنة متكررة لا تكرر شيئًا.
      final before = remote.writes;
      await a.sync();
      await b.sync();
      expect(remote.writes, before);
      expect(await a.count('sales_invoices'), 2);
      expect(await b.count('payments'), await a.count('payments'));
    },
  );

  test(
    'بيع آخر علبة على الجهازين: الحركتان محفوظتان وتنبيه رصيد سالب',
    () async {
      final med = await seed();
      await b.sync();
      // الرصيد 10: يبيع A 6 ويبيع B 6 دون اتصال.
      remote.online = false;
      await a.env.sales.post(a.env.ctx, a.env.sale(newId(), [(med, 6, '10')]));
      await b.env.sales.post(b.env.ctx, b.env.sale(newId(), [(med, 6, '10')]));
      remote.online = true;
      await a.sync();
      await b.sync();
      await a.sync();
      for (final d in [a, b]) {
        expect(await d.stock(med), -2);
        expect((await d.env.meds.watchAlertCounts().first).negative, 1);
        expect(await d.count('sales_invoices'), 2);
      }
    },
  );

  test('تقسيم وتصحيح تكلفة وحذف على جهاز يصل للثاني كما هو', () async {
    final med = await seed();
    final keep = await a.env.sales.post(
      a.env.ctx,
      a.env.sale(newId(), [(med, 1, '10')]),
    );
    final gone = await a.env.sales.post(
      a.env.ctx,
      a.env.sale(newId(), [(med, 2, '10')]),
    );
    await a.sync();
    await b.sync();
    await Future<void>.delayed(const Duration(milliseconds: 4));
    await a.env.stock.saveCard(
      a.env.ctx,
      await a.env.meds.get(med),
      MedicineInput(
        tradeName: 'Panadol',
        unit: 'حبة',
        packs: [SaleUnit(name: 'علبة', factor: 10, price: Money.parse('10'))],
        purchasePrice: Money.parse('0.4'),
        salePrice: Money.parse('1'),
      ),
      applyCost: true,
    );
    await a.sync();
    await b.sync();
    expect(await b.stock(med), 70);
    // الحذف على B لفاتورة قبل التقسيم، ثم يصل إلى A.
    await b.env.sales.deleteInvoice(b.env.ctx, gone.invoiceId);
    await b.sync();
    await a.sync();
    for (final d in [a, b]) {
      expect(await d.stock(med), 90);
      expect(
        (await d.env.meds.batches(med)).map((x) => x.unitCost).toSet(),
        contains(Money.parse('0.4')),
      );
      final (from, to) = dayRangeMs(DateTime.now());
      final list = await d.env.sales.watchBetween(from, to).first;
      expect(list.single.invoice.id, keep.invoiceId);
      expect((await checkIntegrity(d.env.db)).ok, isTrue);
    }
    // وحذف الصنف كذلك.
    await a.env.stock.deleteMedicine(a.env.ctx, med);
    await a.sync();
    await b.sync();
    expect(await b.env.meds.searchStock('Panadol'), isEmpty);
    expect(await b.stock(med), 0);
  });

  test('إلغاء نفس الفاتورة على الجهازين: لا يرجع المخزون مرتين', () async {
    final med = await seed();
    final inv = await a.env.sales.post(
      a.env.ctx,
      a.env.sale(newId(), [(med, 2, '10')]),
    );
    await a.sync();
    await b.sync();
    remote.online = false;
    await a.env.sales.voidInvoice(a.env.ctx, inv.invoiceId, 'خطأ');
    await b.env.sales.voidInvoice(b.env.ctx, inv.invoiceId, 'خطأ');
    remote.online = true;
    await a.sync();
    await b.sync();
    await a.sync();
    for (final d in [a, b]) {
      expect(await d.stock(med), 10);
      expect(await d.count('sales_invoice_voids'), 1);
      expect(await d.env.cashBalance(), Money.zero());
    }
    // الإلغاء المكرر مسجل كتعارض للمراجعة، ولم يُطبق.
    expect(
      await a.count('sync_conflicts WHERE resolved_at IS NULL'),
      greaterThan(0),
    );
  });

  test('تعديل نفس الصنف على الجهازين: تعارض يُحل باختيار نسخة', () async {
    final med = await seed();
    await b.sync();
    Future<void> setPrice(Device d, String price) async {
      final m = await d.env.meds.get(med);
      await d.env.meds.update(
        d.env.ctx,
        med,
        m.rev,
        MedicineInput(
          tradeName: m.tradeName,
          purchasePrice: Money(m.purchasePrice),
          salePrice: Money.parse(price),
          supplierId: m.supplierId,
        ),
      );
    }

    remote.online = false;
    await setPrice(a, '11');
    await setPrice(b, '12');
    remote.online = true;
    await a.sync();
    final rb = await b.sync();
    expect(rb.conflicts, greaterThan(0));
    // نسخة B المحلية لم تُستبدل.
    expect((await b.env.meds.get(med)).salePrice, 1200);
    final conflicts = await (b.env.db.select(
      b.env.db.syncConflicts,
    )..where((t) => t.resolvedAt.isNull())).get();
    expect(conflicts, hasLength(1));
    // ما يُعرض للاختيار: اسم الدواء، والسعر هنا وهناك فقط.
    final diff = await conflictDiff(b.env.db, conflicts.single);
    expect(diff.name, (await b.env.meds.get(med)).tradeName);
    expect(diff.fields, [(label: 'سعر البيع', here: '12 ₪', there: '11 ₪')]);

    await b.engine.puller.resolveMasterConflict(
      b.env.ctx,
      conflicts.single.id,
      keepLocal: true,
    );
    await b.sync();
    await a.sync();
    expect((await a.env.meds.get(med)).salePrice, 1200);
    expect((await b.env.meds.get(med)).salePrice, 1200);
    expect(await b.count("sync_outbox WHERE status <> 'synced'"), 0);

    // تعارض جديد يُحل باعتماد نسخة الجهاز الآخر.
    remote.online = false;
    await setPrice(a, '13');
    await setPrice(b, '14');
    remote.online = true;
    await a.sync();
    await b.sync();
    final c2 = await (b.env.db.select(
      b.env.db.syncConflicts,
    )..where((t) => t.resolvedAt.isNull())).getSingle();
    await b.engine.puller.resolveMasterConflict(
      b.env.ctx,
      c2.id,
      keepLocal: false,
    );
    await b.sync();
    await a.sync();
    expect((await a.env.meds.get(med)).salePrice, 1300);
    expect((await b.env.meds.get(med)).salePrice, 1300);
  });

  test('سجل معدّل على الخادم (بصمة غير مطابقة) لا يُطبّق', () async {
    final med = await seed();
    final key = remote.docs.keys.firstWhere(
      (k) =>
          k.startsWith('sales_invoices/') || k.startsWith('purchase_invoices/'),
    );
    remote.docs[key] = {...remote.docs[key]!, 'total': 1};
    await b.sync();
    expect(await b.count('purchase_invoices'), 0);
    expect(
      await b.count("sync_conflicts WHERE local_payload = '\"__bad_hash__\"'"),
      1,
    );
    // باقي البيانات وصلت.
    expect(await b.count('medicines'), 1);
    expect(med, isNotEmpty);
  });

  test('سجل يصل قبل السجل المرتبط به ينتظر ثم يُطبّق', () async {
    final med = await seed();
    // نزيل الدفعة/الحركة الأب مؤقتًا من الخادم: نحذف التشغيلة.
    final batchKey = remote.docs.keys.firstWhere(
      (k) => k.startsWith('batches/'),
    );
    final batch = remote.docs.remove(batchKey)!;
    final r1 = await b.engine.puller.pullAll();
    expect(r1.waiting, greaterThan(0));
    expect(await b.stock(med), 0);
    remote.docs[batchKey] = {...batch, '_serverAt': remote.serverClock += 1000};
    final r2 = await b.engine.puller.pullAll();
    expect(r2.waiting, 0);
    expect(await b.stock(med), 10);
  });

  test('السحب على صفحات صغيرة لا يفوّت شيئًا', () async {
    final med = await seed();
    for (var i = 0; i < 5; i++) {
      await a.env.sales.post(a.env.ctx, a.env.sale(newId(), [(med, 1, '10')]));
    }
    await a.sync();
    await b.engine.puller.pullAll(pageSize: 2);
    expect(await b.count('sales_invoices'), 5);
    expect(await b.stock(med), 5);
    final cursor = PullCursor.decode(
      await b.env.db.getSetting('pull_cursor:all'),
    );
    expect(cursor, isNotNull);
    expect(pullOrder.toSet(), hasLength(pullOrder.length));
  });

  test('وصول كل سجل قبل أصله: ينتظر ثم يُطبّق ولا يُرفض', () async {
    final med = await seed();
    final e = a.env;
    final inv = newId();
    await e.sales.post(e.ctx, e.sale(inv, [(med, 4, '10')]));
    await e.sales.voidInvoice(e.ctx, inv, 'خطأ');
    await a.sync();
    // أسوأ ترتيب: عكس الرفع تمامًا.
    final keys = remote.docs.keys.toList().reversed.toList();
    for (final (i, k) in keys.indexed) {
      remote.docs[k]!['_serverAt'] = 1000 + i;
    }
    final r = await b.engine.puller.pullAll(pageSize: 2);
    expect((r.conflicts, r.waiting), (0, 0));
    expect(await b.stock(med), 10);
    expect(await b.count('stock_movements'), await a.count('stock_movements'));
    expect(await b.count('payments'), await a.count('payments'));
  });
}
