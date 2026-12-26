import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:pharmaflow/core/errors.dart';
import 'package:pharmaflow/core/money.dart';
import 'package:pharmaflow/data/import/medicine_import.dart';
import 'package:pharmaflow/data/import/xlsx.dart';

import 'phase2_helpers.dart';

void main() {
  late Env e;
  late MedicineImporter imp;
  setUp(() async {
    e = await Env.create();
    imp = MedicineImporter(e.db);
  });
  tearDown(() => e.db.close());

  test('ملف Excel يُكتب ويُقرأ كما هو (عربي وإنجليزي)', () {
    final rows = [
      ['الاسم', 'Name', 'رقم'],
      ['بنادول', 'Panadol & Co <x>', '12.50'],
    ];
    expect(readXlsx(writeXlsx(rows)), rows);
  });

  test(
    'النموذج يُستورد: أصناف + رصيد افتتاحي، والملف لا يُستورد مرتين',
    () async {
      // ملف واحد بعينه: وقت الإنشاء داخل zip يغيّر البصمة كل ثانيتين.
      final file = importTemplate();
      final plan = await imp.plan(file);
      expect(plan.errors, isEmpty);
      expect(plan.newCount, 2);
      expect(plan.totalQty, 70);
      expect(plan.totalCost, Money.parse('505')); // 50×6.5 + 20×9
      expect(await imp.apply(e.ctx, plan), 2);

      final meds = await e.meds.watchStock().first;
      expect(
        meds.map((m) => m.medicine.tradeName),
        containsAll(['Panadol 500mg 24 Tabs', 'Brufen 400mg 30 Tabs']),
      );
      final panadol = meds.firstWhere(
        (m) => m.medicine.tradeName.startsWith('Panadol'),
      );
      expect(panadol.sellableQty, 1200); // 50 علبة × 24 حبة
      expect(panadol.medicine.barcode, '6291100000017');

      final again = await imp.plan(file);
      expect(again.ok, isFalse);
      expect(again.errors.first, contains('استُورد من قبل'));
      await expectLater(
        imp.apply(e.ctx, plan),
        throwsA(isA<BusinessException>()),
      );
    },
  );

  test('أي خطأ يمنع الاستيراد كله ويُذكر رقم السطر', () async {
    final bytes = writeXlsx([
      importColumns,
      ['Good', '', '', '5', '8', '', 'B1', '12/2099', '10'],
      ['', '', '', '5', '8', '', '', '', ''],
      ['Bad Price', '', '', 'abc', '8', '', '', '', ''],
      ['Old', '', '', '5', '8', '', 'X', '01/2020', '3'],
      ['NoExpiry', '', '', '5', '8', '', '', '', '4'],
      ['Good', '', '', '5', '8', '', '', '', ''],
    ]);
    final plan = await imp.plan(bytes);
    expect(plan.ok, isFalse);
    expect(plan.errors, [
      contains('السطر 3'),
      contains('السطر 4'),
      contains('السطر 5'),
      contains('السطر 6'),
      contains('السطر 7'),
    ]);
    await expectLater(
      imp.apply(e.ctx, plan),
      throwsA(isA<BusinessException>()),
    );
    expect(await e.db.select(e.db.medicines).get(), isEmpty);
  });

  test(
    'صنف موجود بنفس الاسم: يُضاف مخزونه فقط، وتاريخ Excel الرقمي يُقرأ',
    () async {
      final id = await e.medicine('Amoxil 500');
      final bytes = writeXlsx([
        importColumns,
        // 47483 = 2029-12-31 بتاريخ Excel التسلسلي.
        ['amoxil 500', '', '', '6', '10', '', 'A9', '47483', '12'],
      ]);
      final plan = await imp.plan(bytes);
      expect(plan.errors, isEmpty);
      expect(plan.existingCount, 1);
      await imp.apply(e.ctx, plan);
      expect((await e.meds.stockOf(id)).sellableQty, 12);
      expect((await e.meds.batches(id)).single.expiryDate, '2029-12-31');
      expect((await e.db.select(e.db.medicines).get()).length, 1);
    },
  );

  test('ملف غير Excel يُرفض برسالة واضحة', () async {
    await expectLater(
      imp.plan(Uint8List.fromList([1, 2, 3])),
      throwsA(isA<BusinessException>()),
    );
  });

  test('كسور Excel الثنائية تُقرأ كما يعرضها', () {
    expect(cleanXlsxNumber('9.3000000000000007'), '9.3');
    expect(cleanXlsxNumber('9.300000000000001'), '9.3');
    expect(cleanXlsxNumber('12.0'), '12');
    expect(cleanXlsxNumber('6291100000017'), '6291100000017');
    expect(cleanXlsxNumber('6.291100000017E12'), '6291100000017');
    expect(cleanXlsxNumber('7.17'), '7.17');
    expect(cleanXlsxNumber('BR778'), 'BR778');
  });
}
