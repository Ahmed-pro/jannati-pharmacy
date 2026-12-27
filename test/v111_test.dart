import 'package:flutter_test/flutter_test.dart';
import 'package:pharmaflow/core/dates.dart';
import 'package:pharmaflow/core/errors.dart';
import 'package:pharmaflow/core/ids.dart';
import 'package:pharmaflow/core/money.dart';
import 'package:pharmaflow/core/units.dart';
import 'package:pharmaflow/data/integrity.dart';
import 'package:pharmaflow/data/repo/cart.dart';
import 'package:pharmaflow/data/repo/medicines_repo.dart';
import 'package:pharmaflow/data/repo/purchases_service.dart';
import 'package:pharmaflow/data/repo/sales_service.dart';
import 'package:pharmaflow/data/repo/suppliers_repo.dart';

import 'phase2_helpers.dart';

Matcher biz(String part) => throwsA(
  isA<BusinessException>().having((e) => e.message, 'message', contains(part)),
);
Money m(String s) => Money.parse(s);

void main() {
  late Env e;
  setUp(() async => e = await Env.create());
  tearDown(() async {
    expect((await checkIntegrity(e.db)).problems, isEmpty);
    await e.db.close();
  });

  group('زائد وناقص لعدد صحيح', () {
    Cart cartOf(List<(String, String, bool)> items) {
      final c = Cart();
      for (final (id, price, discount) in items) {
        c.add(
          medicineId: id,
          name: id,
          unitPrice: m(price),
          allowDiscount: discount,
          available: 100,
        );
      }
      return c;
    }

    test('1.70 يصير 2 ثم 3، ويرجع 2 ثم 1 بخصم', () {
      final c = cartOf([('a', '1.7', true)]);
      expect(c.stepTotal(up: true), isTrue);
      expect((c.total, c.extra, c.discount), (m('2'), m('0.3'), m('0')));
      c.stepTotal(up: true);
      expect(c.total, m('3'));
      c.stepTotal(up: false);
      expect(c.total, m('2'));
      c.stepTotal(up: false);
      expect((c.total, c.extra, c.discount), (m('1'), m('0'), m('0.7')));
      expect(c.stepTotal(up: false), isFalse); // لا بيع بصفر
      expect(c.total, m('1'));
    });

    test('0.40 ينقص لا يصير صفرًا، وصنف بلا خصم يزيد فقط', () {
      final c = cartOf([('a', '0.4', true)]);
      expect(c.stepTotal(up: false), isFalse);
      expect(c.total, m('0.4'));
      final n = cartOf([('a', '5.5', false)]);
      expect(n.stepTotal(up: false), isFalse);
      expect(n.stepTotal(up: true), isTrue);
      expect(n.stepTotal(up: false), isFalse); // 5 تحت السعر
      expect(n.total, m('6'));
    });

    test('الخصم المكتوب وحذف صنف يلغيان الزيادة', () {
      final c = cartOf([('a', '1.7', true), ('b', '2.4', true)]);
      c.stepTotal(up: true);
      expect(c.total, m('5'));
      c.setQty('b', 0);
      expect(c.total, m('1.7'));
      c.stepTotal(up: true);
      c.setDiscount(m('0.2'));
      expect(c.total, m('1.5'));
    });

    test('الزيادة محفوظة في الفاتورة والدفعة والربح', () async {
      final a = await e.medicine('أ', sale: '1.7', cost: '1');
      final b = await e.medicine('ب', sale: '0.4', cost: '0.2');
      await e.opening(a, 10, cost: '1');
      await e.opening(b, 10, cost: '0.2');
      final id = newId();
      await e.sales.post(
        e.ctx,
        SaleRequest(
          id: id,
          lines: [
            SaleLineRequest(medicineId: a, qty: 3, unitPrice: m('1.7')),
            SaleLineRequest(medicineId: b, qty: 1, unitPrice: m('0.4')),
          ],
          method: 'jawwal_pay',
          electronicConfirmed: true,
          extra: m('0.5'),
        ),
      );
      final inv = await e.sales.watchOne(id).first;
      expect((inv.total, inv.paid), (m('6'), m('6')));
      expect(inv.profit, m('2.8'));
      final lines = await e.sales.lines(id);
      expect(lines.map((l) => l.line.lineTotal), [560, 40]);
      await e.sales.voidInvoice(e.ctx, id, 'x');
      expect(await e.electronicBalance(), m('0'));
    });

    test('من لا يملك الخصم لا يغيّر السعر', () async {
      final a = await e.medicine('أ');
      await e.opening(a, 1);
      final r = SaleRequest(
        id: newId(),
        lines: [SaleLineRequest(medicineId: a, qty: 1, unitPrice: m('10'))],
        method: 'cash',
        extra: m('1'),
      );
      await expectLater(e.sales.post(e.cashier, r), biz('منح خصم'));
    });
  });

  group('تعديل فاتورة شراء', () {
    late String sup, a, b, inv;

    PurchaseLineInput line(
      String med,
      int qty,
      String cost, {
      String batch = 'A1',
      String exp = '06/2099',
      String? from,
      List<SaleUnit>? units,
    }) => PurchaseLineInput(
      medicineId: med,
      batchNo: batch,
      expiryInput: exp,
      qty: qty,
      unitCost: m(cost),
      batchId: from,
      saleUnits: units,
    );
    PurchaseDraft draft(
      List<PurchaseLineInput> lines, {
      String paid = '0',
      String method = 'cash',
      String? supplier,
      String? date,
    }) => PurchaseDraft(
      supplierId: supplier ?? sup,
      invoiceDate: date ?? todayLocal(),
      lines: lines,
      paidAmount: m(paid),
      paidMethod: method,
    );
    Future<List<String>> batches(String id) async => [
      for (final l in await e.purchases.lines(id)) l.line.batchId,
    ];
    Future<int> stock(String id) async => (await e.meds.stockOf(id)).totalQty;

    setUp(() async {
      sup = await e.suppliers.create(e.ctx, const SupplierInput(name: 'مورد'));
      a = await e.medicine('أ', sale: '10', cost: '5');
      b = await e.medicine('ب', sale: '4', cost: '2');
      await e.fundCash('100');
      inv = await e.purchases.post(
        e.ctx,
        draft([line(a, 10, '5'), line(b, 4, '2')], paid: '30'),
      );
    });

    test(
      'زيادة كمية بعد البيع: نفس التشغيلة، والدين والصندوق يتعدلان',
      () async {
        await e.sales.post(e.ctx, e.sale(newId(), [(a, 3, '10')]));
        final [ba, bb] = await batches(inv);
        final id = await e.purchases.edit(
          e.ctx,
          inv,
          draft([
            line(a, 12, '5', from: ba),
            line(b, 4, '2', from: bb),
          ], paid: '40'),
        );
        expect((await stock(a), await stock(b)), (9, 4));
        expect(await batches(id), [ba, bb]);
        final p = await e.purchases.watchOne(id).first;
        expect((p.total, p.paid), (m('68'), m('40')));
        expect(await e.suppliers.balance(sup), m('28'));
        expect(await e.cashBalance(), m('90')); // 100 + 30 − 40
        final list = await e.purchases.watchAll().first;
        expect(list.map((x) => x.invoice.id), [id]);
        expect((await e.purchases.watchOne(inv).first).edited, isTrue);
        expect((await e.suppliers.statement(sup)).last.balance, m('28'));
        // النسخة القديمة لا تُعدل ولا تُلغى، والجديدة تُعدل من جديد.
        await expectLater(
          e.purchases.edit(e.ctx, inv, draft([line(a, 1, '5')])),
          biz('عُدّلت من قبل'),
        );
        await e.purchases.edit(
          e.ctx,
          id,
          draft([line(a, 3, '5', from: ba), line(b, 4, '2', from: bb)]),
        );
        expect(await stock(a), 0);
      },
    );

    test('كمية أقل مما بيع تُرفض بلا أثر', () async {
      await e.sales.post(e.ctx, e.sale(newId(), [(a, 3, '10')]));
      final [ba, bb] = await batches(inv);
      await expectLater(
        e.purchases.edit(
          e.ctx,
          inv,
          draft([line(a, 2, '5', from: ba), line(b, 4, '2', from: bb)]),
        ),
        biz('لا تكفيها'),
      );
      await expectLater(
        e.purchases.edit(e.ctx, inv, draft([line(b, 4, '2', from: bb)])),
        biz('لا تكفيها'),
      );
      expect(await stock(a), 7);
      expect((await e.purchases.watchOne(inv).first).voided, isFalse);
    });

    test(
      'تصحيح التكلفة والصلاحية بعد البيع: الكمية صحيحة والربح القديم ثابت',
      () async {
        final sale = newId();
        await e.sales.post(e.ctx, e.sale(sale, [(a, 3, '10')]));
        final [ba, bb] = await batches(inv);
        final id = await e.purchases.edit(
          e.ctx,
          inv,
          draft([
            line(a, 10, '6', from: ba, exp: '08/2098'),
            line(b, 4, '2', from: bb),
          ]),
        );
        final now = (await e.meds.batches(a)).where((x) => x.qty != 0).single;
        expect(
          (now.qty, now.unitCost, now.expiryDate),
          (7, m('6'), '2098-08-31'),
        );
        expect((await e.meds.get(a)).purchasePrice, 600);
        expect((await e.sales.watchOne(sale).first).profit, m('15'));
        expect((await e.purchases.watchOne(id).first).total, m('68'));
        // إلغاء البيع القديم يعيد كميته لتشغيلته الأصلية.
        await e.sales.voidInvoice(e.ctx, sale, 'x');
        expect(await stock(a), 10);
      },
    );

    test('حذف صنف وإضافة غيره وتغيير المورد', () async {
      final other = await e.suppliers.create(
        e.ctx,
        const SupplierInput(name: 'ثانٍ'),
      );
      final [ba, _] = await batches(inv);
      final c = await e.medicine('ج');
      await e.purchases.edit(
        e.ctx,
        inv,
        draft([line(a, 10, '5', from: ba), line(c, 5, '1')], supplier: other),
      );
      expect((await stock(a), await stock(b), await stock(c)), (10, 0, 5));
      expect(await e.suppliers.balance(sup), m('0'));
      expect(await e.suppliers.balance(other), m('55'));
      expect(await e.cashBalance(), m('100'));
    });

    test('سعر البيع الجديد يسري، وغير المعدّل يبقى', () async {
      final [ba, bb] = await batches(inv);
      await e.purchases.edit(
        e.ctx,
        inv,
        draft([
          line(
            a,
            10,
            '5',
            from: ba,
            units: [SaleUnit(name: '', factor: 1, price: m('12'))],
          ),
          line(b, 4, '2', from: bb),
        ]),
      );
      expect((await e.meds.get(a)).salePrice, 1200);
      expect((await e.meds.get(b)).salePrice, 400);
    });

    test('فاتورة أقدم لا تغيّر سعر شراء جاء من أحدث منها', () async {
      final old = await e.purchases.post(
        e.ctx,
        draft([line(b, 1, '3')], date: '2020-01-01'),
      );
      final [bo] = await batches(old);
      await e.purchases.edit(
        e.ctx,
        old,
        draft([line(b, 1, '9', from: bo)], date: '2020-01-01'),
      );
      expect((await e.meds.get(b)).purchasePrice, 300);
    });

    test('صنف قُسمت علبته بعد الفاتورة يبقى، وغيره يُعدل', () async {
      final box = await e.meds.create(
        e.ctx,
        MedicineInput(
          tradeName: 'علبة',
          unit: 'علبة',
          purchasePrice: m('10'),
          salePrice: m('20'),
        ),
      );
      final p = await e.purchases.post(
        e.ctx,
        draft([line(box, 2, '10'), line(b, 1, '2')]),
      );
      await e.stock.splitBox(
        e.ctx,
        medicineId: box,
        pieces: 10,
        piecePrice: m('2'),
      );
      final [bx, bb] = await batches(p);
      expect((await e.purchases.editLines(p)).map((l) => l.locked), [
        true,
        false,
      ]);
      await expectLater(
        e.purchases.edit(
          e.ctx,
          p,
          draft([line(box, 3, '10', from: bx), line(b, 1, '2', from: bb)]),
        ),
        biz('قُسمت'),
      );
      final id = await e.purchases.edit(
        e.ctx,
        p,
        draft([line(box, 2, '10', from: bx), line(b, 6, '2', from: bb)]),
      );
      expect((await stock(box), await stock(b)), (20, 10));
      expect((await e.purchases.editLines(id)).first.locked, isTrue);
    });

    test('الكاشير لا يعدل فاتورة شراء', () async {
      await expectLater(
        e.purchases.edit(e.cashier, inv, draft([line(a, 1, '5')])),
        biz('صلاحية'),
      );
    });
  });

  test('حفظ بطاقة مع تقسيم جديد يحوّل المخزون والسعر معًا', () async {
    final id = await e.meds.create(
      e.ctx,
      MedicineInput(
        tradeName: 'س',
        unit: 'علبة',
        purchasePrice: m('10'),
        salePrice: m('20'),
      ),
    );
    await e.opening(id, 3, cost: '10');
    MedicineInput input(int n, String box) => MedicineInput(
      tradeName: 'س٢',
      unit: 'حبة',
      packs: [
        SaleUnit(name: 'شريط', factor: n ~/ 2, price: m('11')),
        SaleUnit(name: 'علبة', factor: n, price: m(box)),
      ],
      purchasePrice: Money(1000 ~/ n),
      salePrice: m('1.5'),
    );
    final old = await e.meds.get(id);
    await e.stock.updateWithSplit(
      e.ctx,
      old,
      input(20, '22'),
      pieces: 20,
      strips: 2,
    );
    var st = await e.meds.stockOf(id);
    expect(st.totalQty, 60);
    expect(st.medicine.tradeName, 'س٢');
    expect(st.medicine.splitBoxUnit!.price, m('22'));
    await e.stock.updateWithSplit(
      e.ctx,
      st.medicine,
      input(10, '22'),
      pieces: 10,
      strips: 2,
    );
    st = await e.meds.stockOf(id);
    expect(st.totalQty, 30);
    await expectLater(
      e.stock.updateWithSplit(
        e.ctx,
        old,
        input(20, '22'),
        pieces: 20,
        strips: 2,
      ),
      throwsA(isA<BusinessException>()),
    );
  });
}
