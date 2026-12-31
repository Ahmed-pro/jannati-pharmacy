import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pharmaflow/core/categories.dart';
import 'package:pharmaflow/core/dates.dart';
import 'package:pharmaflow/core/ids.dart';
import 'package:pharmaflow/core/medical.dart';
import 'package:pharmaflow/core/money.dart';
import 'package:pharmaflow/data/db/database.dart';
import 'package:pharmaflow/data/import/classification.dart';
import 'package:pharmaflow/data/import/medicine_import.dart';
import 'package:pharmaflow/data/import/xlsx.dart';
import 'package:pharmaflow/data/reports/report.dart';
import 'package:pharmaflow/data/reports/reports_service.dart';
import 'package:pharmaflow/data/repo/medical_repo.dart';
import 'package:pharmaflow/data/repo/medicines_repo.dart';
import 'package:pharmaflow/data/repo/sales_service.dart';

import 'helpers.dart';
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
    expect(sheet[2].sublist(5, 7), ['أدوية الجهاز الهضمي', 'أعشاب للمعدة']);

    expect((await c.plan(sheet)).rows, isEmpty);
    sheet[1] = [
      'A',
      'Ibuprofen',
      '400mg',
      'حبوب',
      '0123',
      'المسكنات وخافضات الحرارة',
      'مضاد التهاب ومسكن (NSAID)',
      a,
    ];
    final plan = await c.plan(sheet);
    expect(plan.errors, isEmpty);
    expect((plan.categories, plan.names, plan.unchanged), (1, 1, 1));
    expect(plan.newSubstances, ['Ibuprofen']);
    expect(await c.apply(e.ctx, plan), 1);
    final s = await e.meds.stockOf(a);
    expect(s.medicine.category, 'analgesic/nsaid');
    expect(s.medicine.scientificName, 'Ibuprofen');
    expect(s.medicine.salePrice, 1000);
    expect(s.medicine.drugForm, DrugForm.tablet);
    expect(s.medicine.ingredientList.single.strength, '400 ملغ');
    expect(s.totalQty, 7);
    expect((await c.plan(sheet)).rows, isEmpty);

    // فرعي من رئيسي آخر، وسطر لا يعرفه البرنامج.
    sheet[1][6] = 'العيون';
    sheet[2][7] = 'x';
    expect((await c.plan(sheet)).errors, [
      contains('ليس من'),
      contains('غير موجود'),
    ]);

    // مادتان بتركيزين، وتركيز لا يُفهم أو عدده غير عدد المواد: خطأ لا تخمين.
    final again = readXlsx(await c.export());
    expect(again[1].sublist(1, 4), ['Ibuprofen', '400mg', 'حبوب']);
    again[1].setRange(1, 4, ['Ibuprofen + X', '100mg + 5mg/5ml', 'شراب']);
    final two = await c.plan(again);
    expect(two.errors, isEmpty);
    await c.apply(e.ctx, two);
    final made = (await e.meds.get(a)).ingredientList;
    expect([for (final i in made) i.strength], ['100 ملغ/5 مل', '5 ملغ/5 مل']);
    expect((await c.plan(readXlsx(await c.export()))).rows, isEmpty);
    for (final bad in ['100mg', 'خمسمية', '100']) {
      again[1][2] = bad;
      expect((await c.plan(again)).errors, hasLength(1), reason: bad);
    }
  });

  test('اسم علمي مبدئي نفس التجاري: لا يصير مادة فعالة', () async {
    final a = await e.medicine('Acnefree');
    final b = await e.medicine('Apixaban');
    final c = MedicineClassifier(e.db);
    final sheet = readXlsx(await c.export());
    for (final row in sheet.skip(1)) {
      row[1] = row[0];
      row[5] = 'المضادات الحيوية';
    }
    // مع تركيز: كُتب عن قصد، والاسم التجاري هو اسم المادة.
    sheet[2][2] = '5mg';
    final plan = await c.plan(sheet);
    expect(plan.errors, isEmpty);
    expect((plan.categories, plan.compositions), (2, 1));
    expect(plan.newSubstances, ['Apixaban']);
    await c.apply(e.ctx, plan);
    final m = await e.meds.get(a);
    expect((m.scientificName, m.category), ('Acnefree', 'antiinfective'));
    expect(m.ingredientList, isEmpty);
    expect((await e.meds.get(b)).ingredientList, hasLength(1));

    // يرجع كما خرج: الاسم مكتوب في الملف، ولا تغيير.
    final again = readXlsx(await c.export());
    expect(again[1][1], 'Acnefree');
    expect((await c.plan(again)).rows, isEmpty);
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
        hasLength(f.key == 'template' ? 2 : 3),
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
    for (final sql in undoSchema6) {
      await db.customStatement(sql);
    }
    await db.setSetting('pull_cursor', '5');
    await db.migration.onUpgrade(db.createMigrator(), 5, 6);
    expect(await MedicinesRepo(db).usedCategories(), isEmpty);
    // الجهاز المربوط يقرأ السحابة من أولها ليلتقط ما لم يعرفه من قبل.
    expect(await db.getSetting('pull_cursor'), isNull);
    final ctx = await localCtx(db);
    final id = await MedicalRepo(db).saveSubstance(ctx, name: 'مادة');
    final out = await db.select(db.syncOutbox).get();
    expect(out.where((o) => o.entityId == id), hasLength(1));
    await db.close();
  });
}
