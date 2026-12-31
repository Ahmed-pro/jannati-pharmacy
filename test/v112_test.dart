import 'package:flutter_test/flutter_test.dart';
import 'package:pharmaflow/core/errors.dart';
import 'package:pharmaflow/core/ids.dart';
import 'package:pharmaflow/core/money.dart';
import 'package:pharmaflow/data/integrity.dart';
import 'package:pharmaflow/data/repo/cart.dart';
import 'package:pharmaflow/data/repo/customers_repo.dart';
import 'package:pharmaflow/data/repo/medicines_repo.dart';
import 'package:pharmaflow/data/repo/sales_service.dart';

import 'phase2_helpers.dart';

Matcher biz(String part) => throwsA(
  isA<BusinessException>().having((e) => e.message, 'message', contains(part)),
);
Money m(String s) => Money.parse(s);

/// ما ترسله شاشة البيع من السلة.
SaleRequest request(
  Cart c, {
  String method = 'cash',
  int? soldAt,
  String? customerId,
}) => SaleRequest(
  id: c.id,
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
  method: method,
  discount: c.discount,
  extra: c.extra,
  customerId: customerId ?? c.customerId,
  electronicConfirmed: true,
  soldAt: soldAt,
);

void main() {
  late Env e;
  late String a, b;
  final now = DateTime.now();
  DateTime ago(int days) => DateTime(now.year, now.month, now.day - days, 12);
  (int, int) day(int days) => dayRangeMs(ago(days));

  setUp(() async {
    e = await Env.create();
    a = await e.medicine('أ', sale: '10', cost: '6');
    b = await e.medicine('ب', sale: '1.7', cost: '1');
    await e.opening(a, 10);
    await e.opening(b, 10, cost: '1');
  });
  tearDown(() async {
    expect((await checkIntegrity(e.db)).problems, isEmpty);
    await e.db.close();
  });

  Future<int> stock(String med) async => (await e.meds.stockOf(med)).totalQty;
  Future<String> old(
    int days, {
    String method = 'cash',
    String? customer,
    List<(String, int, String)>? lines,
  }) async {
    final id = newId();
    final r = e.sale(id, lines ?? [(a, 2, '10')]);
    await e.sales.post(
      e.ctx,
      SaleRequest(
        id: id,
        lines: r.lines,
        method: method,
        customerId: customer,
        electronicConfirmed: true,
        soldAt: ago(days).millisecondsSinceEpoch,
      ),
    );
    return id;
  }

  group('فاتورة قديمة', () {
    test('تُحسب في يومها: المبيعات والدفعة والربح', () async {
      await old(3);
      final (f, t) = day(3);
      final s = await e.cashbox.summary(f, t);
      expect((s.sales.count, s.netSales, s.saleCash), (1, m('20'), m('20')));
      expect(s.cogs, m('12'));
      final (f0, t0) = day(0);
      expect((await e.cashbox.summary(f0, t0)).netSales, m('0'));
      expect(await stock(a), 8);
      expect(await e.cashBalance(), m('20'));
    });

    test('لا تاريخ في المستقبل، ولا ليوم سابق بلا صلاحية', () async {
      await expectLater(old(-1), biz('المستقبل'));
      SaleRequest r(int days) => SaleRequest(
        id: newId(),
        lines: [SaleLineRequest(medicineId: a, qty: 1, unitPrice: m('10'))],
        method: 'cash',
        soldAt: ago(days).millisecondsSinceEpoch,
      );
      await expectLater(e.sales.post(e.cashier, r(1)), biz('فاتورة قديمة'));
      await e.sales.post(e.pharmacist, r(1));
    });
  });

  group('تعديل فاتورة بيع', () {
    test('كمية وصنف وطريقة دفع، ويوم البيع وحده يتغير', () async {
      final id = await old(2);
      final c = await e.sales.editCart(id);
      expect(c.total, m('20'));
      c.setQty(c.lines.single.key, 1);
      c.add(
        medicineId: b,
        name: 'ب',
        unitPrice: m('1.7'),
        allowDiscount: true,
        available: 10,
        qty: 2,
      );
      final r = await e.sales.edit(e.ctx, id, request(c, method: 'palpay'));
      expect((await stock(a), await stock(b)), (9, 8));
      expect(await e.cashBalance(), m('0'));
      expect(await e.electronicBalance(), m('13.4'));
      final (f, t) = day(2);
      final s = await e.cashbox.summary(f, t);
      expect((s.sales.count, s.sales.voided), (1, 0));
      expect((s.netSales, s.cogs), (m('13.4'), m('8')));
      expect((s.saleCash, s.saleElectronic), (m('0'), m('13.4')));
      final (f0, t0) = day(0);
      final today = await e.cashbox.summary(f0, t0);
      expect((today.netSales, today.cashOut), (m('0'), m('0')));

      final list = await e.sales.watchBetween(f, t).first;
      expect(list.single.invoice.id, r.invoiceId);
      final before = await e.sales.watchOne(id).first;
      expect((before.edited, before.voided), (true, true));
      expect(r.invoiceNo, '${before.invoice.invoiceNo}-2');
      expect((await e.sales.editOf(r.invoiceId))!.fromId, id);

      // القديمة لا تُعدل ولا تُلغى، والجديدة تُعدل وتُلغى.
      await expectLater(e.sales.editCart(id), biz('عُدّلت من قبل'));
      final c2 = await e.sales.editCart(r.invoiceId);
      final r2 = await e.sales.edit(e.ctx, r.invoiceId, request(c2));
      expect(r2.invoiceNo, '${before.invoice.invoiceNo}-3');
      expect(await e.cashBalance(), m('13.4'));
      await e.sales.voidInvoice(e.ctx, r2.invoiceId, 'x');
      expect((await stock(a), await stock(b)), (10, 10));
      expect(await e.cashBalance(), m('0'));
    });

    test('تغيير التاريخ ينقل الفاتورة ليومها', () async {
      final id = await old(0);
      final c = await e.sales.editCart(id);
      await e.sales.edit(
        e.ctx,
        id,
        request(c, soldAt: ago(5).millisecondsSinceEpoch),
      );
      final (f0, t0) = day(0);
      final (f5, t5) = day(5);
      expect((await e.cashbox.summary(f0, t0)).netSales, m('0'));
      expect((await e.cashbox.summary(f0, t0)).cashIn, m('0'));
      expect((await e.cashbox.summary(f0, t0)).cashOut, m('0'));
      expect(await e.cashbox.watchCashMovements(f0, t0).first, isEmpty);
      final s = await e.cashbox.summary(f5, t5);
      expect((s.netSales, s.saleCash), (m('20'), m('20')));
      expect(await stock(a), 8);
    });

    test('يبقى على تشغيلته وتكلفته ولو انتهت صلاحيتها بعد البيع', () async {
      final id = await old(1, lines: [(a, 3, '10')]);
      await e.db.customStatement('DROP TRIGGER trg_batches_no_update');
      await e.db.customStatement(
        "UPDATE batches SET expiry_date = '2020-01-31' WHERE medicine_id = ?",
        [a],
      );
      await e.opening(a, 5, cost: '7');
      final c = await e.sales.editCart(id);
      final r = await e.sales.edit(e.ctx, id, request(c, method: 'palpay'));
      expect((await e.sales.lines(r.invoiceId)).single.line.unitCost, 600);
      expect(await stock(a), 12);
      // الزيادة من الصالحة فقط، والإلغاء يعيد الكل.
      final c2 = await e.sales.editCart(r.invoiceId);
      c2.setQty(c2.lines.single.key, 5);
      final r2 = await e.sales.edit(e.ctx, r.invoiceId, request(c2));
      expect(
        (await e.sales.lines(r2.invoiceId))
            .map((l) => (l.line.qty, l.line.unitCost)),
        unorderedEquals([(3, 600), (2, 700)]),
      );
      expect((await e.meds.stockOf(a)).sellableQty, 3);
      await e.sales.voidInvoice(e.ctx, r2.invoiceId, 'x');
      expect(await stock(a), 15);
    });

    test('كل الكمية مباعة: يحذف السطر ويعيده بسعره', () async {
      final id = await old(0, lines: [(a, 10, '9')]);
      final c = await e.sales.editCart(id);
      c.setQty(c.lines.single.key, 0);
      expect(c.addToOriginal(a, null, 1, 4), isTrue);
      expect((c.lines.single.unitPrice, c.total), (m('9'), m('36')));
      await e.sales.edit(e.ctx, id, request(c));
      expect(await stock(a), 6);
      expect(await e.cashBalance(), m('36'));
    });

    test('زيادة التدوير والخصم يبقيان كما هما', () async {
      final id = newId();
      await e.sales.post(
        e.ctx,
        SaleRequest(
          id: id,
          lines: [SaleLineRequest(medicineId: b, qty: 7, unitPrice: m('1.7'))],
          method: 'cash',
          extra: m('0.1'),
        ),
      );
      final c = await e.sales.editCart(id);
      expect(c.total, m('12'));
      final cashier = e.cashier;
      await expectLater(
        e.sales.edit(cashier, id, request(c)),
        biz('ليس لديك صلاحية'),
      );
      final r = await e.sales.edit(e.ctx, id, request(c, method: 'palpay'));
      expect((await e.sales.watchOne(r.invoiceId).first).total, m('12'));

      final id2 = newId();
      await e.sales.post(e.ctx, e.sale(id2, [(a, 2, '10')], discount: '3'));
      final c2 = await e.sales.editCart(id2);
      expect((c2.discount, c2.total), (m('3'), m('17')));
    });

    test('صنف قُسمت علبته: تُعدل دفعته وكميته بالوحدة الجديدة', () async {
      final x = await e.meds.create(
        e.ctx,
        MedicineInput(
          tradeName: 'علب',
          unit: 'علبة',
          purchasePrice: m('20'),
          salePrice: m('34'),
        ),
      );
      await e.opening(x, 5, cost: '20');
      final id = await old(1, lines: [(x, 2, '34')]);
      await e.stock.splitBox(
        e.ctx,
        medicineId: x,
        pieces: 20,
        piecePrice: m('1.7'),
      );
      expect(await stock(x), 60);
      final c = await e.sales.editCart(id);
      final r = await e.sales.edit(e.ctx, id, request(c, method: 'palpay'));
      expect(await stock(x), 60);
      final c2 = await e.sales.editCart(r.invoiceId);
      final l = c2.lines.single;
      expect((l.unit, l.factor, l.qty), ('علبة', 20, 2));
      c2.setQty(l.key, 1);
      await e.sales.edit(e.ctx, r.invoiceId, request(c2));
      expect(await stock(x), 80);
    });

    test('الآجل: الدين والسقف وكشف الحساب', () async {
      final cust = await e.customers.create(
        e.ctx,
        CustomerInput(name: 'سعيد', creditLimit: m('20')),
      );
      final id = await old(4, method: 'credit', customer: cust);
      final c = await e.sales.editCart(id);
      expect(c.customerName, 'سعيد');
      c.setQty(c.lines.single.key, 3);
      await expectLater(
        e.sales.edit(e.ctx, id, request(c, method: 'credit')),
        biz('سقف'),
      );
      expect(await e.customers.balance(cust), m('20')); // لم يتغير شيء
      await e.customers.recordCollection(
        e.ctx,
        id: newId(),
        customerId: cust,
        amount: m('15'),
        method: 'cash',
      );
      c.setQty(c.lines.single.key, 1);
      await expectLater(
        e.sales.edit(e.ctx, id, request(c, method: 'credit')),
        biz('اعكس دفعة التحصيل'),
      );
      await expectLater(
        e.sales.edit(e.ctx, id, request(c, method: 'cash')),
        biz('اعكس دفعة التحصيل'),
      );
      c.setQty(c.lines.single.key, 2);
      c.setDiscount(m('2'));
      final r = await e.sales.edit(e.ctx, id, request(c, method: 'credit'));
      expect(await e.customers.balance(cust), m('3'));
      final st = await e.customers.statement(cust);
      expect(st, hasLength(2)); // النسخة المعدلة والتحصيل فقط
      expect(st.last.balance, m('3'));
      expect((await e.sales.watchOne(r.invoiceId).first).total, m('18'));
    });

    test('نقد صُرف من الصندوق لا يُرد', () async {
      final id = await old(1);
      await e.cashbox.recordCashOperation(
        e.ctx,
        kind: 'withdrawal',
        note: 'x',
        amount: m('15'),
      );
      final c = await e.sales.editCart(id);
      c.setQty(c.lines.single.key, 1);
      await expectLater(
        e.sales.edit(e.ctx, id, request(c)),
        biz('الصندوق النقدي لا يكفي'),
      );
      c.setQty(c.lines.single.key, 2);
      c.setDiscount(m('4'));
      await e.sales.edit(e.ctx, id, request(c));
      expect(await e.cashBalance(), m('1'));
    });
  });
}
