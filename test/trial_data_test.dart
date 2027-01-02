import 'package:flutter_test/flutter_test.dart';
import 'package:pharmaflow/core/dates.dart';
import 'package:pharmaflow/core/dosing.dart';
import 'package:pharmaflow/core/medical.dart';
import 'package:pharmaflow/data/demo/trial_data.dart';
import 'package:pharmaflow/data/integrity.dart';
import 'package:pharmaflow/data/repo/health_service.dart';
import 'package:pharmaflow/data/repo/medical_repo.dart';

import 'phase2_helpers.dart';

/// بيانات النسخة التجريبية تُحمّل في أي يوم يفتحها الزبون. لتجربة يوم آخر:
/// `faketime '2027-02-28 00:05:00' flutter test test/trial_data_test.dart`.
void main() {
  late Env env;
  setUpAll(() async {
    env = await Env.create();
    await loadTrialData(env.db, env.ctx);
  });
  tearDownAll(() => env.db.close());

  Future<List<Map<String, Object?>>> rows(String sql) async => [
    for (final r in await env.db.customSelect(sql).get()) r.data,
  ];

  test('أدوية وكميات أكثر، وشهر من المبيعات، وكل الحسابات متفقة', () async {
    final meds = await env.meds.searchStock('', limit: 1000);
    expect(meds, hasLength(trialMeds.length));
    expect(meds.length, greaterThan(60));
    for (final m in meds) {
      expect(m.medicine.category, isNotNull, reason: m.medicine.tradeName);
      expect(m.medicine.form, isNotNull, reason: m.medicine.tradeName);
    }
    final low = [
      for (final m in meds)
        if (m.isLowStock) m.medicine.tradeName,
    ];
    expect(
      low,
      unorderedEquals([
        'Nexium 40mg 14 Tabs',
        'Augmentin 457mg/5ml 70ml',
        'Telfast 120mg 15 Tabs',
        'Lantus SoloStar 5 Pens',
      ]),
    );
    final alerts = await env.meds.watchAlertCounts().first;
    expect(alerts.expired, 2);
    expect(alerts.nearExpiry, greaterThanOrEqualTo(3));
    expect(alerts.negative, 0);

    final report = await checkIntegrity(env.db);
    expect(report.problems, isEmpty);
    expect(report.negativeBatches, 0);
    final health = await HealthService(env.db).check();
    expect(health.cards, isEmpty);
    expect(health.batches, isEmpty);
    expect(health.sales, isEmpty);
    expect(health.sameBarcode, isEmpty);
  });

  test('الفواتير بترتيب أيامها، ولا شيء بعد الآن', () async {
    final sales = await rows(
      'SELECT created_at AS at, invoice_no AS no FROM sales_invoices '
      'ORDER BY invoice_no',
    );
    expect(sales.length, greaterThan(150));
    final times = [for (final s in sales) s['at']! as int];
    expect(times, [...times]..sort());
    final now = DateTime.now().millisecondsSinceEpoch;
    for (final t in [
      'sales_invoices',
      'payments',
      'stock_movements',
      'employee_ledger',
      'attendance_events',
    ]) {
      final [last] = await rows('SELECT MAX(created_at) AS at FROM $t');
      expect(last['at']! as int, lessThanOrEqualTo(now), reason: t);
    }
    final today = times.where((t) => localDateOf(t) == todayLocal());
    expect(today, hasLength(7));

    // الكمية لا تصير سالبة في أي لحظة، فتقرير المخزون بأي تاريخ صحيح.
    final negative = await rows(
      'SELECT * FROM (SELECT SUM(qty_delta) OVER (PARTITION BY batch_id '
      'ORDER BY created_at, id) AS q FROM stock_movements) WHERE q < 0',
    );
    expect(negative, isEmpty);
  });

  test('لا حساب بالسالب، ولا زبون فوق سقفه، والموظفون لهم مستحقات', () async {
    final balances = await rows(
      "SELECT method, SUM(CASE direction WHEN 'in' THEN amount ELSE -amount "
      'END) AS b FROM payments GROUP BY method',
    );
    expect(balances, hasLength(greaterThanOrEqualTo(4)));
    for (final b in balances) {
      expect(b['b']! as int, isPositive, reason: '${b['method']}');
    }
    final customers = await env.customers.search('');
    expect(customers, hasLength(9));
    expect(customers.where((c) => c.balance.isPositive).length, greaterThan(3));
    for (final c in customers) {
      expect(c.balance.isNegative, isFalse);
      if (c.customer.creditLimit case final limit?) {
        expect(c.balance.agorot, lessThanOrEqualTo(limit));
      }
    }
    final staff = await env.employees.watchAll().first;
    expect(staff, hasLength(3));
    for (final e in staff) {
      final next = await env.employees.preview(e.employee.id, todayLocal());
      expect(
        (e.balance + next.total).isPositive,
        isTrue,
        reason: e.employee.name,
      );
    }
  });

  test(
    'عينة المعلومات الطبية: كل معلومة بمصدرها، واسم المعتمد أنها مثال',
    () async {
      final records = await MedicalRepo(env.db).all();
      expect(records, isNotEmpty);
      for (final r in records) {
        expect(r.source, isNotEmpty);
        expect(Uri.parse(r.sourceUrl!).isScheme('https'), isTrue);
        expect(r.isApproved, isTrue);
        expect(r.approvedName, 'مثال للعرض فقط');
      }
      final index = await MedicalRepo(env.db).watchIndex().first;
      final meds = {
        for (final m in await env.meds.searchStock('', limit: 1000))
          m.medicine.tradeName: m.medicine,
      };
      final syrup = meds['Panadol Baby 120mg/5ml 100ml']!;
      expect(index.topic(syrup, Topic.pregnancy1).value?.code, 'caution');
      expect(index.topic(syrup, Topic.infants).value?.code, 'caution');
      // ما لا معلومة عنه يبقى غير معروف.
      expect(
        index.topic(meds['Nexium 40mg 14 Tabs']!, Topic.lactation).known,
        isFalse,
      );
      expect(
        index.interactions(
          meds['Aspirin Protect 100mg 30 Tabs']!,
          meds['Brufen 400mg 30 Tabs']!,
        ),
        hasLength(1),
      );
      // طفل 3 سنوات ووزنه 12 كغ: 160 ملغ من شراب 120 ملغ/5 مل.
      final dose = index
          .childDoseOf(syrup, const Age(3, AgeUnit.year), 12)
          .doses
          .single;
      expect(dose.low, 160);
      expect(dose.measure, '6.6 مل');
    },
  );
}
