import 'package:flutter_test/flutter_test.dart';
import 'package:pharmaflow/core/dates.dart';
import 'package:pharmaflow/core/errors.dart';
import 'package:pharmaflow/core/ids.dart';
import 'package:pharmaflow/core/money.dart';
import 'package:pharmaflow/core/units.dart';
import 'package:pharmaflow/data/integrity.dart';
import 'package:pharmaflow/data/import/xlsx.dart';
import 'package:pharmaflow/data/import/medicine_import.dart';
import 'package:pharmaflow/data/reports/report.dart';
import 'package:pharmaflow/data/repo/cart.dart';
import 'package:pharmaflow/data/repo/customers_repo.dart';
import 'package:pharmaflow/data/repo/health_service.dart';
import 'package:pharmaflow/data/repo/medicines_repo.dart';
import 'package:pharmaflow/data/repo/purchases_service.dart';
import 'package:pharmaflow/data/repo/sales_service.dart';
import 'package:pharmaflow/data/repo/stock_service.dart';
import 'package:pharmaflow/data/repo/suppliers_repo.dart';
import 'package:pharmaflow/data/reports/reports_service.dart';

import 'phase2_helpers.dart';

Money m(String s) => Money.parse(s);
Future<void> tick() => Future<void>.delayed(const Duration(milliseconds: 4));
Matcher biz(String part) => throwsA(
  isA<BusinessException>().having((e) => e.message, 'message', contains(part)),
);

