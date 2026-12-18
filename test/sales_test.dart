import 'package:flutter_test/flutter_test.dart';
import 'package:pharmaflow/core/errors.dart';
import 'package:pharmaflow/core/ids.dart';
import 'package:pharmaflow/core/money.dart';
import 'package:pharmaflow/data/repo/customers_repo.dart';
import 'package:pharmaflow/data/repo/sales_service.dart';

import 'phase2_helpers.dart';

Matcher bizError(String text) => throwsA(
  isA<BusinessException>().having((e) => e.message, 'message', contains(text)),
);

void main() {
  late Env e;
  late String panadol, vit;
  setUp(() async {
    e = await Env.create();
    panadol = await e.medicine('بنادول', sale: '12.50', cost: '7.30');
    vit = await e.medicine(
      'فيتامين',
      sale: '20',
      cost: '11',
      allowDiscount: false,
    );
  });
  tearDown(() => e.db.close());

  test('بيع نقدي: FEFO عبر تشغيلتين، إجماليات وتكلفة وربح دقيقة', () async {
    await e.opening(panadol, 2, expiry: '01/2027', cost: '7.00', batch: 'S');
    await e.opening(panadol, 10, expiry: '01/2029', cost: '7.60', batch: 'L');
    await e.opening(vit, 5);
    final r = await e.sales.post(
      e.cashier,
      e.sale(newId(), [(panadol, 3, '12.50'), (vit, 1, '20')]),
    );
    final inv = await e.sales.watchOne(r.invoiceId).first;
    expect(inv.total, Money.parse('57.50'));
    expect(inv.paid, Money.parse('57.50'));
    // التكلفة: 2×7.00 + 1×7.60 + 1×6.00 = 27.60
    expect(inv.cost, Money.parse('27.60'));
    expect(inv.profit, Money.parse('29.90'));
    final lines = await e.sales.lines(r.invoiceId);
    expect(lines.map((l) => '${l.medicineName}:${l.batchNo}:${l.line.qty}'), [
      'بنادول:S:2',
      'بنادول:L:1',
      'فيتامين:B:1',
    ]);
    expect(await e.cashBalance(), Money.parse('57.50'));
    expect((await e.meds.stockOf(panadol)).sellableQty, 9);
    expect(r.invoiceNo, endsWith('-000001'));
  });

  test('لا يُباع المنتهي، ورسالة الكمية الصالحة واضحة', () async {
    await e.expiredBatch(panadol, 50);
    await e.opening(panadol, 2);
    expect(
      () => e.sales.post(e.ctx, e.sale(newId(), [(panadol, 3, '12.50')])),
      bizError('الصالحة للبيع من "بنادول" هي 2 فقط'),
    );
    final r = await e.sales.post(
      e.ctx,
      e.sale(newId(), [(panadol, 2, '12.50')]),
    );
    final lines = await e.sales.lines(r.invoiceId);
    expect(lines.single.batchNo, 'B');
  });

  test('فشل أي سطر يلغي الفاتورة كاملة (لا حفظ جزئي)', () async {
    await e.opening(panadol, 5);
    await e.opening(vit, 1);
    expect(
      () => e.sales.post(
        e.ctx,
        e.sale(newId(), [(panadol, 2, '12.50'), (vit, 2, '20')]),
      ),
      bizError('فيتامين'),
    );
    expect(await e.db.select(e.db.salesInvoices).get(), isEmpty);
    expect(await e.db.select(e.db.payments).get(), isEmpty);
    expect((await e.meds.stockOf(panadol)).sellableQty, 5);
    expect(await e.db.getSetting('invoice_seq'), isNull); // الرقم لم يُستهلك
  });

  test('الضغط المزدوج على "إتمام البيع" لا يكرر الفاتورة', () async {
    await e.opening(panadol, 5);
    final req = e.sale(newId(), [(panadol, 1, '12.50')]);
    final a = await e.sales.post(e.ctx, req);
    final b = await e.sales.post(e.ctx, req);
    expect(b.alreadyPosted, isTrue);
    expect(b.invoiceNo, a.invoiceNo);
    expect(await e.db.select(e.db.salesInvoices).get(), hasLength(1));
    expect(await e.cashBalance(), Money.parse('12.50'));
    expect((await e.meds.stockOf(panadol)).sellableQty, 4);
  });

  test('أرقام الفواتير متسلسلة لكل جهاز', () async {
    await e.opening(panadol, 5);
    final n1 = (await e.sales.post(
      e.ctx,
      e.sale(newId(), [(panadol, 1, '12.50')]),
    )).invoiceNo;
    final n2 = (await e.sales.post(
      e.ctx,
      e.sale(newId(), [(panadol, 1, '12.50')]),
    )).invoiceNo;
    expect(n1, endsWith('000001'));
    expect(n2, endsWith('000002'));
    expect(n1.split('-').first, n2.split('-').first);
  });

  group('الدفع الإلكتروني', () {
    for (final method in ['palpay', 'jawwal_pay', 'bank_transfer', 'usdt']) {
      test(
        '$method: لا يكتمل قبل "وصلني الإشعار"، ولا يدخل الصندوق النقدي',
        () async {
          await e.opening(panadol, 5);
          expect(
            () => e.sales.post(
              e.ctx,
              e.sale(newId(), [(panadol, 1, '12.50')], method: method),
            ),
            bizError('وصلني الإشعار'),
          );
          expect(await e.db.select(e.db.salesInvoices).get(), isEmpty);
          final r = await e.sales.post(
            e.ctx,
            e.sale(
              newId(),
              [(panadol, 1, '12.50')],
              method: method,
              confirmed: true,
            ),
          );
          final pay = await e.db.select(e.db.payments).getSingle();
          expect(pay.method, method);
          expect(pay.confirmedAt, isNotNull);
          expect(pay.sourceId, r.invoiceId);
          expect(pay.createdBy, e.ctx.userId);
          expect(pay.deviceId, e.ctx.deviceId);
          expect(await e.cashBalance(), const Money.zero());
          expect(await e.electronicBalance(), Money.parse('12.50'));
        },
      );
    }
  });

  group('البيع الآجل', () {
    test('يتطلب زبونًا، لا يدخل الصندوق، ويزيد دين الزبون', () async {
      await e.opening(panadol, 5);
      expect(
        () => e.sales.post(
          e.ctx,
          e.sale(newId(), [(panadol, 1, '12.50')], method: 'credit'),
        ),
        bizError('يتطلب اختيار الزبون'),
      );
      final c = await e.customers.create(
        e.ctx,
        const CustomerInput(name: 'أبو محمد'),
      );
      await e.sales.post(
        e.ctx,
        e.sale(
          newId(),
          [(panadol, 2, '12.50')],
          method: 'credit',
          customerId: c,
        ),
      );
      expect(await e.customers.balance(c), Money.parse('25'));
      expect(await e.cashBalance(), const Money.zero());
      expect(await e.db.select(e.db.payments).get(), isEmpty);
    });

    test('سقف الدين يُحترم', () async {
      await e.opening(panadol, 10);
      final c = await e.customers.create(
        e.ctx,
        CustomerInput(name: 'زبون', creditLimit: Money.parse('30')),
      );
      await e.sales.post(
        e.ctx,
        e.sale(
          newId(),
          [(panadol, 2, '12.50')],
          method: 'credit',
          customerId: c,
        ),
      );
      expect(
        () => e.sales.post(
          e.ctx,
          e.sale(
            newId(),
            [(panadol, 1, '12.50')],
            method: 'credit',
            customerId: c,
          ),
        ),
        bizError('تجاوز سقف الدين'),
      );
    });
  });

  group('الخصم', () {
    test('الكاشير لا يمنح خصمًا', () async {
      await e.opening(panadol, 5);
      expect(
        () => e.sales.post(
          e.cashier,
          e.sale(newId(), [(panadol, 1, '12.50')], discount: '1'),
        ),
        bizError('منح خصم'),
      );
    });

    test(
      'الخصم فقط على الأصناف المسموحة، والإجمالي = المجموع − الخصم',
      () async {
        await e.opening(panadol, 5);
        await e.opening(vit, 5);
        expect(
          () => e.sales.post(
            e.ctx,
            e.sale(newId(), [
              (panadol, 1, '12.50'),
              (vit, 1, '20'),
            ], discount: '12.51'),
          ),
          bizError('أكبر من المسموح'),
        );
        final r = await e.sales.post(
          e.ctx,
          e.sale(newId(), [
            (panadol, 2, '12.50'),
            (vit, 1, '20'),
          ], discount: '2.35'),
        );
        final inv = await e.sales.watchOne(r.invoiceId).first;
        expect(inv.invoice.subtotal, 4500);
        expect(inv.invoice.discount, 235);
        expect(inv.total, Money.parse('42.65'));
        expect(await e.cashBalance(), Money.parse('42.65'));
      },
    );
  });

  group('إلغاء فاتورة البيع', () {
    test('يعيد المخزون ويعكس الدفعة، والفاتورة الأصلية تبقى', () async {
      await e.opening(panadol, 5);
      final r = await e.sales.post(
        e.ctx,
        e.sale(newId(), [(panadol, 3, '12.50')]),
      );
      expect(
        () => e.sales.voidInvoice(e.cashier, r.invoiceId, 'x'),
        bizError('صلاحية'),
      );
      await e.sales.voidInvoice(e.ctx, r.invoiceId, 'الزبون أرجع البضاعة');
      expect((await e.meds.stockOf(panadol)).sellableQty, 5);
      expect(await e.cashBalance(), const Money.zero());
      final inv = await e.sales.watchOne(r.invoiceId).first;
      expect(inv.voided, isTrue);
      expect(inv.total, Money.parse('37.50'));
      expect(inv.profit, const Money.zero());
      expect(
        (await e.sales.voidOf(r.invoiceId))!.reason,
        'الزبون أرجع البضاعة',
      );
      expect(
        () => e.sales.voidInvoice(e.ctx, r.invoiceId, 'مجددًا'),
        bizError('ملغاة مسبقًا'),
      );
      // كل الحركات محفوظة: بيع + عكس
      final moves = await e.db.select(e.db.stockMovements).get();
      expect(moves.map((m) => '${m.type}:${m.qtyDelta}'), [
        'opening:5',
        'sale:-3',
        'reversal:3',
      ]);
    });

    test('إلغاء فاتورة آجلة يُسقط الدين', () async {
      await e.opening(panadol, 5);
      final c = await e.customers.create(e.ctx, const CustomerInput(name: 'ز'));
      final r = await e.sales.post(
        e.ctx,
        e.sale(
          newId(),
          [(panadol, 1, '12.50')],
          method: 'credit',
          customerId: c,
        ),
      );
      await e.sales.voidInvoice(e.ctx, r.invoiceId, 'خطأ');
      expect(await e.customers.balance(c), const Money.zero());
    });

    test('ملخص اليوم يستثني الملغاة ويفصل طرق الدفع', () async {
      await e.opening(panadol, 10);
      await e.sales.post(e.ctx, e.sale(newId(), [(panadol, 1, '12.50')]));
      await e.sales.post(
        e.ctx,
        e.sale(
          newId(),
          [(panadol, 2, '12.50')],
          method: 'palpay',
          confirmed: true,
        ),
      );
      final v = await e.sales.post(
        e.ctx,
        e.sale(newId(), [(panadol, 1, '12.50')]),
      );
      await e.sales.voidInvoice(e.ctx, v.invoiceId, 'x');
      final (from, to) = dayRangeMs(DateTime.now());
      final s = await e.sales.watchSummary(from, to).first;
      expect(s.count, 2);
      expect(s.total, Money.parse('37.50'));
      expect(s.byMethod['cash'], Money.parse('12.50'));
      expect(s.byMethod['palpay'], Money.parse('25'));
    });
  });

  test('كل عمليات البيع تدخل طابور المزامنة', () async {
    await e.opening(panadol, 5);
    final r = await e.sales.post(
      e.ctx,
      e.sale(newId(), [(panadol, 1, '12.50')]),
    );
    final q = await e.db
        .customSelect(
          "SELECT entity_table FROM sync_outbox WHERE entity_id IN "
          "(SELECT id FROM sales_invoices UNION SELECT id FROM sales_invoice_lines "
          "UNION SELECT id FROM payments UNION SELECT id FROM stock_movements WHERE type='sale')",
        )
        .get();
    expect(q.map((x) => x.read<String>('entity_table')).toSet(), {
      'sales_invoices',
      'sales_invoice_lines',
      'payments',
      'stock_movements',
    });
    expect(r.invoiceId, isNotEmpty);
  });
}
