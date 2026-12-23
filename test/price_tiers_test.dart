import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:pharmaflow/core/ids.dart';
import 'package:pharmaflow/core/errors.dart';
import 'package:pharmaflow/core/money.dart';
import 'package:pharmaflow/core/units.dart';
import 'package:pharmaflow/data/import/medicine_import.dart';
import 'package:pharmaflow/data/import/xlsx.dart';
import 'package:pharmaflow/data/repo/medicines_repo.dart';
import 'package:pharmaflow/data/repo/price_tiers.dart';
import 'package:pharmaflow/data/repo/sales_service.dart';

import 'package:pharmaflow/data/reports/report_xlsx.dart';
import 'package:pharmaflow/data/reports/reports_service.dart';
import 'package:pharmaflow/printing/pdf_fonts.dart';
import 'package:pharmaflow/printing/report_pdf.dart';

import 'phase2_helpers.dart';

void main() {
  late Env e;
  late MedicineImporter imp;
  setUp(() async {
    e = await Env.create();
    imp = MedicineImporter(e.db);
  });
  tearDown(() => e.db.close());

  Future<ImportPlan> import(List<List<String>> rows) async {
    final plan = await imp.plan(writeXlsx([importColumns, ...rows]));
    expect(plan.errors, isEmpty);
    await imp.apply(e.ctx, plan);
    // وقت التشغيلة التالية مختلف: ترتيب القديم والجديد واضح.
    await Future<void>.delayed(const Duration(milliseconds: 3));
    return plan;
  }

  List<String> row(
    String name,
    String buy,
    String sell,
    String qty, {
    String unit = 'علبة',
    String strips = '',
    String perStrip = '',
  }) => [
    name, '', '', buy, sell, '', 'B$buy', '12/2099', qty, //
    unit, strips, '', '', '', perStrip,
  ];

  Future<Medicine2> med(String name) async {
    final st = (await e.meds.searchStock(name)).single;
    return (st: st, batches: await e.meds.batches(st.medicine.id));
  }

  Future<List<PriceTier>> tiers(String name, PricePolicy p) async {
    final m = await med(name);
    return priceTiers(m.st.medicine, m.batches, p);
  }

  Future<SaleResult> sell(
    String name,
    PriceTier t,
    int qty, {
    String unit = 'علبة',
    int factor = 1,
  }) async => e.sales.post(
    e.ctx,
    SaleRequest(
      id: newId(),
      method: 'cash',
      lines: [
        SaleLineRequest(
          medicineId: (await med(name)).st.medicine.id,
          qty: qty,
          unitPrice: t.priceOf(unit, factor)!,
          saleUnit: unit,
          factor: factor,
          priceKey: t.key,
        ),
      ],
    ),
  );

  test('الملف يحسب سعر الشريط والحبة من سعر العلبة', () async {
    await import([
      row('Panadol', '10', '24', '2', strips: '2', perStrip: '12'),
    ]);
    final m = (await med('Panadol')).st;
    expect(m.sellableQty, 48);
    expect(m.medicine.purchasePrice, 42); // 10 ÷ 24 مقربًا
    expect(m.medicine.saleUnits, const [
      SaleUnit(name: 'حبة', factor: 1, price: Money(100)),
      SaleUnit(name: 'شريط', factor: 12, price: Money(1200)),
      SaleUnit(name: 'علبة', factor: 24, price: Money(2400)),
    ]);
  });

  test('سعر شراء أقل من شيكل يُقبل', () async {
    await import([row('Cheap', '.5', '0.9', '3')]);
    expect((await med('Cheap')).st.medicine.purchasePrice, 50);
  });

  test('ملف ثانٍ بسعر أعلى: القديم أولًا ثم تنبيه وانتقال للجديد', () async {
    await import([row('Amoxil', '6', '10', '3')]);
    final plan = await import([row('Amoxil', '8', '12', '3')]);
    expect(plan.priceChanges.single.oldPrice, const Money(1000));
    expect((await med('Amoxil')).st.hasPriceTiers, isTrue);

    var t = await tiers('Amoxil', PricePolicy.oldFirst);
    expect(
      [for (final x in t) (x.units.single.price.agorot, x.qty)],
      [(1000, 3), (1200, 3)],
    );
    expect((await sell('Amoxil', t.first, 2)).priceNotices, isEmpty);
    // لا يمكن بيع أكثر مما بقي بالسعر القديم على نفس السطر.
    await expectLater(
      sell('Amoxil', t.first, 2),
      throwsA(isA<BusinessException>()),
    );
    final r = await sell('Amoxil', t.first, 1);
    expect(r.priceNotices.single, contains('12.00'));

    final after = await med('Amoxil');
    expect(after.st.hasPriceTiers, isFalse);
    expect(after.st.medicine.salePrice, 1200); // صار سعر البطاقة
    // التكلفة من الكمية القديمة ثم الجديدة.
    t = await tiers('Amoxil', PricePolicy.oldFirst);
    expect(t.single.key, isNull);
    final s = await sell('Amoxil', t.single, 1);
    final line = (await e.sales.lines(s.invoiceId)).single.line;
    expect((line.unitCost, line.lineTotal), (800, 1200));
  });

  test('الجديد أولًا، والمتوسط', () async {
    await import([row('Brufen', '6', '10', '2')]);
    await import([row('Brufen', '8', '13', '2')]);
    final avg = await tiers('Brufen', PricePolicy.average);
    expect((avg.single.units.single.price.agorot, avg.single.qty), (1150, 4));

    await PricePolicy.newFirst.save(e.db);
    final t = await tiers('Brufen', PricePolicy.newFirst);
    final r = await sell('Brufen', t.first, 2);
    expect((await e.sales.lines(r.invoiceId)).single.line.unitCost, 800);
    expect(r.priceNotices.single, contains('10.00'));
    expect((await med('Brufen')).st.medicine.salePrice, 1000);
  });

  test('المتوسط: ينبه عندما تخلص إحدى الكميتين', () async {
    await import([row('Aspirin', '6', '10', '1')]);
    await import([row('Aspirin', '8', '12', '1')]);
    await PricePolicy.average.save(e.db);
    final t = (await tiers('Aspirin', PricePolicy.average)).single;
    final r = await sell('Aspirin', t, 1);
    expect(r.priceNotices.single, contains('11.00'));
    expect(r.priceNotices.single, contains('12.00'));
  });

  test('نفس السعر لا يصنع سعرين، ونفاد القديم يحدّث البطاقة', () async {
    await import([row('Same', '6', '10', '1')]);
    await import([row('Same', '7', '10', '1')]);
    expect((await med('Same')).st.hasPriceTiers, isFalse);
    final t = await tiers('Same', PricePolicy.oldFirst);
    await sell('Same', t.single, 2);
    await import([row('Same', '8', '15', '1')]);
    final m = (await med('Same')).st;
    expect((m.hasPriceTiers, m.medicine.salePrice), (false, 1500));
  });

  test(
    'صنف مقسم: كل الوحدات تتبع السعر الجديد، وملف بلا وحدة = علبة',
    () async {
      await import([
        row('Split', '10', '20', '1', strips: '2', perStrip: '10'),
      ]);
      await import([row('Split', '12', '24', '1', unit: '')]);
      final t = await tiers('Split', PricePolicy.oldFirst);
      expect(t.map((x) => x.qty), [20, 20]);
      expect(t.last.priceOf('حبة', 1), const Money(120));
      expect(t.last.priceOf('شريط', 10), const Money(1200));

      // علبة موزعة على السعرين: 15 حبة من كل كمية.
      await sell('Split', t.first, 5, unit: 'حبة');
      final now = await tiers('Split', PricePolicy.oldFirst);
      final q = quotePrice(
        now,
        unit: 'علبة',
        factor: 20,
        reserved: (_) => 0,
        reservedAll: 0,
      )!;
      expect((q.key, q.price), (now.last.key, const Money(2400)));
      await sell('Split', now.last, 5, unit: 'حبة');
      final mixed = await tiers('Split', PricePolicy.oldFirst);
      final m = quotePrice(
        mixed,
        unit: 'علبة',
        factor: 20,
        reserved: (_) => 0,
        reservedAll: 0,
      )!;
      expect((m.key, m.price, m.count), (null, const Money(2400), 1));
    },
  );

  test('تقسيم علبة لها سعران يحافظ على السعرين', () async {
    await import([row('Two', '10', '20', '1')]);
    await import([row('Two', '12', '30', '1')]);
    await e.stock.splitBox(
      e.ctx,
      medicineId: (await med('Two')).st.medicine.id,
      strips: 2,
      stripPrice: const Money(1000),
    );
    final t = await tiers('Two', PricePolicy.oldFirst);
    expect(t.map((x) => x.priceOf('علبة', 2)!.agorot), [2000, 3000]);
    expect(t.map((x) => x.priceOf('شريط', 1)!.agorot), [1000, 1500]);
  });

  test('تعديل السعر من بطاقة الصنف يوحّد السعر', () async {
    await import([row('Card', '6', '10', '1')]);
    await import([row('Card', '8', '12', '1')]);
    final m = (await med('Card')).st.medicine;
    MedicineInput input(int price) => MedicineInput(
      tradeName: m.tradeName,
      unit: m.unit,
      purchasePrice: Money(m.purchasePrice),
      salePrice: Money(price),
    );
    // حفظ بلا تغيير السعر لا يمس الأسعار.
    await e.meds.update(e.ctx, m.id, m.rev, input(1000));
    expect((await med('Card')).st.hasPriceTiers, isTrue);
    await e.meds.update(e.ctx, m.id, m.rev + 1, input(1100));
    final t = await tiers('Card', PricePolicy.oldFirst);
    expect((t.single.units.single.price.agorot, t.single.qty), (1100, 2));
  });

  test('تقرير المخزون: باركود وقيمة بالسعرين، وExcel وPDF', () async {
    final r1 = row('Stock', '6', '10', '2', strips: '2')..[2] = '0629110';
    await import([r1]);
    await import([row('Stock', '8', '12', '1')..[2] = '0629110']);
    final report = await ReportsService(e.db).inventoryReport();
    final line = report.tables.single.rows.single;
    expect(line.take(3), ['Stock', '0629110', '3 علبة']);
    expect(line[6], '10.00 / 12.00');
    expect(line[7], '20.00'); // 2×6 + 8
    expect(line[8], '32.00'); // 2×10 + 12

    final sheet = readXlsx(reportToXlsx(report));
    expect(sheet[0][1], 'الباركود');
    expect(sheet[1][1], '0629110');
    expect(num.parse(sheet[1][8]), 32);
    // ملف التقرير لا يُستورد بالخطأ كبضاعة جديدة.
    expect((await imp.plan(reportToXlsx(report))).ok, isFalse);

    ByteData font(String p) => ByteData.sublistView(File(p).readAsBytesSync());
    final pdf = await reportToPdf(
      report,
      PdfFonts(
        regular: font(PdfFonts.regularAsset),
        bold: font(PdfFonts.boldAsset),
        symbols: font(PdfFonts.symbolsAsset),
      ),
    );
    expect(pdf.length, greaterThan(1000));
    final out = Platform.environment['SHOTS'];
    if (out != null) File('$out/stock.pdf').writeAsBytesSync(pdf);
  });

  test('البحث بجزء من الباركود، والمطابق تمامًا أولًا', () async {
    await e.medicine('A long', barcode: '6291100');
    await e.medicine('B exact', barcode: '62911');
    final r = await e.meds.searchStock('62911');
    expect(r.map((m) => m.medicine.tradeName), ['B exact', 'A long']);
  });

  test('اسم ورقم صاحب الدفعة يُحفظان مع الفاتورة ويُبحث بهما', () async {
    final id = await e.medicine('Pay');
    await e.opening(id, 1);
    await e.sales.post(
      e.ctx,
      SaleRequest(
        id: newId(),
        method: 'jawwal_pay',
        electronicConfirmed: true,
        note: 'محمد – 0599123456',
        lines: [
          SaleLineRequest(medicineId: id, qty: 1, unitPrice: const Money(1000)),
        ],
      ),
    );
    final found = await e.sales
        .watchBetween(0, 1 << 52, query: '0599123')
        .first;
    expect(found.single.invoice.note, contains('محمد'));
  });
}

typedef Medicine2 = ({MedicineStock st, List<BatchStock> batches});
