import 'package:drift/drift.dart' show Value;
import 'package:flutter_test/flutter_test.dart';
import 'package:pharmaflow/core/dates.dart';
import 'package:pharmaflow/core/ids.dart';
import 'package:pharmaflow/core/money.dart';
import 'package:pharmaflow/core/session.dart';
import 'package:pharmaflow/data/db/database.dart';
import 'package:pharmaflow/data/reports/report.dart';
import 'package:pharmaflow/data/reports/reports_service.dart';
import 'package:pharmaflow/data/repo/sales_service.dart';

import 'phase2_helpers.dart';

/// كل عملية تذكر اسم الموظف الذي سجّلها، على الشاشات وفي التقارير.
void main() {
  late Env e;
  late SessionContext sara;
  late SessionContext omar;

  Future<SessionContext> user(String id, String name) async {
    await e.db
        .into(e.db.appUsers)
        .insert(
          AppUsersCompanion.insert(
            id: id,
            email: '$id@ph.ps',
            displayName: name,
            role: 'owner',
            active: true,
            cachedAt: 0,
            permissions: const Value(null),
          ),
        );
    return SessionContext(userId: id, deviceId: e.ctx.deviceId, role: 'owner');
  }

  setUp(() async {
    e = await Env.create();
    sara = await user('u-sara', 'سارة');
    omar = await user('u-omar', ''); // بلا اسم ظاهر: يظهر اسم الدخول.
  });
  tearDown(() => e.db.close());

  Future<String> sell(SessionContext by, String med, int qty) async {
    final id = await e.sales.post(
      by,
      SaleRequest(
        id: newId(),
        lines: [
          SaleLineRequest(
            medicineId: med,
            qty: qty,
            unitPrice: Money.parse('10'),
          ),
        ],
        method: 'cash',
      ),
    );
    return id.invoiceId;
  }

  test('البائع على الفاتورة وفي تقرير المبيعات، والإلغاء يُطرح منه', () async {
    final med = await e.medicine('Panadol');
    await e.opening(med, 100);
    final a = await sell(sara, med, 2);
    await sell(sara, med, 1);
    await sell(omar, med, 5);
    await e.sales.voidInvoice(omar, a, 'خطأ');

    final inv = await e.sales.watchOne(a).first;
    expect(inv.sellerName, 'سارة');
    expect(inv.voidedByName, 'u-omar@ph.ps');
    final (from, to) = dayRangeMs(DateTime.now());
    expect(
      await e.sales.watchBetween(from, to, query: 'سارة').first,
      hasLength(2),
    );

    final today = todayLocal();
    for (final p in [ReportPeriod.day(today), ReportPeriod.month(today)]) {
      final r = await ReportsService(e.db).salesReport(p);
      final by = r.tables.firstWhere((t) => t.title.startsWith('حسب الموظف'));
      expect(by.rows, [
        ['u-omar@ph.ps', '1', '50.00', '50.00', '0.00', '0.00'],
        ['سارة', '1', '10.00', '10.00', '0.00', '0.00'],
      ]);
      expect(by.footer![2], r.tables.first.footer![2]);
      final list = r.tables.last;
      expect(list.columns[2].title, 'البائع');
      expect(list.rows.map((x) => x[2]).toList(), [
        'سارة',
        'سارة',
        'u-omar@ph.ps',
      ]);
    }

    final cash = await ReportsService(e.db)
        .cashboxReport(ReportPeriod.day(today));
    expect(cash.tables.first.rows.first[2], 'سارة');
    final moves = await e.meds.watchMovements(med).first;
    expect(moves.map((x) => x.$2), contains('سارة'));
  });
}
