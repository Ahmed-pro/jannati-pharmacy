import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:pharmaflow/core/dates.dart';
import 'package:pharmaflow/core/ids.dart';
import 'package:pharmaflow/core/money.dart';
import 'package:pharmaflow/data/db/database.dart';
import 'package:pharmaflow/data/demo/demo_data.dart';
import 'package:pharmaflow/data/repo/customers_repo.dart';
import 'package:pharmaflow/data/reports/report.dart';
import 'package:pharmaflow/data/reports/reports_service.dart';
import 'package:pharmaflow/printing/pdf_fonts.dart';
import 'package:pharmaflow/printing/report_pdf.dart';

import 'phase2_helpers.dart';

Money m(String s) => Money.parse(s);

/// يجد قيمة سطر في ملخص التقرير بعنوانه.
String line(Report r, String label) =>
    r.summary.firstWhere((l) => l.label == label).value;

PdfFonts testFonts() {
  ByteData read(String p) => ByteData.sublistView(File(p).readAsBytesSync());
  return PdfFonts(
    regular: read(PdfFonts.regularAsset),
    bold: read(PdfFonts.boldAsset),
    symbols: read(PdfFonts.symbolsAsset),
  );
}

void main() {
  late Env e;
  late ReportsService reports;
  setUp(() async {
    e = await Env.create();
    reports = ReportsService(e.db);
  });
  tearDown(() => e.db.close());

  group('أرقام التقارير مطابقة للحسابات', () {
    late String customer;
    late ReportPeriod today;

    setUp(() async {
      today = ReportPeriod.day(todayLocal());
      await e.fundCash('100');
      final a = await e.medicine('Amoxil', sale: '10', cost: '6');
      final b = await e.medicine('Brufen', sale: '20', cost: '15');
      await e.opening(a, 10, cost: '6');
      await e.opening(b, 5, cost: '15');
      customer = await e.customers.create(
        e.ctx,
        const CustomerInput(name: 'أبو سامي'),
      );
      await e.sales.post(e.ctx, e.sale(newId(), [(a, 2, '10')]));
      await e.sales.post(
        e.ctx,
        e.sale(newId(), [(b, 1, '20')], method: 'palpay', confirmed: true),
      );
      await e.sales.post(
        e.ctx,
        e.sale(
          newId(),
          [(a, 1, '10')],
          method: 'credit',
          customerId: customer,
          discount: '1',
        ),
      );
      await e.expenses.record(
        e.ctx,
        id: newId(),
        categoryId: defaultExpenseCategories.keys.first,
        amount: m('3'),
        date: todayLocal(),
        method: 'cash',
      );
    });

    test('المبيعات: الصافي والنقدي والإلكتروني والآجل منفصلة', () async {
      final r = await reports.salesReport(today);
      expect(line(r, 'عدد الفواتير'), '3');
      expect(line(r, 'صافي المبيعات'), m('49').format());
      expect(line(r, 'الخصومات'), m('1').format());
      expect(line(r, 'محصّل نقدًا'), m('20').format());
      expect(line(r, 'محصّل إلكترونيًا'), m('20').format());
      expect(line(r, 'مبيعات آجلة (غير محصّلة)'), m('9').format());
      final byMethod = r.tables.first;
      expect(byMethod.rows.length, 3);
      expect(byMethod.rows.map((x) => x.first), [
        'نقدًا',
        'PalPay',
        'دين / آجل',
      ]);
      expect(byMethod.rows[1], [
        'PalPay',
        '1',
        '20.00',
        '40.8%',
        '0.00',
        '20.00',
      ]);
      expect(byMethod.footer, ['المجموع', '3', '49.00', '', '0.00', '40.00']);
      expect(r.shares.map((x) => x.amount.agorot), [2000, 2000, 900]);
      // يوم واحد ⇒ قائمة الفواتير.
      expect(r.tables.last.rows.length, 3);
    });

    test('الأرباح: التكلفة الفعلية وهامش الربح وصافي الربح', () async {
      final r = await reports.profitReport(today);
      expect(line(r, 'تكلفة البضاعة المباعة'), m('33').format());
      expect(line(r, 'مجمل الربح'), m('16').format());
      expect(line(r, 'هامش الربح'), '32.7%');
      expect(line(r, 'المصروفات'), m('3').format());
      expect(line(r, 'صافي الربح'), m('13').format());
      // ربح الأصناف قبل الخصم، والخصم في سطر، فالمجموع كما في الأعلى.
      expect(r.tables.single.rows.last, [
        'خصومات الفواتير',
        '',
        '-1.00',
        '',
        '-1.00',
      ]);
      expect(r.tables.single.footer, [
        'الإجمالي',
        '4',
        '49.00',
        '33.00',
        '16.00',
      ]);
      expect(r.notes.any((n) => n.contains('قبل خصومات الفواتير')), isTrue);
    });

    test('الإلغاء في يوم لاحق يُطرح من ذلك اليوم فقط', () async {
      final inv = (await e.sales.watchBetween(today.fromMs, today.toMs).first)
          .firstWhere((i) => i.invoice.paymentMethod == 'cash');
      await e.sales.voidInvoice(e.ctx, inv.invoice.id, 'خطأ');
      final r = await reports.salesReport(today);
      // الفاتورة والإلغاء في نفس اليوم: الصافي ينقص 20.
      expect(line(r, 'صافي المبيعات'), m('29').format());
      expect(r.tables.last.rows.where((row) => row.last == 'ملغاة (20.00)'), [
        hasLength(7),
      ]);
      expect(line(r, 'عدد الفواتير'), '2');
      expect(line(r, 'فواتير ملغاة (غير محسوبة)'), '1');
    });

    test('الصندوق: رصيد البداية والنهاية يطابق رصيد النقد الفعلي', () async {
      final r = await reports.cashboxReport(today);
      expect(line(r, 'رصيد بداية الفترة'), m('0').format());
      expect(line(r, 'مقبوضات نقدية'), m('120').format());
      expect(line(r, 'مدفوعات نقدية'), m('3').format());
      expect(line(r, 'رصيد نهاية الفترة'), (await e.cashBalance()).format());
      expect(r.tables.first.rows.last.last, '117.00');
      // PalPay في جدول منفصل وليس في الصندوق.
      expect(r.tables[1].rows.single.first, 'PalPay');

      // الفترة التالية تبدأ برصيد نهاية هذه.
      final tomorrow = ReportPeriod.day(addDays(todayLocal(), 1));
      final r2 = await reports.cashboxReport(tomorrow);
      expect(line(r2, 'رصيد بداية الفترة'), m('117').format());
    });

    test('المخزون والديون وكشف الحساب', () async {
      final inv = await reports.inventoryReport();
      expect(line(inv, 'تكلفة المخزون الصالح'), m('102').format());
      expect(line(inv, 'قيمته بسعر البيع'), m('150').format());

      final debts = await reports.debtsReport();
      expect(line(debts, 'ديون الزبائن (لنا)'), m('9').format());
      expect(debts.tables.first.rows.single, ['أبو سامي', '—', '9.00']);

      final st = await reports.customerStatement(customer);
      expect(line(st, 'الرصيد المستحق على الزبون'), m('9').format());
      expect(st.tables.single.rows.single[3], '9.00');
    });

    test('المصروفات حسب التصنيف', () async {
      final r = await reports.expensesReport(today);
      expect(line(r, 'إجمالي المصروفات'), m('3').format());
      expect(r.tables.first.rows.single[2], '100%');
    });
  });

  test('القريب من الانتهاء والمنتهي', () async {
    final a = await e.medicine('Augmentin');
    await e.opening(
      a,
      4,
      expiry: formatDate(DateTime.now().add(const Duration(days: 20))),
    );
    await e.opening(a, 6, batch: 'C');
    await e.expiredBatch(a, 2);
    final near = await reports.nearExpiryReport();
    expect(near.tables.single.rows.single[4], '4');
    final expired = await reports.expiredReport();
    expect(expired.tables.single.rows.single, [
      'Augmentin',
      'OLD',
      '2020-01-31',
      '2',
      '10.00',
    ]);
  });

  test('النسبة المئوية بحساب صحيح', () {
    expect(percent(m('16'), m('49')), '32.7%');
    expect(percent(m('1'), m('3')), '33.3%');
    expect(percent(-m('1'), m('3')), '-33.3%');
    expect(percent(m('5'), m('10')), '50%');
    expect(percent(m('5'), const Money.zero()), '—');
  });

  test('الفترات: يوم وشهر ومخصص', () {
    final d = ReportPeriod.day('2026-03-15');
    expect(d.isSingleDay, isTrue);
    expect(d.label, 'الأحد 15/3/2026');
    final mo = ReportPeriod.month('2026-02-10');
    expect(mo.fromDate, '2026-02-01');
    expect(mo.toDate, '2026-02-28');
    expect(mo.label, 'شباط 2026');
    final c = ReportPeriod.days('2026-01-01', '2026-03-31');
    expect(c.dayCount, 90);
    expect(c.label, 'من 1/1/2026 إلى 31/3/2026');
  });

  test('كل التقارير تُبنى من البيانات التجريبية وتُصدّر PDF عربي', () async {
    await loadDemoData(e.db, e.ctx);
    final month = ReportPeriod.month(todayLocal());
    final customer = (await e.customers.watchAll().first).first.customer.id;
    final supplier = (await e.suppliers.watchAll().first).first.supplier.id;
    final fonts = testFonts();
    final out = Directory('build/report_samples')..createSync(recursive: true);

    // الأرباح الشهرية = نفس ملخص الصندوق.
    final s = await e.cashbox.summary(month.fromMs, month.toMs);
    final profit = await reports.profitReport(month);
    expect(line(profit, 'صافي الربح'), s.netProfit.format());

    for (final kind in ReportKind.values) {
      final r = await reports.build(
        kind,
        period: kind.needsPeriod ? month : null,
        entityId: kind.needsCustomer
            ? customer
            : (kind.needsSupplier ? supplier : null),
      );
      for (final t in r.tables) {
        for (final row in [...t.rows, ?t.footer]) {
          expect(
            row.length,
            t.columns.length,
            reason: '${r.title}: ${t.title}',
          );
        }
      }
      final pdf = await reportToPdf(
        r,
        fonts,
        pharmacyName: 'صيدلية جنتي',
        logo: File('assets/brand/jannati_emblem.png').readAsBytesSync(),
      );
      expect(String.fromCharCodes(pdf.take(5)), '%PDF-');
      File('${out.path}/${kind.name}.pdf').writeAsBytesSync(pdf);
    }
  });
}
