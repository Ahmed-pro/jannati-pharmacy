import 'package:flutter_test/flutter_test.dart';
import 'package:pharmaflow/core/dates.dart';
import 'package:pharmaflow/core/errors.dart';
import 'package:pharmaflow/core/ids.dart';
import 'package:pharmaflow/core/money.dart';
import 'package:pharmaflow/data/repo/medicines_repo.dart';
import 'package:pharmaflow/data/repo/purchases_service.dart';
import 'package:pharmaflow/data/repo/sales_service.dart';
import 'package:pharmaflow/data/repo/suppliers_repo.dart';

import 'phase2_helpers.dart';

Matcher bizError(String text) => throwsA(
  isA<BusinessException>().having((e) => e.message, 'message', contains(text)),
);

void main() {
  late Env e;
  setUp(() async => e = await Env.create());
  tearDown(() => e.db.close());

  group('الأصناف', () {
    test('إضافة وتعديل مع رفع النسخة، ورفض التعديل على نسخة قديمة', () async {
      final id = await e.medicine('بنادول', sale: '12.50');
      final m = await e.meds.get(id);
      expect(m.rev, 1);
      final input = MedicineInput(
        tradeName: 'بنادول اكسترا',
        purchasePrice: Money.parse('8'),
        salePrice: Money.parse('14'),
      );
      await e.meds.update(e.ctx, id, 1, input);
      expect((await e.meds.get(id)).rev, 2);
      expect((await e.meds.get(id)).salePrice, 1400);
      expect(() => e.meds.update(e.ctx, id, 1, input), bizError('من مكان آخر'));
    });

    test('الباركود المكرر برسالة واضحة', () async {
      await e.medicine('أ', barcode: '111');
      expect(
        () => e.medicine('ب', barcode: '111'),
        bizError('هذا الباركود لدواء آخر: أ'),
      );
    });

    test('الكاشير لا يضيف أصنافًا', () async {
      expect(
        () => e.meds.create(
          e.cashier,
          MedicineInput(
            tradeName: 'x',
            purchasePrice: Money(1),
            salePrice: Money(2),
          ),
        ),
        bizError('صلاحية'),
      );
    });

    test('البحث بالاسم التجاري والعلمي والباركود مع الكميات', () async {
      final id = await e.meds.create(
        e.ctx,
        MedicineInput(
          tradeName: 'Augmentin',
          scientificName: 'Amoxicillin',
          barcode: '6291',
          purchasePrice: Money(500),
          salePrice: Money(900),
        ),
      );
      await e.opening(id, 7);
      for (final q in ['augm', 'amoxi', '6291']) {
        final r = await e.meds.searchStock(q);
        expect(r.single.medicine.id, id, reason: q);
        expect(r.single.sellableQty, 7);
      }
    });
  });

  group('المخزون والتنبيهات', () {
    test('رصيد افتتاحي، تلف، تسوية جرد — كلها حركات موثقة', () async {
      final m = await e.medicine('دواء');
      final b = await e.opening(m, 20);
      await e.stock.recordDamage(e.ctx, batchId: b, qty: 3, reason: 'كسر');
      expect(await e.db.batchQty(b), 17);
      expect(
        () => e.stock.recordDamage(e.ctx, batchId: b, qty: 18, reason: 'x'),
        bizError('17 فقط'),
      );
      final delta = await e.stock.recordCount(
        e.ctx,
        batchId: b,
        countedQty: 15,
        reason: 'جرد',
      );
      expect(delta, -2);
      expect(await e.db.batchQty(b), 15);
      final types = (await e.db.select(e.db.stockMovements).get()).map(
        (m) => '${m.type}:${m.qtyDelta}',
      );
      expect(types, ['opening:20', 'damage:-3', 'adjustment:-2']);
      expect(
        () =>
            e.stock.recordCount(e.ctx, batchId: b, countedQty: 15, reason: 'x'),
        bizError('المسجلة نفسها'),
      );
    });

    test('تنبيهات: نقص، قرب انتهاء، منتهي', () async {
      final low = await e.medicine('نقص', minStock: 5);
      await e.opening(low, 5);
      final near = await e.medicine('قريب');
      await e.opening(near, 3, expiry: addDays(todayLocal(), 30));
      final exp = await e.medicine('منتهي');
      await e.expiredBatch(exp, 4);
      await e.opening(exp, 10);
      final ok = await e.medicine('سليم', minStock: 2);
      await e.opening(ok, 50);

      final counts = await e.meds.watchAlertCounts().first;
      expect(counts.lowStock, 1);
      expect(counts.nearExpiry, 1);
      expect(counts.expired, 1);

      Future<List<String>> names(StockFilter f) async =>
          (await e.meds.watchStock(filter: f).first)
              .map((s) => s.medicine.tradeName)
              .toList();
      expect(await names(StockFilter.lowStock), ['نقص']);
      expect(await names(StockFilter.nearExpiry), ['قريب']);
      expect(await names(StockFilter.expired), ['منتهي']);
      final s = await e.meds.stockOf(exp);
      expect(s.totalQty, 14);
      expect(s.sellableQty, 10); // المنتهي لا يُحسب صالحًا للبيع
    });

    test('رصيد افتتاحي بتاريخ غير صحيح يُرفض', () async {
      final m = await e.medicine('x');
      expect(() => e.opening(m, 1, expiry: '13/2027'), bizError('غير صحيح'));
    });
  });

  group('المشتريات والموردون', () {
    Future<(String, String, String)> setup() async {
      final s = await e.suppliers.create(
        e.ctx,
        const SupplierInput(name: 'مستودع الأمل'),
      );
      final m1 = await e.medicine('أموكسيل', cost: '5');
      final m2 = await e.medicine('فولتارين', cost: '3');
      // رصيد افتتاحي 100 ليغطي الدفع النقدي.
      await e.fundCash('100');
      return (s, m1, m2);
    }

    PurchaseDraft draft(
      String s,
      String m1,
      String m2, {
      String paid = '0',
      String method = 'cash',
      String? id,
    }) => PurchaseDraft(
      id: id,
      supplierId: s,
      supplierInvoiceNo: 'INV-7',
      invoiceDate: todayLocal(),
      lines: [
        PurchaseLineInput(
          medicineId: m1,
          batchNo: 'A1',
          expiryInput: '06/2028',
          qty: 10,
          unitCost: Money.parse('4.75'),
        ),
        PurchaseLineInput(
          medicineId: m2,
          batchNo: 'F9',
          expiryInput: '01/2029',
          qty: 4,
          unitCost: Money.parse('3.10'),
        ),
      ],
      paidAmount: Money.parse(paid),
      paidMethod: method,
    );

    test('كشف المورد: التعديل لا يكرر الفاتورة، والدفعة الخطأ تُحذف', () async {
      final (s, m1, m2) = await setup();
      final first = await e.purchases.post(e.ctx, draft(s, m1, m2, paid: '30'));
      await e.purchases.edit(
        e.ctx,
        first,
        draft(s, m1, m2, paid: '20', id: newId()),
      );
      var st = await e.suppliers.statement(s);
      expect(st.map((x) => x.kind), ['purchase', 'payment']);
      expect(st.last.balance, Money.parse('39.90'));
      final pid = newId();
      for (var i = 0; i < 2; i++) {
        await e.suppliers.recordPayment(
          e.ctx,
          id: pid,
          supplierId: s,
          amount: Money.parse('15'),
          method: 'cash',
        );
      }
      expect(await e.suppliers.balance(s), Money.parse('24.90'));
      await expectLater(
        () => e.suppliers.reversePayment(e.cashier, pid, 'خطأ'),
        throwsA(isA<BusinessException>()),
      );
      await e.suppliers.reversePayment(e.ctx, pid, 'مبلغ خاطئ');
      expect(await e.suppliers.balance(s), Money.parse('39.90'));
      expect(await e.cashBalance(), Money.parse('80'));
      st = await e.suppliers.statement(s);
      expect(st.map((x) => (x.kind, x.removed)), [
        ('purchase', false),
        ('payment', false),
        ('payment', true),
      ]);
      expect(st.last.balance, Money.parse('39.90'));
    });

    test('ترحيل فاتورة شراء: تشغيلات + حركات + دفعة + دين المورد', () async {
      final (s, m1, m2) = await setup();
      final id = await e.purchases.post(e.ctx, draft(s, m1, m2, paid: '30'));
      // 10×4.75 + 4×3.10 = 47.50 + 12.40 = 59.90
      final p = await e.purchases.watchOne(id).first;
      expect(p.total, Money.parse('59.90'));
      expect(p.paid, Money.parse('30'));
      expect(p.remaining, Money.parse('29.90'));
      expect(await e.suppliers.balance(s), Money.parse('29.90'));
      expect((await e.meds.stockOf(m1)).sellableQty, 10);
      expect((await e.meds.get(m1)).purchasePrice, 475); // آخر سعر شراء
      expect(await e.cashBalance(), Money.parse('70'));
      final lines = await e.purchases.lines(id);
      expect(lines.map((l) => '${l.medicineName}:${l.batchNo}:${l.expiry}'), [
        'أموكسيل:A1:2028-06-30',
        'فولتارين:F9:2029-01-31',
      ]);
    });

    test('ترحيل نفس المسودة مرتين لا يكرر الفاتورة', () async {
      final (s, m1, m2) = await setup();
      final d = draft(s, m1, m2, paid: '10');
      await e.purchases.post(e.ctx, d);
      await e.purchases.post(e.ctx, d);
      expect(await e.db.select(e.db.purchaseInvoices).get(), hasLength(1));
      expect((await e.meds.stockOf(m1)).sellableQty, 10);
      expect(await e.cashBalance(), Money.parse('90'));
    });

    test('قيود الشراء: منتهي الصلاحية، مدفوع أكبر من الإجمالي', () async {
      final (s, m1, m2) = await setup();
      expect(
        () => e.purchases.post(
          e.ctx,
          PurchaseDraft(
            supplierId: s,
            invoiceDate: todayLocal(),
            lines: [
              PurchaseLineInput(
                medicineId: m1,
                batchNo: 'X',
                expiryInput: '01/2020',
                qty: 1,
                unitCost: Money(1),
              ),
            ],
          ),
        ),
        bizError('منتهي'),
      );
      expect(
        () => e.purchases.post(e.ctx, draft(s, m1, m2, paid: '60')),
        bizError('أكبر من إجمالي'),
      );
      expect(await e.db.select(e.db.purchaseInvoices).get(), isEmpty);
      expect(await e.db.select(e.db.batches).get(), isEmpty);
    });

    test('دفعة المورد لا تتجاوز المستحق، وكشف الحساب برصيد جارٍ', () async {
      final (s, m1, m2) = await setup();
      await e.purchases.post(e.ctx, draft(s, m1, m2, paid: '9.90'));
      expect(
        () => e.suppliers.recordPayment(
          e.ctx,
          supplierId: s,
          amount: Money.parse('50.01'),
          method: 'cash',
        ),
        bizError('أكبر من المستحق'),
      );
      await e.suppliers.recordPayment(
        e.ctx,
        supplierId: s,
        amount: Money.parse('20'),
        method: 'bank_transfer',
      );
      expect(await e.suppliers.balance(s), Money.parse('30'));
      final st = await e.suppliers.statement(s);
      expect(st.map((x) => x.balance.toPlainString()), [
        '59.90',
        '50.00',
        '30.00',
      ]);
      // الدفعة البنكية لا تُحسب من الصندوق النقدي
      expect(await e.cashBalance(), Money.parse('90.10'));
      expect(await e.electronicBalance(), -Money.parse('20'));
    });

    test('إلغاء فاتورة شراء: عكس المخزون والدفعة، الأصل محفوظ', () async {
      final (s, m1, m2) = await setup();
      final id = await e.purchases.post(e.ctx, draft(s, m1, m2, paid: '30'));
      await e.purchases.voidInvoice(e.ctx, id, 'خطأ في الإدخال');
      expect((await e.meds.stockOf(m1)).totalQty, 0);
      expect(await e.suppliers.balance(s), const Money.zero());
      expect(await e.cashBalance(), Money.parse('100'));
      final p = await e.purchases.watchOne(id).first;
      expect(p.voided, isTrue);
      expect(p.total, Money.parse('59.90')); // الفاتورة الأصلية كما هي
      expect(
        () => e.purchases.voidInvoice(e.ctx, id, 'مرة ثانية'),
        bizError('ملغاة مسبقًا'),
      );
    });

    test('الدفع النقدي للمورد لا يتجاوز رصيد الصندوق', () async {
      final (s, m1, m2) = await setup();
      await e.cashbox.recordCashOperation(
        e.ctx,
        kind: 'withdrawal',
        amount: Money.parse('95'),
        note: 'إيداع بنكي',
      );
      expect(
        () => e.purchases.post(e.ctx, draft(s, m1, m2, paid: '10')),
        bizError('رصيد الصندوق النقدي لا يكفي'),
      );
      expect(await e.db.select(e.db.purchaseInvoices).get(), isEmpty);
      // نفس الفاتورة بدفع بنكي تمر، ودفعة نقدية للمورد فوق الرصيد تُرفض.
      await e.purchases.post(
        e.ctx,
        draft(s, m1, m2, paid: '10', method: 'bank_transfer'),
      );
      expect(
        () => e.suppliers.recordPayment(
          e.ctx,
          supplierId: s,
          amount: Money.parse('6'),
          method: 'cash',
        ),
        bizError('رصيد الصندوق النقدي لا يكفي'),
      );
      expect(await e.cashBalance(), Money.parse('5'));
    });

    test('لا يُلغى شراء بيع جزء من بضاعته', () async {
      final (s, m1, m2) = await setup();
      final id = await e.purchases.post(e.ctx, draft(s, m1, m2));
      await e.sales.post(e.ctx, e.sale(newId(), [(m1, 1, '10')]));
      expect(
        () => e.purchases.voidInvoice(e.ctx, id, 'x'),
        bizError('بيع أو صُرف جزء من "أموكسيل"'),
      );
      // لا أثر جزئي
      expect(await e.db.select(e.db.purchaseInvoiceVoids).get(), isEmpty);
      expect((await e.meds.stockOf(m1)).sellableQty, 9);
    });
  });

  test('dayRange', () {
    final (a, b) = dayRangeMs(DateTime(2026, 12, 18, 15));
    expect(b - a, 24 * 3600 * 1000);
  });
}
