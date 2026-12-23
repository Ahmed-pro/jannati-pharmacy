import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:pharmaflow/auth/local_auth_gateway.dart';
import 'package:pharmaflow/core/dates.dart';
import 'package:pharmaflow/core/errors.dart';
import 'package:pharmaflow/core/ids.dart';
import 'package:pharmaflow/core/money.dart';
import 'package:pharmaflow/core/permissions.dart';
import 'package:pharmaflow/core/units.dart';
import 'package:pharmaflow/data/import/medicine_import.dart';
import 'package:pharmaflow/data/import/xlsx.dart';
import 'package:pharmaflow/data/integrity.dart';
import 'package:pharmaflow/data/repo/customers_repo.dart';
import 'package:pharmaflow/data/repo/medicines_repo.dart';
import 'package:pharmaflow/data/repo/sales_service.dart';
import 'package:pharmaflow/data/reports/report.dart';
import 'package:pharmaflow/data/reports/reports_service.dart';

import 'phase2_helpers.dart';

void main() {
  late Env e;
  setUp(() async => e = await Env.create());
  tearDown(() => e.db.close());

  Money m(String s) => Money.parse(s);
  Future<void> tick() => Future<void>.delayed(const Duration(milliseconds: 5));

  group('إعادة التقسيم', () {
    /// علبة 50 (شراء 40) قُسمت خطأ على 20 حبة، شريطين.
    Future<String> split20({int boxes = 5}) async {
      final id = await e.meds.create(
        e.ctx,
        MedicineInput(
          tradeName: 'Nexium',
          unit: 'علبة',
          purchasePrice: m('40'),
          salePrice: m('50'),
          minStock: 2,
        ),
      );
      await e.opening(id, boxes, cost: '40');
      await tick();
      await e.stock.splitBox(
        e.ctx,
        medicineId: id,
        pieces: 20,
        piecePrice: m('2.50'),
        strips: 2,
        stripPrice: m('25'),
      );
      await tick();
      return id;
    }

    SaleRequest sale(String id, String unit, int factor, int qty, String p) =>
        SaleRequest(
          id: newId(),
          method: 'cash',
          lines: [
            SaleLineRequest(
              medicineId: id,
              qty: qty,
              unitPrice: m(p),
              saleUnit: unit,
              factor: factor,
            ),
          ],
        );

    test('5 علب على 20 تصير على 30: 150 حبة وأسعار وتكلفة جديدة', () async {
      final id = await split20();
      await e.stock.resplitBox(
        e.ctx,
        medicineId: id,
        pieces: 30,
        piecePrice: m('1.70'),
        strips: 3,
        stripPrice: m('17'),
      );
      final st = await e.meds.stockOf(id);
      expect(st.sellableQty, 150);
      expect(st.medicine.purchasePrice, 133);
      expect(st.medicine.minStock, 60);
      expect(st.medicine.saleUnits.map((u) => '$u'), [
        'حبة×1=1.70 ₪',
        'شريط×10=17.00 ₪',
        'علبة×30=50.00 ₪',
      ]);
      expect(
        (await e.meds.batches(id)).where((b) => b.qty > 0).single.unitCost,
        const Money(133),
      );
      expect((await checkIntegrity(e.db)).ok, isTrue);
    });

    test('علبة مفتوحة: المباع يبقى مباعًا، والكمية المعدّلة تُعتمد', () async {
      final id = await split20();
      await e.sales.post(e.ctx, sale(id, 'حبة', 1, 3, '2.50')); // 97
      Future<void> to(int n, [Map<String, int> counted = const {}]) async {
        await tick();
        await e.stock.resplitBox(
          e.ctx,
          medicineId: id,
          pieces: n,
          piecePrice: m('2'),
          counted: counted,
        );
      }

      await to(30);
      expect((await e.meds.stockOf(id)).sellableQty, 147);
      final b = (await e.meds.batches(id)).firstWhere((b) => b.qty > 0);
      await to(28, {b.batchId: 100});
      expect((await e.meds.stockOf(id)).sellableQty, 100);
      expect((await checkIntegrity(e.db)).ok, isTrue);
    });

    test('مقسّم لشرائط فقط يُقسم لحبات', () async {
      final id = await e.meds.create(
        e.ctx,
        MedicineInput(
          tradeName: 'Strips',
          unit: 'علبة',
          purchasePrice: m('30'),
          salePrice: m('45'),
        ),
      );
      await e.opening(id, 2, cost: '30');
      await e.stock.splitBox(
        e.ctx,
        medicineId: id,
        strips: 3,
        stripPrice: m('15'),
      );
      await tick();
      await e.sales.post(e.ctx, sale(id, 'شريط', 1, 1, '15')); // 5 شرائط
      await tick();
      await e.stock.resplitBox(
        e.ctx,
        medicineId: id,
        pieces: 30,
        piecePrice: m('1.50'),
        strips: 3,
        stripPrice: m('15'),
      );
      final st = await e.meds.stockOf(id);
      expect(st.sellableQty, 50);
      expect(st.medicine.unit, 'حبة');
      expect(st.medicine.purchasePrice, 100);
    });

    test('إلغاء فاتورة: قبل إعادة التقسيم يُرفض وبعدها يعمل', () async {
      final id = await split20();
      final before = await e.sales.post(e.ctx, sale(id, 'علبة', 20, 1, '50'));
      // بين التقسيمين، قبل الثاني: الإلغاء يعمل.
      await e.sales.voidInvoice(e.ctx, before.invoiceId, 'خطأ');
      final again = await e.sales.post(e.ctx, sale(id, 'علبة', 20, 1, '50'));
      await tick();
      await e.stock.resplitBox(
        e.ctx,
        medicineId: id,
        pieces: 30,
        piecePrice: m('1.70'),
      );
      await expectLater(
        e.sales.voidInvoice(e.ctx, again.invoiceId, 'خطأ'),
        throwsA(isA<BusinessException>()),
      );
      await tick();
      final after = await e.sales.post(e.ctx, sale(id, 'علبة', 30, 1, '50'));
      await e.sales.voidInvoice(e.ctx, after.invoiceId, 'خطأ');
      expect((await e.meds.stockOf(id)).sellableQty, 120);
    });

    test('تشغيلة خلصت كلها قبل إعادة التقسيم لا تُلغى فاتورتها', () async {
      final id = await split20(boxes: 1);
      final all = await e.sales.post(e.ctx, sale(id, 'علبة', 20, 1, '50'));
      await tick();
      await e.stock.resplitBox(
        e.ctx,
        medicineId: id,
        pieces: 30,
        piecePrice: m('1.70'),
      );
      await expectLater(
        e.sales.voidInvoice(e.ctx, all.invoiceId, 'خطأ'),
        throwsA(isA<BusinessException>()),
      );
    });

    test('صنف غير مقسّم يُرفض، والكاشير ليس له الصلاحية', () async {
      final id = await e.medicine('Plain');
      await expectLater(
        e.stock.resplitBox(
          e.cashier,
          medicineId: id,
          pieces: 10,
          piecePrice: m('1'),
        ),
        throwsA(
          isA<BusinessException>().having(
            (x) => x.message,
            'message',
            contains('صلاحية'),
          ),
        ),
      );
      await expectLater(
        e.stock.resplitBox(
          e.ctx,
          medicineId: id,
          pieces: 10,
          piecePrice: m('1'),
        ),
        throwsA(isA<BusinessException>()),
      );
    });

    test('ملف Excel بعدد مختلف للعلبة يُنبّه بدل إدخال كمية خطأ', () async {
      await split20();
      Future<ImportPlan> plan(String pieces) => MedicineImporter(e.db).plan(
        writeXlsx([
          importColumns,
          [
            'Nexium', '', '', '40', '50', '0', 'B9', '03/2030', '2', //
            'علبة', '', pieces, '', '',
          ],
        ]),
      );
      expect((await plan('30')).errors.single, contains('إعادة التقسيم'));
      final ok = await plan('20');
      expect(ok.errors, isEmpty);
      expect(ok.rows.single.qty, 40);
    });
  });

  test('حساب الكمية بعد إعادة التقسيم', () {
    expect(resplitQty(100, 20, 30, sameBase: true), 150);
    expect(resplitQty(97, 20, 30, sameBase: true), 147);
    expect(resplitQty(5, 30, 20, sameBase: true), 0);
    expect(resplitQty(5, 3, 30, sameBase: false), 50);
    expect(resplitQty(0, 20, 30, sameBase: true), 0);
  });

  test('تقرير المبيعات: مجموع كل طريقة مع الديون المحصّلة', () async {
    final a = await e.medicine('A', sale: '10', cost: '6');
    await e.opening(a, 20, cost: '6');
    final c = await e.customers.create(e.ctx, const CustomerInput(name: 'س'));
    Future<SaleResult> sell(int q, String method, {String? customer}) =>
        e.sales.post(
          e.ctx,
          e.sale(
            newId(),
            [(a, q, '10')],
            method: method,
            confirmed: true,
            customerId: customer,
          ),
        );
    await sell(3, 'jawwal_pay');
    final wrong = await sell(1, 'jawwal_pay');
    await e.sales.voidInvoice(e.ctx, wrong.invoiceId, 'خطأ');
    await sell(1, 'bank_transfer');
    await sell(4, 'credit', customer: c);
    await e.customers.recordCollection(
      e.ctx,
      id: newId(),
      customerId: c,
      amount: m('15'),
      method: 'palpay',
      electronicConfirmed: true,
    );
    final today = todayLocal();
    final r = await ReportsService(e.db)
        .salesReport(ReportPeriod.days(addDays(today, -1), today));
    expect(r.tables.first.rows, [
      ['PalPay', '0', '0.00', '0.0%', '15.00', '15.00'],
      ['Jawwal Pay', '1', '30.00', '37.5%', '0.00', '30.00'],
      ['تحويل بنكي', '1', '10.00', '12.5%', '0.00', '10.00'],
      ['دين / آجل', '1', '40.00', '50.0%', '0.00', '0.00'],
    ]);
    expect(r.tables.first.footer, [
      'المجموع', '3', '80.00', '', '15.00', '55.00', //
    ]);
    final daily = r.tables.firstWhere((t) => t.title == 'حسب اليوم');
    expect(daily.columns.skip(3).map((x) => x.title), [
      'Jawwal Pay ₪', 'تحويل بنكي ₪', 'دين / آجل ₪', //
    ]);
    expect(daily.rows.single.skip(2), ['80.00', '30.00', '10.00', '40.00']);
  });

  test('حسابات الكاشير القديمة تأخذ عرض سعر الشراء مرة واحدة', () async {
    final gw = LocalAuthGateway(e.db);
    await gw.createOwner(name: 'م', email: 'boss', password: 'secret1');
    Future<String> add(String login, String role, List<Permission> p) =>
        gw.addMember(
          name: login,
          login: login,
          password: 'pass123',
          role: role,
          permissions: encodePermissions(p),
        );
    final cashier = await add('cash', 'cashier', [Permission.sell]);
    final pharm = await add('pharm', 'pharmacist', [Permission.sell]);
    // كما كانت محفوظة في 1.7.
    final raw = jsonDecode((await e.db.getSetting('local_accounts'))!) as Map;
    for (final a in raw.values) {
      (a as Map).remove('permsV');
    }
    await e.db.setSetting('local_accounts', jsonEncode(raw));

    Future<Set<String>> perms(String uid) async =>
        parsePermissions((await gw.fetchMember(uid))!.permissions)!;
    await gw.init();
    expect(await perms(cashier), {'sell', 'viewPurchasePrice'});
    expect(await perms(pharm), {'sell'});
    await gw.updateMember(cashier, permissions: 'sell');
    await gw.init();
    expect(await perms(cashier), {'sell'});
  });
}
