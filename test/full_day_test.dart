import 'package:flutter_test/flutter_test.dart';
import 'package:pharmaflow/core/dates.dart';
import 'package:pharmaflow/core/ids.dart';
import 'package:pharmaflow/core/money.dart';
import 'package:pharmaflow/data/demo/demo_data.dart';
import 'package:pharmaflow/data/integrity.dart';
import 'package:pharmaflow/data/reports/report.dart';
import 'package:pharmaflow/data/reports/reports_service.dart';
import 'package:pharmaflow/sync/sync_engine.dart';

import 'fake_remote.dart';
import 'multi_device_test.dart' show Device;

/// محتوى التقرير بدون وقت إنشائه، للمقارنة بين جهازين.
List<Object> content(Report r) => [
  r.title,
  r.subtitle,
  [for (final l in r.summary) '${l.label}=${l.value}'],
  [
    for (final t in r.tables) [t.title, t.rows, t.footer],
  ],
];

void main() {
  test(
    'يوم عمل كامل على جهازين دون إنترنت ثم مزامنة: نفس الأرقام على الجهازين',
    () async {
      final remote = FakeRemoteStore();
      final a = await Device.create(remote);
      final b = await Device.create(remote);
      addTearDown(() async {
        await a.env.db.close();
        await b.env.db.close();
      });

      // الجهاز A: يوم كامل (مشتريات، مبيعات بكل الطرق، دين، تحصيل،
      // مصروفات، رواتب) ثم مزامنة؛ الجهاز B يستلم.
      await loadDemoData(a.env.db, a.env.ctx);
      await a.sync();
      await b.sync();

      // الجهازان يبيعان في نفس الوقت دون إنترنت.
      Future<void> sellOffline(Device d, String method) async {
        final med = (await d.env.meds.searchStock(''))
            .firstWhere((m) => m.sellableQty >= 2);
        await d.env.sales.post(
          d.env.ctx,
          d.env.sale(
            newId(),
            [
              (
                med.medicine.id,
                1,
                Money(med.medicine.salePrice).toPlainString(),
              ),
            ],
            method: method,
            confirmed: method != 'cash',
          ),
        );
      }

      remote.online = false;
      await sellOffline(a, 'cash');
      await sellOffline(b, 'cash');
      await sellOffline(b, 'jawwal_pay');
      expect((await a.sync()).status, SyncRunStatus.offline);
      expect((await b.sync()).status, SyncRunStatus.offline);

      // عودة الإنترنت: جولتان تكفيان ليصل كل شيء للطرفين.
      remote.online = true;
      for (var i = 0; i < 2; i++) {
        await a.sync();
        await b.sync();
      }

      for (final t in [
        'sales_invoices',
        'payments',
        'stock_movements',
        'employee_ledger',
        'expenses',
      ]) {
        expect(await a.count(t), await b.count(t), reason: t);
      }

      final ra = ReportsService(a.env.db);
      final rb = ReportsService(b.env.db);
      final month = ReportPeriod.month(todayLocal());
      final customer =
          (await a.env.customers.watchAll().first).first.customer.id;
      final supplier =
          (await a.env.suppliers.watchAll().first).first.supplier.id;
      for (final kind in ReportKind.values) {
        Future<Report> build(ReportsService s) => s.build(
          kind,
          period: kind.needsPeriod ? month : null,
          entityId: kind.needsCustomer
              ? customer
              : (kind.needsSupplier ? supplier : null),
        );
        expect(
          content(await build(rb)),
          content(await build(ra)),
          reason: kind.title,
        );
      }

      // لا تعارضات ولا شيء عالق، وفحص السلامة نظيف على الجهازين.
      for (final d in [a, b]) {
        final r = await checkIntegrity(d.env.db);
        expect(r.problems, isEmpty, reason: r.problems.join('\n'));
        expect(r.pendingSync, 0);
      }
    },
  );
}
