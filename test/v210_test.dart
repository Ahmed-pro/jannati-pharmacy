import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pharmaflow/core/categories.dart';
import 'package:pharmaflow/core/dates.dart';
import 'package:pharmaflow/core/ids.dart';
import 'package:pharmaflow/core/money.dart';
import 'package:pharmaflow/data/db/database.dart';
import 'package:pharmaflow/data/import/classification.dart';
import 'package:pharmaflow/data/import/medicine_import.dart';
import 'package:pharmaflow/data/import/xlsx.dart';
import 'package:pharmaflow/data/reports/report.dart';
import 'package:pharmaflow/data/reports/reports_service.dart';
import 'package:pharmaflow/data/repo/medicines_repo.dart';
import 'package:pharmaflow/data/repo/sales_service.dart';

import 'phase2_helpers.dart';

void main() {
  late Env e;
  setUp(() async => e = await Env.create());
  tearDown(() => e.db.close());

  Future<List<String>> names(String? category) async => [
    for (final s in await e.meds.watchStock(category: category).first)
      s.medicine.tradeName,
  ];

  test('الرموز والأسماء لا تتكرر، والاسم الفرعي يدل على رئيسيه', () {
    final subs = [
      for (final m in medicineCategories)
        for (final s in m.subs.entries) (m.code, s.key, s.value),
    ];
    expect(medicineCategories.map((m) => m.code).toSet(), hasLength(12));
    expect(subs.map((s) => s.$3).toSet(), hasLength(subs.length));
    for (final (main, sub, label) in subs) {
      expect(readCategory('', label).code, '$main/$sub');
    }
  });

  test('الفلتر: رئيسي بكل فروعه، وفرعي، وبلا تصنيف', () async {
    final a = await e.medicine('A');
    final b = await e.medicine('B');
    await e.medicine('C');
    await e.meds.classify(e.ctx, a, category: 'analgesic/nsaid');
    await e.meds.classify(e.ctx, b, category: 'analgesic');
    expect(await names('analgesic'), ['A', 'B']);
    expect(await names('analgesic/nsaid'), ['A']);
    expect(await names(uncategorized), ['C']);
    expect(await names(null), ['A', 'B', 'C']);
  });

  test('ملف التصنيف يغيّر التصنيف والاسم العلمي فقط، ويُرفع مرتين', () async {
    final a = await e.medicine('A', barcode: '0123', sale: '10');
    final b = await e.medicine('B');
    await e.opening(a, 7);
    await e.meds.classify(e.ctx, b, category: 'digestive/=أعشاب للمعدة');
    final c = MedicineClassifier(e.db);
    final sheet = readXlsx(await c.export());
    expect(MedicineClassifier.matches(sheet), isTrue);
    expect(sheet[2].sublist(3, 5), ['أدوية الجهاز الهضمي', 'أعشاب للمعدة']);

    expect((await c.plan(sheet)).rows, isEmpty);
    sheet[1] = [
      'A',
      'Ibuprofen',
      '0123',
      'المسكنات وخافضات الحرارة',
      'مضاد التهاب ومسكن (NSAID)',
      a,
    ];
    final plan = await c.plan(sheet);
    expect(plan.errors, isEmpty);
    expect((plan.categories, plan.names, plan.unchanged), (1, 1, 1));
    expect(await c.apply(e.ctx, plan), 1);
    final s = await e.meds.stockOf(a);
    expect(s.medicine.category, 'analgesic/nsaid');
    expect(s.medicine.scientificName, 'Ibuprofen');
    expect(s.medicine.salePrice, 1000);
    expect(s.totalQty, 7);
    expect((await c.plan(sheet)).rows, isEmpty);

    // فرعي من رئيسي آخر، وسطر لا يعرفه البرنامج.
    sheet[1][4] = 'العيون';
    sheet[2][5] = 'x';
    expect((await c.plan(sheet)).errors, [
      contains('ليس من'),
      contains('غير موجود'),
    ]);
  });

  test('النموذج وملف التصنيف فيهما قائمتا اختيار', () async {
    await e.medicine('Panadol');
    final files = {
      'template': importTemplate(['analgesic/=خاص & "قديم"']),
      'classes': await MedicineClassifier(e.db).export(),
    };
    for (final f in files.entries) {
      // لفتح الملفين في برنامج جداول حقيقي.
      final dir = Platform.environment['XLSX_OUT'];
      if (dir != null) File('$dir/${f.key}.xlsx').writeAsBytesSync(f.value);
      final zip = ZipDecoder().decodeBytes(f.value);
      String text(String n) => utf8.decode(zip.findFile(n)!.content);
      expect(
        'type="list"'.allMatches(text('xl/worksheets/sheet1.xml')),
        hasLength(2),
      );
      final lists = text('xl/worksheets/sheet2.xml');
      for (final m in medicineCategories) {
        expect(lists, contains(m.label));
      }
    }
  });

  test(
    'استيراد الأدوية بالتصنيف: جديد وموجود، وملف قديم بلا العمودين',
    () async {
      final old = await e.medicine('Old');
      final imp = MedicineImporter(e.db);
      List<String> row(String name, String main, String sub) => [
        name, '', '', '5', '8', '', '', '', '', '', '', '', '', '', '', //
        main, sub,
      ];
      final plan = await imp.plan(
        writeXlsx([
          importColumns,
          row('New', 'أدوية الجهاز الهضمي', ''),
          row('Old', '', 'العيون'),
        ]),
      );
      expect(plan.errors, isEmpty);
      await imp.apply(e.ctx, plan);
      expect((await e.meds.get(old)).category, 'skin_eye_ent/eye');
      expect(await names('digestive'), ['New']);

      final bad = await imp.plan(
        writeXlsx([importColumns, row('X', 'شي غريب', '')]),
      );
      expect(bad.errors.single, contains('غير معروف'));

      final plain = await imp.plan(
        writeXlsx([
          importColumns.take(9).toList(),
          ['Old', '', '', '5', '8'],
        ]),
      );
      await imp.apply(e.ctx, plain);
      expect((await e.meds.get(old)).category, 'skin_eye_ent/eye');
    },
  );

  test('تقرير الأرباح: ربح التصنيفات يساوي ربح الأصناف', () async {
    final a = await e.medicine('A');
    final b = await e.medicine('B');
    await e.opening(a, 5);
    await e.opening(b, 5);
    await e.meds.classify(e.ctx, a, category: 'analgesic/simple');
    for (final id in [a, a, b]) {
      await e.sales.post(
        e.ctx,
        SaleRequest(
          id: newId(),
          lines: [
            SaleLineRequest(
              medicineId: id,
              qty: 1,
              unitPrice: Money.parse('10'),
            ),
          ],
          method: 'cash',
        ),
      );
    }
    final r = await ReportsService(e.db)
        .profitReport(ReportPeriod.day(todayLocal()));
    final [cats, items] = r.tables;
    expect(cats.rows, [
      ['المسكنات وخافضات الحرارة', '20.00', '12.00', '8.00'],
      ['بلا تصنيف', '10.00', '6.00', '4.00'],
    ]);
    expect(cats.footer!.last, items.footer!.last);
  });

  test('قاعدة من نسخة 2.0.1 تُرقّى وأصنافها باقية', () async {
    final db = AppDatabase(NativeDatabase.memory());
    await db.customSelect('SELECT 1').get();
    // نرجع بالقاعدة لشكل نسخة الجداول 5 ثم نشغّل الترقية نفسها.
    await db.customStatement('ALTER TABLE medicines DROP COLUMN category');
    await db.migration.onUpgrade(db.createMigrator(), 5, 6);
    expect(await MedicinesRepo(db).usedCategories(), isEmpty);
    await db.close();
  });
}
