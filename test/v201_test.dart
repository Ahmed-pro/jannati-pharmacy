import 'dart:math';

import 'package:drift/drift.dart' show Variable;
import 'package:flutter_test/flutter_test.dart';
import 'package:pharmaflow/core/clock.dart';
import 'package:pharmaflow/core/dates.dart';
import 'package:pharmaflow/core/ids.dart';
import 'package:pharmaflow/core/money.dart';
import 'package:pharmaflow/data/import/medicine_import.dart';
import 'package:pharmaflow/data/import/xlsx.dart';
import 'package:pharmaflow/data/integrity.dart';
import 'package:pharmaflow/data/repo/customers_repo.dart';
import 'package:pharmaflow/data/repo/medicines_repo.dart';
import 'package:pharmaflow/data/repo/sales_service.dart';
import 'package:pharmaflow/data/repo/stock_service.dart';
import 'package:pharmaflow/data/repo/suppliers_repo.dart';
import 'package:pharmaflow/data/reports/report.dart';
import 'package:pharmaflow/data/reports/reports_service.dart';

import 'phase2_helpers.dart';
import 'v112_test.dart' show request;

Money m(String s) => Money.parse(s, allowNegative: true);

/// ساعة على يوم آخر: للإلغاء والتلف في يوم غير يوم البيع.
class DayClock extends Clock {
  DayClock(this.ms);
  int ms;
  @override
  int nowMs() => ms;
}

String line(Report r, String label) =>
    r.summary.firstWhere((l) => l.label == label).value;
bool has(Report r, String label) => r.summary.any((l) => l.label == label);
ReportTable table(Report r, String title) =>
    r.tables.firstWhere((t) => t.title.startsWith(title));
Money cell(String s) =>
    s.isEmpty ? const Money.zero() : m(s.replaceAll(',', ''));
Money column(ReportTable t, int i) =>
    t.rows.fold(const Money.zero(), (a, r) => a + cell(r[i]));
int counts(ReportTable t, int i) =>
    t.rows.fold(0, (a, r) => a + int.parse(r[i]));