void main() {
  late Env e;
  setUp(() async {
    e = await Env.create();
    await e.fundCash('1000');
  });
  tearDown(() async {
    final i = await checkIntegrity(e.db);
    expect(i.ok, isTrue);
    // لا تشغيلة سالبة ولا حركة ضائعة.
    final neg = await e.db
        .customSelect('SELECT COUNT(*) AS n FROM v_batch_stock WHERE qty < 0')
        .getSingle();
    expect(neg.read<int>('n'), 0);
    await e.db.close();
  });

  Future<int> qty(String id) async => (await e.meds.stockOf(id)).totalQty;
  final (from, to) = dayRangeMs(DateTime.now());
  Future<Money> profit() async {
    final s = await e.cashbox.summary(from, to);
    return s.grossProfit;
  }

  MedicineInput card(
    List<SaleUnit> units,
    String cost, {
    String name = 'Nexium',
  }) => MedicineInput(
    tradeName: name,
    unit: units.first.name,
    packs: units.skip(1).toList(),
    purchasePrice: m(cost),
    salePrice: units.first.price,
  );
  SaleUnit u(String name, int f, String p) =>
      SaleUnit(name: name, factor: f, price: m(p));

  Future<SaleResult> sell(
    String med,
    String? unit,
    int factor,
    int n,
    String price, {
    String method = 'cash',
    String? customer,
  }) => e.sales.post(
    e.ctx,
    SaleRequest(
      id: newId(),
      method: method,
      customerId: customer,
      electronicConfirmed: true,
      lines: [
        SaleLineRequest(
          medicineId: med,
          qty: n,
          unitPrice: m(price),
          saleUnit: unit,
          factor: factor,
        ),
      ],
    ),
  );

  SaleRequest request(Cart c, {String method = 'cash'}) => SaleRequest(
    id: c.id,
    method: method,
    discount: c.discount,
    extra: c.extra,
    customerId: c.customerId,
    electronicConfirmed: true,
    lines: [
      for (final l in c.lines)
        SaleLineRequest(
          medicineId: l.medicineId,
          qty: l.qty,
          unitPrice: l.unitPrice,
          saleUnit: l.unit,
          factor: l.factor,
          priceKey: l.priceKey,
        ),
    ],
  );

  Future<String> boxed({int boxes = 5}) async {
    final id = await e.meds.create(e.ctx, card([u('علبة', 1, '50')], '40'));
    await e.opening(id, boxes, cost: '40');
    await tick();
    return id;
  }

  Future<void> save(
    String id,
    MedicineInput i, {
    List<BatchEdit> batches = const [],
    bool applyCost = false,
    bool fixSales = false,
  }) async {
    await tick();
    await e.stock.saveCard(
      e.ctx,
      await e.meds.get(id),
      i,
      batches: batches,
      applyCost: applyCost,
      fixSales: fixSales,
    );
    await tick();
  }

  final pills20 = [
    u('حبة', 1, '2.50'),
    u('شريط', 10, '25'),
    u('علبة', 20, '50'),
  ];
  final pills30 = [
    u('حبة', 1, '1.70'),
    u('شريط', 10, '17'),
    u('علبة', 30, '50'),
  ];

  group('التكلفة والأرباح', () {
    test('مشكلة المستخدم: تكلفة شريط على حبة، ثم فحص وتصحيح', () async {
      final id = await e.meds.create(e.ctx, card([u('شريط', 1, '17')], '10'));
      await e.opening(id, 5, cost: '10');
      // كما كان يحفظ 1.12: البطاقة وحدها.
      final old = await e.meds.get(id);
      await e.meds.update(e.ctx, id, old.rev, card([u('حبة', 1, '1.70')], '1'));
      await sell(id, 'حبة', 1, 3, '1.70');
      expect(await profit(), -m('24.90'));

      final health = HealthService(e.db);
      final r = await health.check();
      expect(r.cards, isEmpty);
      expect(r.batches.single.medicine.id, id);
      expect(r.fixable.single.cardCost, m('3'));
      expect(r.recovered, m('27'));
      await health.fixAll(e.ctx);
      expect((await health.check()).ok, isTrue);
      expect(await profit(), m('2.10'));
      expect((await e.meds.batches(id)).single.unitCost, m('1'));
      final day = ReportPeriod.day(todayLocal());
      final p = await ReportsService(e.db).profitReport(day);
      expect('${p.tables.map((t) => t.rows)}', contains('2.10'));
      // والبيع بعدها بالتكلفة الصحيحة، والإلغاء يرجع كل شيء.
      final next = await sell(id, 'حبة', 1, 1, '1.70');
      expect(await profit(), m('2.80'));
      await e.sales.voidInvoice(e.ctx, next.invoiceId, 'خطأ');
      expect(await profit(), m('2.10'));
      expect(
        (await e.sales.watchBetween(from, to).first).last.profit,
        m('2.10'),
      );
    });

    test('سعر الشراء من البطاقة يصحّح الموجود والمبيعات الخاسرة', () async {
      final id = await e.meds.create(e.ctx, card([u('علبة', 1, '50')], '400'));
      await e.opening(id, 5, cost: '400');
      await sell(id, 'علبة', 1, 1, '50');
      expect(await profit(), -m('350'));
      final h = HealthService(e.db);
      expect((await h.check()).cards.single.id, id);
      expect((await h.check()).fixable, isEmpty);
      await save(id, card(pills20, '2'), applyCost: true, fixSales: true);
      expect(await profit(), m('10'));
      expect(await qty(id), 80);
      expect(
        (await e.meds.batches(id)).firstWhere((b) => b.qty > 0).unitCost,
        m('2'),
      );
      expect((await h.check()).ok, isTrue);
    });

    test('بدون اختيار لا تتغير تكلفة الموجود', () async {
      final id = await boxed();
      await save(id, card([u('علبة', 1, '50')], '30'));
      expect((await e.meds.batches(id)).single.unitCost, m('40'));
      await save(id, card([u('علبة', 1, '50')], '30'), applyCost: true);
      expect((await e.meds.batches(id)).single.unitCost, m('30'));
      final inv = await ReportsService(e.db).inventoryReport();
      expect(
        '${inv.tables.map((t) => [t.rows, t.footer])}',
        contains('150.00'),
      );
    });
  });

  group('بطاقة واحدة لكل شيء', () {
    test('شريط صار حبات، وعلبة ترجع كاملة', () async {
      final id = await e.meds.create(e.ctx, card([u('شريط', 1, '17')], '10'));
      await e.opening(id, 5, cost: '10');
      final s = await sell(id, 'شريط', 1, 2, '17');
      await save(id, card([u('حبة', 1, '1.70'), u('شريط', 10, '17')], '1'));
      expect(await qty(id), 30);
      expect(
        (await e.meds.batches(id)).firstWhere((b) => b.qty > 0).unitCost,
        m('1'),
      );
      await e.sales.voidInvoice(e.ctx, s.invoiceId, 'خطأ');
      expect(await qty(id), 50);
      await save(id, card([u('شريط', 1, '17')], '10'));
      expect(await qty(id), 5);
    });

    test('كمية وصلاحية ورقم تشغيلة وكمية جديدة مع التقسيم', () async {
      final id = await boxed();
      final s = await sell(id, 'علبة', 1, 1, '50');
      final b = (await e.meds.batches(id)).single;
      await save(
        id,
        card(pills20, '2'),
        batches: [
          BatchEdit(
            batchId: b.batchId,
            seenQty: 4,
            batchNo: 'X9',
            expiry: '05/2098',
            qty: 75,
          ),
          const BatchEdit(batchNo: 'NEW', expiry: '01/2099', qty: 40),
        ],
      );
      final now = [
        for (final x in await e.meds.batches(id))
          if (x.qty > 0) x,
      ];
      expect(now.map((x) => (x.batchNo, x.expiryDate, x.qty)), {
        ('X9', '2098-05-31', 75),
        ('NEW', '2099-01-31', 40),
      });
      // الفاتورة القديمة ترجع للتشغيلة نفسها رغم تغيّر رقمها.
      await e.sales.voidInvoice(e.ctx, s.invoiceId, 'خطأ');
      expect(
        (await e.meds.batches(id)).firstWhere((x) => x.batchNo == 'X9').qty,
        95,
      );
    });

    test('تصحيح الصلاحية وحدها، وإلغاء بيع سابق لها', () async {
      final id = await boxed();
      final s = await sell(id, 'علبة', 1, 2, '50');
      final b = (await e.meds.batches(id)).single;
      await save(
        id,
        card([u('علبة', 1, '50')], '40'),
        batches: [
          BatchEdit(
            batchId: b.batchId,
            seenQty: 3,
            batchNo: 'B',
            expiry: '05/2098',
            qty: 3,
          ),
        ],
      );
      await tick();
      final c = await e.sales.editCart(s.invoiceId);
      c.setQty(c.lines.single.key, 1);
      final r = await e.sales.edit(e.ctx, s.invoiceId, request(c));
      expect(await qty(id), 4);
      await e.sales.deleteInvoice(e.ctx, r.invoiceId);
      final left = [
        for (final x in await e.meds.batches(id))
          if (x.qty > 0) x,
      ];
      expect((left.single.expiryDate, left.single.qty), ('2098-05-31', 5));
    });

    test('بيع أثناء التعديل لا يضيع', () async {
      final id = await boxed();
      final b = (await e.meds.batches(id)).single;
      await sell(id, 'علبة', 1, 1, '50');
      await expectLater(
        save(
          id,
          card([u('علبة', 1, '50')], '40'),
          batches: [
            BatchEdit(
              batchId: b.batchId,
              seenQty: 5,
              batchNo: 'B',
              expiry: b.expiryDate,
              qty: 5,
            ),
          ],
        ),
        biz('تغيّرت الكمية'),
      );
      expect(await qty(id), 4);
      await expectLater(
        e.stock.saveCard(
          e.cashier,
          await e.meds.get(id),
          card([u('علبة', 1, '50')], '40'),
        ),
        biz('صلاحية'),
      );
    });

    test('سعر خاص بكمية يبقى بعد تغيير التقسيم', () async {
      final id = await boxed();
      await e.stock.addOpeningStock(
        e.ctx,
        medicineId: id,
        batchNo: 'P',
        expiryInput: '01/2099',
        qty: 2,
        unitCost: m('45'),
        saleUnits: [u('علبة', 1, '60')],
      );
      await save(id, card(pills20, '2'));
      final st = await e.meds.stockOf(id);
      expect(st.totalQty, 140);
      expect(st.hasPriceTiers, isTrue);
      final p = (await e.meds.batches(id))
          .firstWhere((b) => b.batchNo == 'P' && b.qty > 0);
      expect(decodePackUnits(p.saleUnits).last, u('علبة', 20, '60'));
      expect(p.unitCost, m('2.25'));
    });

    test('حذف صنف: يختفي وتبقى أرباحه، واسمه يُستعمل من جديد', () async {
      final id = await boxed();
      await sell(id, 'علبة', 1, 1, '50');
      await e.stock.deleteMedicine(e.ctx, id);
      expect(await e.meds.searchStock('Nexium'), isEmpty);
      expect(await e.meds.watchStock(includeArchived: true).first, isEmpty);
      expect(await qty(id), 0);
      expect(await profit(), m('10'));
      final plan = await MedicineImporter(e.db).plan(
        writeXlsx([
          importColumns,
          [
            'Nexium', '', '', '40', '50', '0', 'B9', '03/2030', '2', //
            'علبة', '', '', '', '',
          ],
        ]),
      );
      expect(plan.errors, isEmpty);
      await MedicineImporter(e.db).apply(e.ctx, plan);
      final fresh = (await e.meds.searchStock('Nexium')).single;
      expect(fresh.medicine.id, isNot(id));
      expect(fresh.totalQty, 2);
    });
  });

  group('فاتورة بيع بعد تغيير التقسيم', () {
    test('تُعدل مرتين وتُحذف، والأرقام ترجع كما كانت', () async {
      final id = await boxed();
      await save(id, card(pills20, '2'));
      final s = await sell(id, 'علبة', 20, 1, '50');
      final p = await sell(id, 'حبة', 1, 3, '2.50');
      await save(id, card(pills30, '1.33'));
      // 77 حبة = 4 علب (واحدة ناقصة 3)، كل علبة زادت 10.
      expect(await qty(id), 117);

      var c = await e.sales.editCart(s.invoiceId);
      expect(
        (c.lines.single.unit, c.lines.single.factor, c.lines.single.qty),
        ('علبة', 30, 1),
      );
      expect(c.total, m('50'));
      expect(c.maxQty(c.lines.single), 4);
      c.setQty(c.lines.single.key, 2);
      final r = await e.sales.edit(e.ctx, s.invoiceId, request(c));
      expect(await qty(id), 87);
      expect(await e.sales.latestVersion(s.invoiceId), r.invoiceId);

      c = await e.sales.editCart(p.invoiceId);
      expect((c.lines.single.unit, c.lines.single.qty), ('حبة', 3));
      final p2 = await e.sales.edit(e.ctx, p.invoiceId, request(c));
      expect(await qty(id), 87);

      await e.sales.deleteInvoice(e.ctx, r.invoiceId);
      await e.sales.deleteInvoice(e.ctx, p2.invoiceId);
      expect(await qty(id), 150);
      expect(await e.sales.watchBetween(from, to).first, isEmpty);
      expect(await e.sales.watchBetween(from, to, query: 'Nex').first, isEmpty);
      expect(await e.cashBalance(), m('1000'));
      expect(await profit(), m('0'));
      final sum = await e.cashbox.summary(from, to);
      expect((sum.invoiceCount, sum.voidCount), (0, 0));
    });

    test('علبة موزعة على تشغيلتين ترجع علبة كاملة', () async {
      final id = await e.meds.create(e.ctx, card(pills20, '2'));
      await e.opening(id, 7, cost: '2', batch: 'A', expiry: '01/2098');
      await e.opening(id, 33, cost: '2', batch: 'C');
      final s = await sell(id, 'علبة', 20, 1, '50');
      await save(id, card(pills30, '1.33'));
      final before = await qty(id);
      await e.sales.voidInvoice(e.ctx, s.invoiceId, 'خطأ');
      expect(await qty(id), before + 30);
    });
  });

  group('حذف الفاتورة', () {
    test('آجل: الدين والكشف، وحذف فاتورة ملغاة', () async {
      final id = await boxed();
      final c = await e.customers.create(e.ctx, const CustomerInput(name: 'س'));
      final a = await sell(
        id,
        'علبة',
        1,
        1,
        '50',
        method: 'credit',
        customer: c,
      );
      final b = await sell(id, 'علبة', 1, 1, '50');
      await e.sales.voidInvoice(e.ctx, b.invoiceId, 'خطأ');
      expect(await e.sales.watchBetween(from, to).first, hasLength(2));
      await e.sales.deleteInvoice(e.ctx, b.invoiceId);
      await e.sales.deleteInvoice(e.ctx, a.invoiceId);
      expect(await e.sales.watchBetween(from, to).first, isEmpty);
      expect(await e.customers.balance(c), m('0'));
      expect(await e.customers.statement(c), isEmpty);
      expect(await qty(id), 5);
      await expectLater(
        e.sales.deleteInvoice(e.cashier, a.invoiceId),
        biz('صلاحية'),
      );
      final d = await e.sales.watchOne(a.invoiceId).first;
      expect((d.deleted, d.edited), (true, false));
    });

    test('البحث باسم الدواء في كل الأيام', () async {
      final x = await boxed();
      final y = await e.medicine('Panadol');
      await e.opening(y, 5);
      final now = DateTime.now();
      final old = SaleRequest(
        id: newId(),
        method: 'cash',
        soldAt: DateTime(
          now.year,
          now.month,
          now.day - 3,
          12,
        ).millisecondsSinceEpoch,
        lines: [
          SaleLineRequest(medicineId: y, qty: 1, unitPrice: m('10')),
          SaleLineRequest(
            medicineId: x,
            qty: 1,
            unitPrice: m('50'),
            saleUnit: 'علبة',
          ),
        ],
      );
      await e.sales.post(e.ctx, old);
      await sell(x, 'علبة', 1, 1, '50');
      expect(
        (await e.sales.watchBetween(from, to).first).single.items,
        'Nexium',
      );
      final hit = await e.sales.watchBetween(from, to, query: 'panad').first;
      expect(hit.single.items, 'Panadol + Nexium');
      expect(
        await e.sales.watchBetween(from, to, query: 'nex').first,
        hasLength(2),
      );
    });
  });

  group('فاتورة شراء بعد التقسيم', () {
    late String sup;
    Future<String> buy(String med, int n, String cost) => e.purchases.post(
      e.ctx,
      PurchaseDraft(
        supplierId: sup,
        invoiceDate: todayLocal(),
        lines: [
          PurchaseLineInput(
            medicineId: med,
            batchNo: 'B1',
            expiryInput: '12/2099',
            qty: n,
            unitCost: m(cost),
          ),
        ],
      ),
    );
    setUp(() async {
      sup = await e.suppliers.create(e.ctx, const SupplierInput(name: 'مورد'));
    });

    test('تُلغى إن لم يُبع منها، وتُستبدل بالوحدة الجديدة', () async {
      final id = await e.meds.create(e.ctx, card([u('علبة', 1, '50')], '40'));
      final a = await buy(id, 3, '40');
      await save(id, card(pills20, '2'));
      expect(await qty(id), 60);
      expect((await e.purchases.lines(a)).single.unit, isNull);
      await sell(id, 'حبة', 1, 5, '2.50');
      await expectLater(e.purchases.voidInvoice(e.ctx, a, 'خطأ'), biz('بيع'));
      expect(await qty(id), 55);
      // حذف السطر وإضافته بالحبات: ما بيع يُخصم من الجديد.
      final b = await e.purchases.edit(
        e.ctx,
        a,
        PurchaseDraft(
          supplierId: sup,
          invoiceDate: todayLocal(),
          lines: [
            PurchaseLineInput(
              medicineId: id,
              batchNo: 'B1',
              expiryInput: '12/2099',
              qty: 80,
              unitCost: m('2'),
            ),
          ],
        ),
      );
      expect(await qty(id), 75);
      expect(await e.suppliers.balance(sup), m('160'));
      expect((await e.purchases.editLines(b)).single.locked, isFalse);
      final c = await buy(id, 20, '2');
      await save(id, card([u('علبة', 1, '50')], '40'));
      await e.purchases.voidInvoice(e.ctx, c, 'خطأ');
      expect(await qty(id), 3);
    });

    test('تصحيح التكلفة لا يغيّر الفاتورة ولا يقفلها', () async {
      final id = await e.meds.create(e.ctx, card([u('علبة', 1, '50')], '40'));
      final a = await buy(id, 3, '40');
      await save(id, card([u('علبة', 1, '50')], '30'), applyCost: true);
      final l = (await e.purchases.editLines(a)).single;
      expect((l.batch.unitCost, l.batch.enteredCost), (m('30'), m('40')));
      await e.purchases.edit(
        e.ctx,
        a,
        PurchaseDraft(
          supplierId: sup,
          invoiceDate: todayLocal(),
          lines: [
            PurchaseLineInput(
              medicineId: id,
              batchNo: 'B1',
              expiryInput: '2099-12-31',
              qty: 4,
              unitCost: m('40'),
              batchId: l.batch.batchId,
            ),
          ],
        ),
      );
      expect((await e.meds.batches(id)).single.unitCost, m('30'));
      expect(await qty(id), 4);
    });
  });
}
