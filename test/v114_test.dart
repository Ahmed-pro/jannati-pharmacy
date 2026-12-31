import 'package:flutter_test/flutter_test.dart';
import 'package:pharmaflow/core/clock.dart';
import 'package:pharmaflow/core/dates.dart';
import 'package:pharmaflow/core/ids.dart';
import 'package:pharmaflow/core/money.dart';
import 'package:pharmaflow/core/units.dart';
import 'package:pharmaflow/data/reports/report.dart';
import 'package:pharmaflow/data/reports/reports_service.dart';
import 'package:pharmaflow/data/repo/medicines_repo.dart';
import 'package:pharmaflow/data/repo/sales_service.dart';
import 'package:pharmaflow/data/repo/stock_service.dart';

import 'phase2_helpers.dart';

class _At extends Clock {
  _At(this.daysAgo);
  final int daysAgo;
  @override
  int nowMs() => const Clock().nowMs() - daysAgo * 86400000;
}

/// تقرير المخزون بتاريخ.
void main() {
  late Env e;
  late ReportsService reports;
  setUp(() async {
    e = await Env.create();
    await e.fundCash('1000');
    reports = ReportsService(e.db);
  });
  tearDown(() => e.db.close());

  Money m(String s) => Money.parse(s);
  SaleUnit u(String n, int f, String p) =>
      SaleUnit(name: n, factor: f, price: m(p));
  MedicineInput card(String name, List<SaleUnit> units, String cost) =>
      MedicineInput(
        tradeName: name,
        unit: units.first.name,
        packs: units.skip(1).toList(),
        purchasePrice: m(cost),
        salePrice: units.first.price,
      );
  Future<void> open(int daysAgo, String med, int qty, String cost) =>
      StockService(e.db, clock: _At(daysAgo)).addOpeningStock(
        e.ctx,
        medicineId: med,
        batchNo: 'B$daysAgo',
        expiryInput: '12/2099',
        qty: qty,
        unitCost: m(cost),
      );
  List<String> row(Report r, String name) =>
      r.tables.single.rows.firstWhere((x) => x.first == name);
  ReportPeriod daysAgo(int n) => ReportPeriod.day(addDays(todayLocal(), -n));

  test('أول كمية وأي يوم مقابل الآن', () async {
    final a = await e.meds.create(e.ctx, card('A', [u('علبة', 1, '50')], '40'));
    await open(5, a, 10, '40');
    await open(2, a, 3, '40');
    await e.sales.post(e.ctx, e.sale(newId(), [(a, 4, '50')]));

    final first = await reports.build(ReportKind.stockAt);
    expect(row(first, 'A').skip(1), [
      '10 علبة',
      '9 علبة',
      'نقص 1 علبة',
      addDays(todayLocal(), -5),
    ]);
    Future<List<String>> at(int n) async =>
        row(await reports.build(ReportKind.stockAt, period: daysAgo(n)), 'A');
    expect((await at(6))[1], '0 علبة');
    expect((await at(4))[1], '10 علبة');
    expect((await at(2)).skip(1), ['13 علبة', '9 علبة', 'نقص 4 علبة']);
    expect((await at(0)).skip(1), ['9 علبة', '9 علبة', '—']);
  });

  test('دوا انقسم بعد الرفع: كميته القديمة بالتقسيم الحالي', () async {
    final id = await e.meds.create(
      e.ctx,
      card('N', [u('علبة', 1, '50')], '40'),
    );
    await open(5, id, 5, '40');
    final b = (await e.meds.batches(id)).single;
    await e.stock.saveCard(
      e.ctx,
      await e.meds.get(id),
      card('N', [
        u('حبة', 1, '2.50'),
        u('شريط', 10, '25'),
        u('علبة', 20, '50'),
      ], '2'),
      batches: [
        BatchEdit(
          batchId: b.batchId,
          seenQty: b.qty,
          batchNo: b.batchNo,
          expiry: b.expiryDate,
          qty: 100,
        ),
      ],
    );
    await e.sales.post(
      e.ctx,
      SaleRequest(
        id: newId(),
        method: 'cash',
        lines: [
          SaleLineRequest(
            medicineId: id,
            qty: 3,
            unitPrice: m('2.50'),
            saleUnit: 'حبة',
            factor: 1,
          ),
        ],
      ),
    );
    const want = ['5 علبة', '4 علبة + 1 شريط + 7 حبة', 'نقص 3 حبة'];
    final first = await reports.build(ReportKind.stockAt);
    expect(row(first, 'N').skip(1).take(3), want);
    final then = await reports.build(ReportKind.stockAt, period: daysAgo(3));
    expect(row(then, 'N').skip(1), want);
  });
}