void main() {
  late Env e;
  late ReportsService reports;
  setUp(() async {
    e = await Env.create();
    reports = ReportsService(e.db);
  });
  tearDown(() => e.db.close());

  final now = DateTime.now();
  DateTime ago(int days, [int hour = 12]) =>
      DateTime(now.year, now.month, now.day - days, hour);
  (int, int) day(int d) => dayRangeMs(ago(d));
  ReportPeriod period(int from, int to) =>
      ReportPeriod.days(formatDate(ago(from)), formatDate(ago(to)));
  SalesService salesAt(int d, [int hour = 13]) =>
      SalesService(e.db, clock: DayClock(ago(d, hour).millisecondsSinceEpoch));

  group('استيراد دواء مؤرشف', () {
    Future<void> archive(String id) async =>
        e.meds.setArchived(e.ctx, id, (await e.meds.get(id)).rev, true);
    List<String> row(String name, {String code = '', String qty = '5'}) => [
      name, '', code, '6', '10', '', 'N', '12/2099', qty, 'علبة', //
    ];
    Future<ImportPlan> plan(List<List<String>> rows) =>
        MedicineImporter(e.db).plan(writeXlsx([importColumns, ...rows]));

    test('يرجع للبيع مع كميته، ويظهر ذلك قبل الاستيراد', () async {
      final byCode = await e.medicine('Amoxil', barcode: '111');
      final byName = await e.medicine('Brufen');
      final empty = await e.medicine('Celebrex');
      await e.opening(byCode, 3);
      for (final id in [byCode, byName, empty]) {
        await archive(id);
      }
      final p = await plan([
        row('Amoxil 500', code: '111'),
        row('brufen'),
        row('Celebrex', qty: '0'),
        row('جديد'),
      ]);
      expect(p.errors, isEmpty);
      expect((p.newCount, p.restored.length), (1, 3));
      expect(p.restored.map((r) => r.leftover), ['3', null, null]);
      await MedicineImporter(e.db).apply(e.ctx, p);
      final all = {
        for (final s in await e.meds.watchStock().first)
          s.medicine.id: s.sellableQty,
      };
      expect((all[byCode], all[byName], all[empty]), (8, 5, 0));
      expect(all, hasLength(4));
    });

    test('المتاح للبيع أولى من المؤرشف بنفس الباركود أو الاسم', () async {
      final old = await e.medicine('Amoxil', barcode: '111');
      await archive(old);
      final live = await e.medicine('Amoxil', barcode: '222');
      final p = await plan([row('Amoxil', code: '111')]);
      expect(p.errors, isEmpty);
      expect(p.rows.single.existingId, live);
      expect(p.restored, isEmpty);
    });

    test('باركود المؤرشف صار لصنف آخر: خطأ واضح قبل الاستيراد', () async {
      final old = await e.medicine('Amoxil', barcode: '111');
      await archive(old);
      await e.medicine('Zinnat', barcode: '111');
      final p = await plan([row('Amoxil')]);
      expect(p.errors.single, contains('مستعمل الآن لـ«Zinnat»'));
    });
  });

  test('المؤرشف وفيه كمية: لا في التنبيهات ولا في تقارير الصلاحية', () async {
    final near = formatDate(now.add(const Duration(days: 20)));
    final a = await e.medicine('A');
    final b = await e.medicine('B');
    for (final id in [a, b]) {
      await e.opening(id, 4, expiry: near);
      await e.expiredBatch(id, 2);
    }
    await e.meds.setArchived(e.ctx, a, (await e.meds.get(a)).rev, true);
    final c = await e.meds.watchAlertCounts().first;
    expect((c.nearExpiry, c.expired), (1, 1));
    for (final (f, r) in [
      (StockFilter.nearExpiry, await reports.nearExpiryReport()),
      (StockFilter.expired, await reports.expiredReport()),
    ]) {
      final list = await e.meds.watchStock(filter: f).first;
      expect(list.map((x) => x.medicine.id), [b]);
      expect(r.tables.single.rows.map((x) => x.first), ['B']);
    }
  });

  test('قائمة المخزون تعرض كل الأدوية، لا أول 200 فقط', () async {
    for (var i = 0; i < 230; i++) {
      await e.medicine('دواء $i', barcode: '9$i');
    }
    expect(await e.meds.watchStock().first, hasLength(230));
  });

  group('البحث', () {
    test('الأدوية: أ/ا و ة/ه و ى/ي، والكلمات بأي ترتيب', () async {
      await e.medicine('أكامول فورت 500', barcode: '7290001');
      await e.medicine('قطرة عين مرطبة');
      await e.medicine('حلوى إيبوبروفين');
      await e.medicine('خصم 50% فيتامين');
      await e.medicine('بنادول 250', barcode: '6500111');
      Future<List<String>> find(String q) async => [
        for (final s in await e.meds.searchStock(q)) s.medicine.tradeName,
      ];
      for (final (q, name) in [
        ('اكامول', 'أكامول فورت 500'),
        ('500 اكامول', 'أكامول فورت 500'),
        ('أكامول', 'أكامول فورت 500'),
        ('قطره', 'قطرة عين مرطبة'),
        ('مرطبه  قطرة', 'قطرة عين مرطبة'),
        ('حلوي', 'حلوى إيبوبروفين'),
        ('ايبو', 'حلوى إيبوبروفين'),
        ('50%', 'خصم 50% فيتامين'),
        ('7290001', 'أكامول فورت 500'),
        ('بنادول 25', 'بنادول 250'),
      ]) {
        expect(await find(q), [name], reason: q);
      }
      expect(await find('اكامول قطره'), isEmpty);
      // رقم الجرعة لا يطابق باركودًا.
      expect(await find('بنادول 500'), isEmpty);
      expect(await find(''), hasLength(5));
    });

    test('الزبائن والموردون والفواتير بنفس الطريقة', () async {
      final c = await e.customers.create(
        e.ctx,
        const CustomerInput(name: 'أحمد أبو سارة', phone: '0599123456'),
      );
      await e.suppliers.create(e.ctx, const SupplierInput(name: 'شركة الأمل'));
      expect(await e.customers.search('ساره احمد'), hasLength(1));
      expect(await e.customers.search('0599123'), hasLength(1));
      expect(await e.customers.search('سالم'), isEmpty);
      expect(await e.customers.watchAll(query: 'ابو').first, hasLength(1));
      expect(await e.suppliers.watchAll(query: 'الامل شركه').first, [
        isA<SupplierSummary>(),
      ]);
      expect(await e.suppliers.watchAll(query: 'x').first, isEmpty);

      final a = await e.medicine('أكامول', barcode: '7290001');
      await e.opening(a, 9);
      await e.sales.post(
        e.ctx,
        e.sale(newId(), [(a, 1, '10')], method: 'credit', customerId: c),
      );
      await e.sales.post(e.ctx, e.sale(newId(), [(a, 1, '10')]));
      Future<int> hits(String q) async =>
          (await e.sales.watchBetween(0, 1, query: q).first).length;
      expect(await hits('اكامول'), 2);
      expect(await hits('ساره اكامول'), 1);
      expect(await hits('7290001'), 2);
      expect(await hits('000002'), 1);
      expect(await hits('قطرة'), 0);
    });
  });

  test('التالف والمنتهي ينقص من صافي الربح يوم تسجيله', () async {
    final a = await e.medicine('A', sale: '10', cost: '6');
    final batch = await e.opening(a, 10);
    await e.sales.post(e.ctx, e.sale(newId(), [(a, 2, '10')]));
    await e.stock.recordDamage(
      e.ctx,
      batchId: batch,
      qty: 1,
      reason: 'منتهي الصلاحية',
    );
    await StockService(
      e.db,
      clock: DayClock(ago(3).millisecondsSinceEpoch),
    ).recordDamage(e.ctx, batchId: batch, qty: 2, reason: 'مكسور');
    final r = await reports.profitReport(period(0, 0));
    expect(line(r, 'مجمل الربح'), m('8').format());
    expect(line(r, 'التالف والمنتهي (المسجل تلفًا)'), m('6').format());
    expect(line(r, 'صافي الربح'), m('2').format());
    final old = await reports.profitReport(period(3, 3));
    expect(line(old, 'صافي الربح'), m('-12').format());
  });

  group('التقارير والمبيعات من نفس الفواتير', () {
    late String a;
    late String b;
    late String customer;
    setUp(() async {
      await e.fundCash('1000');
      a = await e.medicine('أ', sale: '10', cost: '6');
      b = await e.medicine('ب', sale: '7', cost: '5');
      await e.opening(a, 500);
      await e.opening(b, 500, cost: '5');
      customer = await e.customers.create(
        e.ctx,
        const CustomerInput(name: 'زبون'),
      );
    });

    Future<String> sell(
      int d,
      List<(String, int, String)> lines, {
      String method = 'cash',
      String discount = '0',
      String extra = '0',
      int hour = 10,
    }) async {
      final id = newId();
      await e.sales.post(
        e.ctx,
        SaleRequest(
          id: id,
          lines: [
            for (final (med, q, p) in lines)
              SaleLineRequest(medicineId: med, qty: q, unitPrice: m(p)),
          ],
          method: method,
          discount: m(discount),
          extra: m(extra),
          customerId: method == 'credit' ? customer : null,
          electronicConfirmed: true,
          soldAt: ago(d, hour).millisecondsSinceEpoch,
        ),
      );
      return id;
    }

    /// يقارن كل شاشة وتقرير لنفس الفترة، فاتورة فاتورة.
    Future<void> reconcile(int from, int to) async {
      final p = period(from, to);
      final why = 'من $from إلى $to';
      final screen = await e.sales.watchSummary(p.fromMs, p.toMs).first;
      final box = await e.cashbox.summary(p.fromMs, p.toMs);
      final r = await reports.salesReport(p);
      final profit = await reports.profitReport(p);

      // نفس العدد والمبلغ على الشاشة والصندوق والتقريرين.
      expect(box.sales.total, screen.total, reason: why);
      expect(box.sales.count, screen.count, reason: why);
      expect(line(r, 'عدد الفواتير'), '${screen.count}', reason: why);
      expect(line(r, 'صافي المبيعات'), screen.total.format(), reason: why);
      expect(line(profit, 'صافي المبيعات'), screen.total.format());
      expect(screen.gross - screen.discounts, screen.total, reason: why);

      // قائمة الشاشة: ما يُحسب منها = الإجمالي، والعدد = الفواتير المحسوبة.
      final list = await e.sales.watchBetween(p.fromMs, p.toMs).first;
      expect(
        list.fold(const Money.zero(), (s, i) => s + i.counted),
        screen.total,
        reason: why,
      );
      expect(list.where((i) => !i.voided).length, screen.count, reason: why);

      // قائمة التقرير هي نفس الفواتير بنفس المبالغ.
      final rows = table(r, from == to ? 'فواتير اليوم' : 'الفواتير');
      expect(
        [for (final x in rows.rows) (x[0], cell(x[5]))],
        [for (final i in list.reversed) (i.invoice.invoiceNo, i.counted)],
        reason: why,
      );
      expect(column(rows, 5), screen.total, reason: why);
      expect(cell(rows.footer![5]), screen.total);

      // جداول الطريقة والموظف واليوم والأصناف مجموعها نفس الأرقام.
      for (final (title, amount) in [
        ('حسب طريقة الدفع', 2),
        ('حسب الموظف', 2),
        if (from != to) ('حسب اليوم', 2),
      ]) {
        final t = table(r, title);
        expect(column(t, amount), screen.total, reason: '$title $why');
        expect(counts(t, 1), screen.count, reason: '$title $why');
        expect(t.footer![1], '${screen.count}', reason: '$title $why');
        expect(cell(t.footer![amount]), screen.total, reason: '$title $why');
      }
      final items = profit.tables.single;
      expect(column(items, 2), screen.total, reason: why);
      expect(column(items, 3), box.cogs, reason: why);
      expect(cell(items.footer![4]), box.grossProfit, reason: why);

      // المبيعات غير الآجلة = المحصّل منها.
      expect(
        box.saleCash + box.saleElectronic,
        screen.total - box.creditSales,
        reason: why,
      );
      expect(box.saleCash, screen.byMethod['cash'] ?? const Money.zero());

      // حركات الصندوق ورصيده.
      final cash = await reports.cashboxReport(p);
      expect(line(cash, 'مقبوضات نقدية'), box.cashIn.format(), reason: why);
      expect(line(cash, 'مدفوعات نقدية'), box.cashOut.format());
      if (to == 0) {
        expect(
          line(cash, 'رصيد نهاية الفترة'),
          (await e.cashBalance()).format(),
          reason: why,
        );
      }
    }

    test('إلغاء فاتورة قديمة: تخرج من يومها ولا تنقص مبيعات اليوم', () async {
      for (final method in ['cash', 'palpay']) {
        final id = await sell(1, [(a, 2, '10')], method: method);
        await sell(1, [(a, 3, '10')], method: method);
        await sell(0, [(a, 1, '10')], method: method);
        await e.sales.voidInvoice(e.ctx, id, 'مرتجع');
      }
      for (final (d, total, voided) in [(1, '60', 2), (0, '20', 0)]) {
        final (f, t) = day(d);
        final s = await e.cashbox.summary(f, t);
        expect((s.sales.count, s.sales.voided), (2, voided));
        expect(s.sales.total, m(total));
        expect(s.saleCash + s.saleElectronic, m(total));
        final r = await reports.salesReport(period(d, d));
        // «الواصل» لكل طريقة = مبيعاتها.
        for (final x in table(r, 'حسب طريقة الدفع').rows) {
          expect(x[5], x[2]);
        }
      }
      // النقد نفسه يبقى في حركة الصندوق: دخل أمس وخرج اليوم.
      final (f1, t1) = day(1);
      final (f0, t0) = day(0);
      expect((await e.cashbox.summary(f1, t1)).cashIn, m('50'));
      final today = await e.cashbox.summary(f0, t0);
      expect((today.cashIn - m('1000'), today.cashOut), (m('10'), m('20')));

      final r = await reports.salesReport(period(1, 1));
      expect(
        r.tables.last.rows.map((x) => (x[5], x[6])),
        containsAll([('30.00', 'مكتملة'), ('0.00', 'ملغاة (20.00)')]),
      );
      final both = await reports.salesReport(period(1, 0));
      expect(line(both, 'عدد الفواتير'), '4');
      expect(table(both, 'حسب اليوم').rows, hasLength(2));
      await reconcile(0, 0);
      await reconcile(1, 1);
      await reconcile(1, 0);
    });

    test('ملغاة ثم محذوفة: لا أثر لها في أي يوم ولا في المحصّل', () async {
      for (final method in ['cash', 'palpay']) {
        final id = await sell(2, [(a, 2, '10')], method: method);
        await salesAt(1).voidInvoice(e.ctx, id, 'خطأ');
        await e.sales.deleteInvoice(e.ctx, id);
      }
      for (final d in [2, 1, 0]) {
        final (f, t) = day(d);
        final s = await e.cashbox.summary(f, t);
        expect(s.sales.isEmpty, isTrue);
        expect((s.saleCash, s.saleElectronic), (m('0'), m('0')));
        expect((s.cashIn, s.cashOut), (d == 0 ? m('1000') : m('0'), m('0')));
        final r = await reports.salesReport(period(d, d));
        expect(line(r, 'محصّل نقدًا'), m('0').format());
        expect(line(r, 'محصّل إلكترونيًا'), m('0').format());
        expect(r.tables.first.rows, isEmpty);
        final c = await reports.cashboxReport(period(d, d));
        expect(c.tables.last.rows, isEmpty);
      }
      expect(await e.cashBalance(), m('1000'));
      await reconcile(2, 0);
    });

    test('شهر من عمليات عشوائية: كل الأرقام متطابقة كل يوم', () async {
      final rnd = Random(7);
      final open = <(int, String, String)>[];
      const methods = ['cash', 'palpay', 'credit', 'jawwal_pay'];
      for (var d = 12; d >= 0; d--) {
        for (var i = 0; i < 4; i++) {
          final method = methods[rnd.nextInt(methods.length)];
          final id = await sell(
            d,
            [
              (a, 1 + rnd.nextInt(4), '10'),
              if (rnd.nextBool()) (b, 1 + rnd.nextInt(3), '7'),
            ],
            method: method,
            discount: rnd.nextInt(3) == 0 ? '1.50' : '0',
            extra: rnd.nextInt(4) == 0 ? '0.30' : '0',
            hour: 8 + i,
          );
          open.add((d, id, method));
        }
        // تعديل وإلغاء وحذف لفواتير من نفس اليوم أو من قبله.
        for (var i = 0; i < 2; i++) {
          final (_, id, method) = open.removeAt(rnd.nextInt(open.length));
          final s = salesAt(d, 18 + i);
          switch (rnd.nextInt(4)) {
            case 0:
              await s.voidInvoice(e.ctx, id, 'مرتجع');
            case 1:
              await s.deleteInvoice(e.ctx, id);
            case 2:
              await s.voidInvoice(e.ctx, id, 'مرتجع');
              await s.deleteInvoice(e.ctx, id);
            default:
              final c = await s.editCart(id);
              c.setQty(c.lines.first.key, c.lines.first.qty + 1);
              final r = await s.edit(e.ctx, id, request(c, method: method));
              open.add((d, r.invoiceId, method));
          }
        }
      }
      for (var d = 12; d >= 0; d--) {
        await reconcile(d, d);
      }
      await reconcile(12, 0);
      await reconcile(9, 4);
      await reconcile(3, 1);
      // لا فاتورة محذوفة أو قديمة دخلت، ولا فاتورة سقطت.
      final (f, _) = day(12);
      final (_, t) = day(0);
      final direct = await e.db
          .customSelect(
            'SELECT SUM(i.total) AS t FROM sales_invoices i WHERE '
            'i.created_at >= ? AND i.created_at < ? AND NOT EXISTS '
            '(SELECT 1 FROM sales_invoice_voids v WHERE v.invoice_id = i.id)',
            variables: [Variable.withInt(f), Variable.withInt(t)],
          )
          .getSingle();
      expect(
        (await e.sales.watchSummary(f, t).first).total.agorot,
        direct.read<int>('t'),
      );
      expect((await checkIntegrity(e.db)).problems, isEmpty);
    });
  });
}
