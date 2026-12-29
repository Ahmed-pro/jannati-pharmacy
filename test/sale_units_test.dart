import 'package:flutter_test/flutter_test.dart';
import 'package:pharmaflow/core/errors.dart';
import 'package:pharmaflow/core/ids.dart';
import 'package:pharmaflow/core/money.dart';
import 'package:pharmaflow/core/units.dart';
import 'package:pharmaflow/data/import/medicine_import.dart';
import 'package:pharmaflow/data/import/xlsx.dart';
import 'package:pharmaflow/data/integrity.dart';
import 'package:pharmaflow/data/repo/cart.dart';
import 'package:pharmaflow/data/repo/medicines_repo.dart';
import 'package:pharmaflow/data/repo/sales_service.dart';
import 'package:pharmaflow/data/reports/reports_service.dart';
import 'package:pharmaflow/printing/receipt.dart';

import 'phase2_helpers.dart';

void main() {
  late Env e;
  late MedicineImporter imp;
  setUp(() async {
    e = await Env.create();
    imp = MedicineImporter(e.db);
  });
  tearDown(() => e.db.close());

  /// علبة 28 حبة = شريطين، تُباع بالثلاث وحدات.
  Future<String> crestor() => e.meds.create(
    e.ctx,
    MedicineInput(
      tradeName: 'Crestor 10',
      unit: 'حبة',
      packs: [
        SaleUnit(name: 'علبة', factor: 28, price: Money.parse('50')),
        SaleUnit(name: 'شريط', factor: 14, price: Money.parse('26')),
      ],
      purchasePrice: Money.parse('1.68'),
      salePrice: Money.parse('2'),
    ),
  );

  List<String> row(
    String name,
    String buy,
    String sell,
    String qty, [
    List<String> units = const [],
  ]) => [name, '', '', buy, sell, '5', 'B', '12/2099', qty, ...units];

  group('البيع بالوحدات', () {
    test('علبة وشريط وحبة من نفس الصنف في فاتورة واحدة', () async {
      final id = await crestor();
      // العلبة تُصرف من تشغيلتين (20 ثم الباقي).
      await e.opening(id, 20, expiry: '01/2099', batch: 'A');
      await e.opening(id, 40, expiry: '06/2099', batch: 'B');
      final units = (await e.meds.get(id)).saleUnits;
      expect(units.map((u) => u.name), ['حبة', 'شريط', 'علبة']);

      final inv = newId();
      await e.sales.post(
        e.ctx,
        SaleRequest(
          id: inv,
          method: 'cash',
          lines: [
            for (final (u, n) in [(units[2], 1), (units[1], 1), (units[0], 3)])
              SaleLineRequest(
                medicineId: id,
                qty: n,
                unitPrice: u.price,
                saleUnit: u.name,
                factor: u.factor,
              ),
          ],
        ),
      );
      expect((await e.meds.stockOf(id)).sellableQty, 60 - 28 - 14 - 3);
      final posted = await e.sales.watchOne(inv).first;
      expect(posted.total, Money.parse('82')); // 50 + 26 + 3×2
      expect(await e.cashBalance(), Money.parse('82'));

      final r = await loadReceipt(e.db, inv);
      expect(r.lines.map((l) => (l.qty, l.unit, l.total.toPlainString())), [
        (1, 'علبة', '50.00'),
        (1, 'شريط', '26.00'),
        (3, 'حبة', '6.00'),
      ]);
      expect(r.lines.first.unitPrice, Money.parse('50'));
      expect((await checkIntegrity(e.db)).ok, isTrue);
    });

    test('لا يُباع أكثر من المتوفر بين الوحدات المختلفة', () async {
      final id = await crestor();
      await e.opening(id, 30);
      SaleLineRequest line(String u, int f, int n) => SaleLineRequest(
        medicineId: id,
        qty: n,
        unitPrice: Money.parse('1'),
        saleUnit: u,
        factor: f,
      );
      await expectLater(
        e.sales.post(
          e.ctx,
          SaleRequest(
            id: newId(),
            method: 'cash',
            lines: [line('علبة', 28, 1), line('حبة', 1, 3)],
          ),
        ),
        throwsA(isA<BusinessException>()),
      );
      expect((await e.meds.stockOf(id)).sellableQty, 30);

      final cart = Cart();
      bool add(String u, int f) => cart.add(
        medicineId: id,
        name: 'Crestor',
        unitPrice: Money.parse('1'),
        allowDiscount: true,
        available: 30,
        unit: u,
        factor: f,
      );
      expect(add('علبة', 28), isTrue);
      expect(add('علبة', 28), isFalse);
      expect(add('حبة', 1), isTrue);
      expect(cart.lines.length, 2);
      expect(cart.setQty(cart.lines.last.key, 2), isTrue);
      expect(cart.setQty(cart.lines.last.key, 3), isFalse);
    });

    test('وصف الكمية وتوزيع التكلفة بدون فقد أغورة', () async {
      final units = (await e.meds.get(await crestor())).saleUnits;
      expect(describeQty(45, units), '1 علبة + 1 شريط + 3 حبة');
      expect(describeQty(7, [units.first]), '7 حبة');
      final parts = splitCost(Money.parse('47'), 28);
      expect(parts.fold(0, (s, p) => s + p.$1), 28);
      expect(
        parts.fold(const Money.zero(), (s, p) => s + p.$2.times(p.$1)),
        Money.parse('47'),
      );
    });

    test('التقارير وفاتورة الشراء بالوحدات، والقيم صحيحة', () async {
      final id = await crestor();
      await e.opening(id, 45, cost: '1.68');
      await e.opening(await e.medicine('Plain'), 5);
      final rows = (await ReportsService(
        e.db,
      ).inventoryReport()).tables.first.rows;
      final c = rows.firstWhere((r) => r[0] == 'Crestor 10');
      expect(c[2], '1 علبة + 1 شريط + 3 حبة');
      expect(c[7], '75.60');
      expect(c[8], '82.00'); // علبة 50 + شريط 26 + 3 حبات × 2
      final plain = rows.firstWhere((r) => r[0] == 'Plain');
      expect((plain[2], plain[7], plain[8]), ('5', '30.00', '50.00'));
    });

    test('وحدات مكررة أو بدون وحدة أساسية تُرفض', () async {
      final p = SaleUnit(name: 'علبة', factor: 10, price: Money.parse('5'));
      for (final (unit, packs) in [
        (null, [p]),
        ('علبة', [p]),
        ('حبة', [p, p]),
      ]) {
        await expectLater(
          e.meds.create(
            e.ctx,
            MedicineInput(
              tradeName: 'x',
              unit: unit,
              packs: packs,
              purchasePrice: Money.parse('1'),
              salePrice: Money.parse('2'),
            ),
          ),
          throwsA(isA<BusinessException>()),
        );
      }
    });
  });

  group('استيراد الوحدات', () {
    test(
      'العلبة تُقسم لشرائط وحبات، والمجموع سعر × كمية كما في Excel',
      () async {
        final plan = await imp.plan(
          writeXlsx([
            importColumns,
            row('Crestor', '47', '50', '3', ['علبه', '2', '28', '26', '2']),
            row('Strips', '10', '15', '2', ['علبة', '3', '', '6']),
            row('Syrup', '8', '12', '4', ['قارورة']),
            row('Plain', '1.5', '3', '5'),
          ]),
        );
        expect(plan.errors, isEmpty);
        expect(plan.totalCost, Money.parse('200.50')); // 141+20+32+7.5
        expect(plan.totalQty, 14);
        expect(plan.largest.first.input.tradeName, 'Crestor');
        await imp.apply(e.ctx, plan);

        final all = {
          for (final m in await e.meds.watchStock().first)
            m.medicine.tradeName: m,
        };
        final c = all['Crestor']!;
        expect(c.sellableQty, 84);
        expect(c.medicine.purchasePrice, 168); // 47 / 28
        expect(c.medicine.saleUnits, [
          SaleUnit(name: 'حبة', factor: 1, price: Money.parse('2')),
          SaleUnit(name: 'شريط', factor: 14, price: Money.parse('26')),
          SaleUnit(name: 'علبة', factor: 28, price: Money.parse('50')),
        ]);
        expect(all['Strips']!.sellableQty, 6);
        expect(all['Strips']!.medicine.unit, 'شريط');
        expect(all['Syrup']!.medicine.unit, 'قارورة');
        expect(all['Syrup']!.sellableQty, 4);
        expect(all['Plain']!.medicine.unit, isNull);
      },
    );

    test('ملف قديم بلا أعمدة الوحدات، وعمود إضافي للمستخدم يُتجاهل', () async {
      final plan = await imp.plan(
        writeXlsx([
          [...importColumns.take(9), 'الإجمالي'],
          row('A', '2', '3', '5', ['10']),
        ]),
      );
      expect(plan.errors, isEmpty);
      expect(plan.rows.single.input.unit, isNull);
      expect(plan.totalCost, Money.parse('10'));
    });

    test('ملف جديد لصنف موجود: يُضاف المخزون بوحدة الصنف', () async {
      final id = await crestor();
      await e.opening(id, 10);
      final old = await e.medicine('Old');
      final boxOnly = await e.medicine('BoxOnly');
      final plan = await imp.plan(
        writeXlsx([
          importColumns,
          row('Crestor 10', '47', '55', '2', ['علبة']),
          row('Old', '6', '10', '3', ['علبة']),
        ]),
      );
      expect(plan.errors, isEmpty);
      await imp.apply(e.ctx, plan);
      final c = await e.meds.stockOf(id);
      expect(c.sellableQty, 10 + 56);
      expect(c.medicine.saleUnits.last.price, Money.parse('50'));
      expect((await e.meds.stockOf(old)).sellableQty, 3);
      expect((await e.meds.get(old)).unit, 'علبة');

      // مخزون قديم لا نعرف وحدته لا يُخلط بحبات.
      final bad = await imp.plan(
        writeXlsx([
          importColumns,
          row('BoxOnly', '6', '10', '3', ['علبة', '', '20', '', '1']),
        ]),
      );
      expect(bad.errors.single, contains('الصنف موجود'));
      expect((await e.meds.stockOf(boxOnly)).sellableQty, 0);
    });

    test('أخطاء التقسيم تُذكر برقم السطر', () async {
      final plan = await imp.plan(
        writeXlsx([
          importColumns,
          row('A', '5', '8', '1', ['علبة', '', '', '', '1']),
          row('B', '5', '8', '1', ['علبة', '3', '20', '3', '1']),
          row('C', '5', '8', '1', ['قارورة', '', '20', '', '1']),
          row('D', '5', '8', '1', ['علبة', 'x', '20', '', '1']),
        ]),
      );
      expect(plan.errors, [
        contains('السطر 2: اكتب عدد الحبات'),
        contains('السطر 3: عدد الحبات لا ينقسم'),
        contains('السطر 4: بيع الشريط أو الحبة يحتاج'),
        contains('السطر 5: عدد الشرائط'),
      ]);
    });
  });

  group('تقسيم علبة صنف موجود', () {
    Future<String> boxed({int qty = 3}) async {
      final id = await e.meds.create(
        e.ctx,
        MedicineInput(
          tradeName: 'Nexium',
          unit: 'علبة',
          purchasePrice: Money.parse('47'),
          salePrice: Money.parse('50'),
          minStock: 2,
        ),
      );
      await e.opening(id, qty, cost: '47');
      return id;
    }

    SaleRequest one(String id, String unit, int factor, String price) =>
        SaleRequest(
          id: newId(),
          method: 'cash',
          lines: [
            SaleLineRequest(
              medicineId: id,
              qty: 1,
              unitPrice: Money.parse(price),
              saleUnit: unit,
              factor: factor,
            ),
          ],
        );

    test('المخزون يتحول لحبات ثم يُباع حبة وشريط وعلبة', () async {
      final id = await boxed();
      final before = await e.sales.post(e.ctx, one(id, 'علبة', 1, '50'));
      await e.stock.splitBox(
        e.ctx,
        medicineId: id,
        pieces: 28,
        piecePrice: suggestPartPrice(Money.parse('50'), 28),
        strips: 2,
        stripPrice: Money.parse('25'),
      );
      var st = await e.meds.stockOf(id);
      expect(st.sellableQty, 56);
      expect(st.medicine.minStock, 56);
      expect(st.medicine.purchasePrice, 168);
      expect(st.medicine.saleUnits.map((u) => '$u'), [
        'حبة×1=1.80 ₪',
        'شريط×14=25.00 ₪',
        'علبة×28=50.00 ₪',
      ]);

      // سطر سلة قديم بوحدة ما قبل التقسيم يُرفض بدل بيع حبة بسعر علبة.
      await expectLater(
        e.sales.post(e.ctx, one(id, 'علبة', 1, '50')),
        throwsA(isA<BusinessException>()),
      );
      final after = await e.sales.post(e.ctx, one(id, 'علبة', 28, '50'));
      expect((await e.meds.stockOf(id)).sellableQty, 28);
      await e.sales.voidInvoice(e.ctx, after.invoiceId, 'خطأ');
      st = await e.meds.stockOf(id);
      expect(st.sellableQty, 56);
      // وإلغاء فاتورة ما قبل التقسيم يرجع علبها حبات.
      final sold = (await e.sales.lines(before.invoiceId))
          .fold(0, (s, l) => s + l.line.qty);
      await e.sales.voidInvoice(e.ctx, before.invoiceId, 'خطأ');
      expect((await e.meds.stockOf(id)).sellableQty, 56 + sold * 28);
      expect((await checkIntegrity(e.db)).ok, isTrue);
      await expectLater(
        e.stock.splitBox(
          e.ctx,
          medicineId: id,
          pieces: 10,
          piecePrice: Money(100),
        ),
        throwsA(isA<BusinessException>()),
      );
    });

    test('ملف بلا كميات يقسم الموجود ولا يكرر المخزون', () async {
      final id = await boxed();
      final plan = await imp.plan(
        writeXlsx([
          importColumns,
          row('Nexium', '47', '50', '', ['علبة', '', '28', '', '1.8']),
        ]),
      );
      expect(plan.errors, isEmpty);
      expect(plan.splitCount, 1);
      await imp.apply(e.ctx, plan);
      final st = await e.meds.stockOf(id);
      expect(st.sellableQty, 84);
      expect(st.medicine.saleUnits.length, 2);
    });
  });
}
